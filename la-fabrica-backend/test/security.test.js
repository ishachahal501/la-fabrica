const { describe, it, before, after } = require('node:test');
const assert = require('node:assert/strict');
const http = require('node:http');

let server;
let baseUrl;

function request(method, path, { headers = {}, body = null } = {}) {
  return new Promise((resolve, reject) => {
    const url = new URL(baseUrl + path);
    const req = http.request(
      {
        hostname: url.hostname,
        port: url.port,
        path: url.pathname + url.search,
        method,
        headers: {
          'Content-Type': 'application/json',
          ...headers,
        },
      },
      (res) => {
        let data = '';
        res.on('data', (chunk) => (data += chunk));
        res.on('end', () => {
          let parsed = data;
          try {
            parsed = JSON.parse(data);
          } catch (_) {}
          resolve({ status: res.statusCode, headers: res.headers, body: parsed });
        });
      }
    );
    req.on('error', reject);
    if (body !== null) {
      req.write(typeof body === 'string' ? body : JSON.stringify(body));
    }
    req.end();
  });
}

describe('Security & HTTP middleware stack', () => {
  before((_, done) => {
    process.env.NODE_ENV = 'production';
    process.env.ALLOWED_ORIGINS = 'https://app.lafabrica.example';
    const app = require('../server');
    server = app.listen(0, () => {
      baseUrl = `http://127.0.0.1:${server.address().port}`;
      done();
    });
  });

  after((_, done) => {
    server.close(done);
  });

  it('returns 200 JSON on GET /health', async () => {
    const res = await request('GET', '/health');
    assert.equal(res.status, 200);
    assert.equal(res.body.status, 'ok');
  });

  it('returns 404 JSON on unknown API path', async () => {
    const res = await request('GET', '/api/nope');
    assert.equal(res.status, 404);
    assert.equal(res.body.message, 'Not found');
  });

  it('returns 404 on removed /api/auth/designers route', async () => {
    const res = await request('GET', '/api/auth/designers');
    assert.equal(res.status, 404);
  });

  it('returns 401 JSON on protected route without token', async () => {
    const res = await request('GET', '/api/auth/me');
    assert.equal(res.status, 401);
    assert.equal(res.body.message, 'Authentication required');
  });

  it('returns 403 JSON for blocked CORS origin in production', async () => {
    const res = await request('GET', '/api/auth/me', {
      headers: { Origin: 'https://evil.example' },
    });
    assert.equal(res.status, 403);
    assert.equal(res.body.message, 'Origin not allowed');
    assert.equal(res.headers['access-control-allow-origin'], undefined);
  });

  it('returns 413 JSON for oversized non-design payload (>100kb)', async () => {
    const oversized = JSON.stringify({ email: 'a@b.com', password: 'x'.repeat(150 * 1024) });
    const res = await request('POST', '/api/auth/login', { body: oversized });
    assert.equal(res.status, 413);
    assert.match(res.body.message, /too large/i);
  });
});
