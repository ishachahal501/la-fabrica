require('dotenv').config();

const express = require('express');
const mongoose = require('mongoose');
const cors = require('cors');
const helmet = require('helmet');

const authRoutes = require('./routes/auth');
const designRoutes = require('./routes/designs');
const inventoryRoutes = require('./routes/inventory');
const activityRoutes = require('./routes/activity');

const app = express();

// Security HTTP headers
app.use(helmet());

// Configure trusted proxy hop count if running behind reverse proxy
app.set(
  'trust proxy',
  Number(process.env.TRUST_PROXY_HOPS ?? (process.env.NODE_ENV === 'production' ? 1 : 0))
);

// Configurable CORS origins
const isProd = process.env.NODE_ENV === 'production';
const allowedOrigins = process.env.ALLOWED_ORIGINS
  ? process.env.ALLOWED_ORIGINS.split(',').map(o => o.trim()).filter(Boolean)
  : ['http://localhost:3000', 'http://localhost:5000', 'http://localhost:8080', 'http://127.0.0.1:3000', 'http://127.0.0.1:5000'];

app.use(cors({
  origin(origin, callback) {
    if (!origin) return callback(null, true);
    if (allowedOrigins.includes(origin)) return callback(null, true);
    if (!isProd && /^http:\/\/(localhost|127\.0\.0\.1)(:\d+)?$/.test(origin)) {
      return callback(null, true);
    }
    const err = new Error('Origin not allowed');
    err.status = 403;
    return callback(err);
  },
  credentials: false,
  methods: ['GET', 'POST', 'PUT', 'DELETE', 'OPTIONS'],
  allowedHeaders: ['Content-Type', 'Authorization']
}));

// Body parser limits: 5MB only for design payloads, 100kb elsewhere
const DESIGN_BODY_LIMIT = process.env.JSON_BODY_LIMIT || '5mb';
app.use('/api/designs', express.json({ limit: DESIGN_BODY_LIMIT }));
app.use(express.json({ limit: '100kb' }));
app.use(express.urlencoded({ extended: true, limit: '100kb' }));

// Health check
app.get('/health', (req, res) => {
  res.json({ status: 'ok', dbReadyState: mongoose.connection.readyState });
});

// Routes
app.use('/api/auth', authRoutes);
app.use('/api/designs', designRoutes);
app.use('/api/inventory', inventoryRoutes);
app.use('/api/activity', activityRoutes);

// 404 JSON handler for unknown API routes
app.use('/api', (req, res) => {
  res.status(404).json({ message: 'Not found' });
});

// Centralized JSON error handler (413, 400 malformed JSON, CORS 403, 500)
app.use((err, req, res, next) => {
  if (res.headersSent) return next(err);
  if (err.type === 'entity.too.large' || err.status === 413) {
    return res.status(413).json({
      message: 'Request payload too large. Exceeds permitted size limit.'
    });
  }
  if (err instanceof SyntaxError && err.status === 400 && 'body' in err) {
    return res.status(400).json({
      message: 'Malformed JSON payload in request'
    });
  }
  const status = err.status || 500;
  return res.status(status).json({
    message: status < 500 ? err.message : 'Internal server error'
  });
});

const PORT = Number(process.env.PORT) || 5000;
let httpServer = null;

async function startServer() {
  if (!process.env.MONGO_URI) {
    throw new Error('MONGO_URI is not configured');
  }

  await mongoose.connect(process.env.MONGO_URI, {
    serverSelectionTimeoutMS: 5000
  });

  console.log('MongoDB connected successfully');
  console.log(`Database: ${mongoose.connection.name}`);

  try {
    const Invitation = require('./models/Invitation');
    const Inventory = require('./models/Inventory');
    const Membership = require('./models/Membership');
    const ActivityLog = require('./models/ActivityLog');
    await Promise.all([
      Invitation.syncIndexes(),
      Inventory.syncIndexes(),
      Membership.syncIndexes(),
      ActivityLog.syncIndexes()
    ]);
    console.log('✓ Database schema and TTL indexes verified');
  } catch (idxErr) {
    console.warn('Index verification notice:', idxErr.message);
  }

  httpServer = app.listen(PORT, () => {
    console.log(`Server running on port ${PORT}`);
  });
}

function shutdown(signal) {
  console.log(`Received ${signal}, shutting down gracefully...`);
  if (httpServer) {
    httpServer.close(() => {
      mongoose.disconnect().finally(() => process.exit(0));
    });
    if (typeof httpServer.closeIdleConnections === 'function') httpServer.closeIdleConnections();
    setTimeout(() => process.exit(0), 10000).unref();
  } else {
    mongoose.disconnect().finally(() => process.exit(0));
  }
}

process.on('SIGTERM', () => shutdown('SIGTERM'));
process.on('SIGINT', () => shutdown('SIGINT'));
process.on('unhandledRejection', (reason) => {
  console.error('Unhandled rejection:', reason instanceof Error ? reason.message : reason);
});

if (require.main === module) {
  startServer().catch((error) => {
    console.error('Backend startup failed:', error.message);
    process.exit(1);
  });
} else {
  module.exports = app;
}