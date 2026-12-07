// Creates a Membership for every inventory manager that still only has the legacy
// assignedDesignerId. Dry-run by default; pass --apply to write.
// (The API also does this lazily on first request, so running it is optional.)
require('dotenv').config({ path: __dirname + '/../.env' });
const mongoose = require('mongoose');
const User = require('../models/User');
const Membership = require('../models/Membership');

(async () => {
  const apply = process.argv.includes('--apply');
  const uri = process.env.MONGO_URI;
  if (!uri) { console.error('MONGO_URI is not set'); process.exit(1); }
  await mongoose.connect(uri, { serverSelectionTimeoutMS: 8000 });
  console.log(`Connected to "${mongoose.connection.name}" (${apply ? 'APPLY' : 'DRY-RUN'})`);

  const managers = await User.find({ role: 'inventory', assignedDesignerId: { $ne: null } })
    .select('_id name assignedDesignerId').lean();
  let missing = 0;
  for (const m of managers) {
    const exists = await Membership.exists({ designerId: m.assignedDesignerId, managerId: m._id });
    if (exists) continue;
    missing++;
    console.log(`${apply ? 'Linking' : 'Would link'} manager "${m.name}" -> designer ${m.assignedDesignerId}`);
    if (apply) await Membership.create({ designerId: m.assignedDesignerId, managerId: m._id, status: 'active' });
  }
  console.log(`${managers.length} managers checked, ${missing} ${apply ? 'linked' : 'need linking'}.`);
  await mongoose.disconnect();
})().catch((e) => { console.error(e.message); process.exit(1); });
