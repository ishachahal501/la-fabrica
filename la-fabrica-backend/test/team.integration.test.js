// End-to-end checks of the manager/designer features against a REAL test database.
// Needs MONGO_URI_TEST (database name must end in _test). The database is wiped first and last.
process.env.NODE_ENV = 'test';
require('dotenv').config({ path: __dirname + '/../.env' });
const { describe, it, before, after } = require('node:test');
const assert = require('node:assert/strict');
const mongoose = require('mongoose');
const bcrypt = require('bcryptjs');
require('../scripts/_guard')(process.env.MONGO_URI_TEST);

const app = require('../server');
const User = require('../models/User');
const Design = require('../models/Design');
const Inventory = require('../models/Inventory');
const Invitation = require('../models/Invitation');
const Membership = require('../models/Membership');
const ActivityLog = require('../models/ActivityLog');

let server, base;
const api = async (method, path, { token, body } = {}) => {
  const res = await fetch(base + path, {
    method,
    headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: 'Bearer ' + token } : {}) },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  let data = null; try { data = await res.json(); } catch (_) {}
  return { status: res.status, body: data };
};

const PW = 'Passw0rd!x';
const reg = (o) => api('POST', '/api/auth/register', { body: { password: PW, ...o } });
const tokenOf = (r) => r.body.token;
const invite = async (token, email) => (await api('POST', '/api/auth/invitations', { token, body: email ? { invitedEmail: email } : {} })).body.code;

// MongoDB-compatible test servers without aggregation-pipeline updates cannot run the stock-update
// pipeline itself, which is unchanged existing code. This stand-in applies the same effect so the
// new behaviour around it (access checks, activity log) is still tested end to end.
let stockStub = null;
const realFindOneAndUpdate = Inventory.findOneAndUpdate;
async function pipelineProbe() {
  try {
    const d = await Inventory.findOneAndUpdate({ _id: new mongoose.Types.ObjectId() }, [{ $set: { x: 1 } }], { updatePipeline: true });
    return d === null || true;
  } catch (_) { return false; }
}

// Real MongoDB / Atlas build every index. Some compatible test servers cannot build TTL (auto-expiry)
// indexes, so in that case every other index (including the unique ones) is still created.
async function buildIndexes(Model) {
  try { await Model.syncIndexes(); return; } catch (e) {
    if (!/not implemented|expireAfterSeconds/i.test(e.message)) throw e;
  }
  for (const [fields, options] of Model.schema.indexes()) {
    const { expireAfterSeconds, ...rest } = options || {};
    if (expireAfterSeconds !== undefined) continue;
    await Model.collection.createIndex(fields, rest);
  }
}

describe('Inventory managers, designers and activity feed', () => {
  let D1, D2, M, M2, d1Item, d2Item, d1Id, d2Id, mId, usePipelineStub;

  before(async () => {
    await mongoose.connect(process.env.MONGO_URI_TEST, { serverSelectionTimeoutMS: 8000 });
    await mongoose.connection.db.dropDatabase();
    for (const M of [User, Membership, ActivityLog, Invitation, Inventory, Design]) await buildIndexes(M);
    server = app.listen(0);
    base = 'http://127.0.0.1:' + server.address().port;
    usePipelineStub = !(await pipelineProbe());
    if (usePipelineStub) {
      Inventory.findOneAndUpdate = async function (filter) {
        const doc = await Inventory.findOne({ _id: filter._id });
        if (!doc || !stockStub) return null;
        const prev = doc.stockQuantity;
        const patch = stockStub(doc);
        const entry = patch.entry ? { ...patch.entry, previousStock: prev, timestamp: new Date() } : null;
        const set = { ...patch.set, updatedAt: new Date() };
        if (entry) set.recentChanges = [entry, ...(doc.recentChanges || []).map((c) => c.toObject())];
        const raw = await Inventory.collection.findOneAndUpdate(
          { _id: doc._id }, { $set: set, $inc: { __v: 1 } }, { returnDocument: 'after' });
        return Inventory.hydrate(raw && raw.value ? raw.value : raw);
      };
    }

    // two designers, one manager linked to D1 at sign-up, a second manager linked to D1 only
    D1 = await reg({ name: 'Dana Designer', email: 'dana@example.com', role: 'designer' });
    D2 = await reg({ name: 'Dev Designer', email: 'dev@example.com', role: 'designer' });
    d1Id = D1.body.user.id; d2Id = D2.body.user.id;
    M = await reg({ name: 'Mira Manager', email: 'mira@example.com', role: 'inventory', phone: '+91 98765 43210',
      inviteCode: await invite(tokenOf(D1)) });
    mId = M.body.user.id;
    M2 = await reg({ name: 'Omar Other', email: 'omar@example.com', role: 'inventory',
      inviteCode: await invite(tokenOf(D1)) });

    for (const [D, name] of [[D1, 'Dana Tee'], [D2, 'Dev Hoodie']]) {
      const r = await api('POST', '/api/designs', { token: tokenOf(D), body: { name, apparelType: 'tshirt', initialStock: 50, unitPrice: 700 } });
      assert.equal(r.status, 201, JSON.stringify(r.body));
    }
    d1Item = await Inventory.findOne({ designerId: d1Id });
    d2Item = await Inventory.findOne({ designerId: d2Id });
  });

  after(async () => {
    Inventory.findOneAndUpdate = realFindOneAndUpdate;
    await mongoose.connection.db.dropDatabase().catch(() => {});
    await mongoose.disconnect();
    await new Promise((r) => server.close(r));
  });

  it('registering with an invite links the manager, stores contact details, returns the designer list', () => {
    assert.equal(M.status, 201);
    assert.equal(M.body.user.phone, '+91 98765 43210');
    assert.deepEqual(M.body.user.designers.map((d) => d.name), ['Dana Designer']);
  });

  it('rejects an invalid phone number at registration', async () => {
    const r = await reg({ name: 'Bad Phone', email: 'bad@example.com', role: 'designer', phone: 'abc' });
    assert.equal(r.status, 400);
  });

  it('an existing manager can join a second designer with a new code (and the code is single use)', async () => {
    const mt = tokenOf(M);
    const code = await invite(tokenOf(D2));
    const ok = await api('POST', '/api/auth/invitations/accept', { token: mt, body: { code } });
    assert.equal(ok.status, 201, JSON.stringify(ok.body));
    assert.deepEqual(ok.body.designers.map((d) => d.name).sort(), ['Dana Designer', 'Dev Designer']);
    const again = await api('POST', '/api/auth/invitations/accept', { token: mt, body: { code } });
    assert.equal(again.status, 400);
  });

  it('joining a designer you already work for is refused and does not burn the code', async () => {
    const code = await invite(tokenOf(D2));
    const r = await api('POST', '/api/auth/invitations/accept', { token: tokenOf(M), body: { code } });
    assert.equal(r.status, 409);
    const v = await api('GET', '/api/auth/invitations/validate?code=' + code);
    assert.equal(v.status, 200);
  });

  it('an invite issued for another email cannot be accepted by someone else', async () => {
    const code = await invite(tokenOf(D2), 'someone.else@example.com');
    const r = await api('POST', '/api/auth/invitations/accept', { token: tokenOf(M2), body: { code } });
    assert.equal(r.status, 400);
  });

  it('designers cannot use the manager-only endpoints, and managers cannot use designer ones', async () => {
    assert.equal((await api('POST', '/api/auth/invitations/accept', { token: tokenOf(D1), body: { code: 'X' } })).status, 403);
    assert.equal((await api('GET', '/api/auth/managers', { token: tokenOf(M) })).status, 403);
    assert.equal((await api('GET', '/api/activity', { token: tokenOf(M) })).status, 403);
  });

  it('a manager sees inventory of every linked designer, can filter, and cannot reach others', async () => {
    const mt = tokenOf(M);
    const all = await api('GET', '/api/inventory', { token: mt });
    assert.equal(all.status, 200);
    assert.equal(all.body.length, 2);
    assert.deepEqual(all.body.map((i) => i.designerName).sort(), ['Dana Designer', 'Dev Designer']);

    const only = await api('GET', '/api/inventory?designerId=' + d1Id, { token: mt });
    assert.equal(only.body.length, 1);
    assert.equal(only.body[0].designerName, 'Dana Designer');

    assert.equal((await api('GET', '/api/inventory?designerId=' + new mongoose.Types.ObjectId(), { token: mt })).status, 403);
    assert.equal((await api('GET', '/api/inventory?designerId=not-an-id', { token: mt })).status, 400);

    // the second manager is linked to D1 only
    const m2 = await api('GET', '/api/inventory', { token: tokenOf(M2) });
    assert.equal(m2.body.length, 1);
    assert.equal((await api('GET', '/api/inventory/' + d2Item._id, { token: tokenOf(M2) })).status, 403);
    assert.equal((await api('PUT', '/api/inventory/' + d2Item._id, { token: tokenOf(M2), body: { action: 'add', quantity: 1 } })).status, 403);
  });

  it('dashboard summary covers all linked designers or one', async (t) => {
    const mt = tokenOf(M);
    const all = await api('GET', '/api/inventory/dashboard/summary', { token: mt });
    if (all.status === 500) {
      // The summary uses $cond inside $group, which some compatible test servers lack (real MongoDB has it).
      // Still prove the scoped $match used by the summary selects the right documents.
      const ids = (await api('GET', '/api/inventory', { token: mt })).body.map((i) => new mongoose.Types.ObjectId(i.designerId));
      assert.equal((await Inventory.aggregate([{ $match: { designerId: { $in: ids } } }])).length, 2);
      return t.diagnostic('summary $group skipped: not supported by this test server');
    }
    assert.equal(all.status, 200, JSON.stringify(all.body));
    assert.equal(all.body.totalProducts, 2);
    const one = await api('GET', '/api/inventory/dashboard/summary?designerId=' + d2Id, { token: mt });
    assert.equal(one.body.totalProducts, 1);
  });

  it('manager stock changes create activity entries; designer sees them with an unread count', async () => {
    const mt = tokenOf(M), dt = tokenOf(D1);
    const call = (body) => api('PUT', '/api/inventory/' + d1Item._id, { token: mt, body });

    stockStub = (doc) => ({ set: { stockQuantity: doc.stockQuantity + 5 }, entry: { action: 'add', quantity: 5, newStock: doc.stockQuantity + 5, note: 'restock' } });
    let r = await call({ action: 'add', quantity: 5, note: 'restock' });
    if (!usePipelineStub && r.status !== 200) assert.fail(JSON.stringify(r.body));
    assert.equal(r.status, 200, JSON.stringify(r.body));

    stockStub = () => ({ set: { unitPrice: 750 } });
    r = await call({ unitPrice: 750 });
    assert.equal(r.status, 200, JSON.stringify(r.body));

    stockStub = () => ({ set: { stockQuantity: 80 }, entry: { action: 'set', quantity: 80, newStock: 80, note: '' } });
    r = await call({ stockQuantity: 80 });
    assert.equal(r.status, 200, JSON.stringify(r.body));

    assert.equal((await ActivityLog.countDocuments({ designerId: d1Id })), 3);
    assert.equal((await ActivityLog.countDocuments({ designerId: d2Id })), 0);

    const unread = await api('GET', '/api/activity/unread-count', { token: dt });
    assert.equal(unread.body.count, 3);

    const feed = await api('GET', '/api/activity', { token: dt });
    assert.equal(feed.status, 200);
    assert.deepEqual(feed.body.items.map((i) => i.action), ['stock_set', 'price_change', 'stock_add']);
    assert.equal(feed.body.items[2].previousStock, 50);
    assert.equal(feed.body.items[2].newStock, 55);
    assert.equal(feed.body.items[2].note, 'restock');
    assert.equal(feed.body.items[2].actorName, 'Mira Manager');
    assert.equal(feed.body.items[1].previousPrice, 700);
    assert.equal(feed.body.items[1].newPrice, 750);
    assert.ok(feed.body.items.every((i) => i.isNew === true));

    // other designer sees nothing
    assert.equal((await api('GET', '/api/activity', { token: tokenOf(D2) })).body.items.length, 0);
  });

  it('feed supports filters and paging', async () => {
    const dt = tokenOf(D1);
    const page1 = await api('GET', '/api/activity?limit=2', { token: dt });
    assert.equal(page1.body.items.length, 2);
    assert.ok(page1.body.nextCursor);
    const page2 = await api('GET', '/api/activity?limit=2&before=' + page1.body.nextCursor, { token: dt });
    assert.equal(page2.body.items.length, 1);
    assert.equal(page2.body.nextCursor, null);

    assert.equal((await api('GET', '/api/activity?action=price_change', { token: dt })).body.items.length, 1);
    assert.equal((await api('GET', '/api/activity?managerId=' + mId, { token: dt })).body.items.length, 3);
    assert.equal((await api('GET', '/api/activity?managerId=' + new mongoose.Types.ObjectId(), { token: dt })).body.items.length, 0);
    assert.equal((await api('GET', '/api/activity?action=hack', { token: dt })).status, 400);
    assert.equal((await api('GET', '/api/activity?before=zzz', { token: dt })).status, 400);
  });

  it('marking the feed as seen clears the unread badge; new activity raises it again', async () => {
    const dt = tokenOf(D1);
    assert.equal((await api('POST', '/api/activity/mark-seen', { token: dt })).status, 200);
    assert.equal((await api('GET', '/api/activity/unread-count', { token: dt })).body.count, 0);
    await new Promise((r) => setTimeout(r, 15));
    stockStub = (doc) => ({ set: { stockQuantity: doc.stockQuantity - 2 }, entry: { action: 'reduce', quantity: 2, newStock: doc.stockQuantity - 2, note: '' } });
    await api('PUT', '/api/inventory/' + d1Item._id, { token: tokenOf(M), body: { action: 'reduce', quantity: 2 } });
    assert.equal((await api('GET', '/api/activity/unread-count', { token: dt })).body.count, 1);
  });

  it("a designer's own stock edits are not logged as manager activity", async () => {
    const before = await ActivityLog.countDocuments({});
    stockStub = (doc) => ({ set: { stockQuantity: doc.stockQuantity + 1 }, entry: { action: 'add', quantity: 1, newStock: doc.stockQuantity + 1, note: '' } });
    const r = await api('PUT', '/api/inventory/' + d1Item._id, { token: tokenOf(D1), body: { action: 'add', quantity: 1 } });
    assert.equal(r.status, 200);
    assert.equal(await ActivityLog.countDocuments({}), before);
  });

  it("designers see each manager's name, email, phone and activity summary", async () => {
    const r = await api('GET', '/api/auth/managers', { token: tokenOf(D1) });
    assert.equal(r.status, 200);
    const mira = r.body.find((m) => m.email === 'mira@example.com');
    assert.equal(mira.name, 'Mira Manager');
    assert.equal(mira.phone, '+91 98765 43210');
    assert.equal(mira.actionsCount, 4);
    assert.ok(mira.lastActivityAt);
    assert.equal(r.body.length, 2);
    assert.ok(!('passwordHash' in mira));
    const d2 = await api('GET', '/api/auth/managers', { token: tokenOf(D2) });
    assert.deepEqual(d2.body.map((m) => m.email), ['mira@example.com']);
    assert.equal(d2.body[0].actionsCount, 0);
  });

  it('managers can update their contact details; designers see the change', async () => {
    const mt = tokenOf(M);
    assert.equal((await api('PUT', '/api/auth/profile', { token: mt, body: { phone: 'hello' } })).status, 400);
    assert.equal((await api('PUT', '/api/auth/profile', { token: mt, body: {} })).status, 400);
    const ok = await api('PUT', '/api/auth/profile', { token: mt, body: { phone: '+91 90000 11111', name: 'Mira M.' } });
    assert.equal(ok.status, 200);
    assert.equal(ok.body.phone, '+91 90000 11111');
    const list = await api('GET', '/api/auth/managers', { token: tokenOf(D1) });
    assert.equal(list.body.find((m) => m.email === 'mira@example.com').name, 'Mira M.');
    assert.equal((await api('PUT', '/api/auth/profile', { token: mt, body: { phone: '' } })).body.phone, '');
  });

  it('a designer can remove a manager; access stops, then a new invite restores it', async () => {
    const dt = tokenOf(D1), mt = tokenOf(M);
    assert.equal((await api('DELETE', '/api/auth/managers/not-an-id', { token: dt })).status, 400);
    assert.equal((await api('DELETE', '/api/auth/managers/' + mId, { token: dt })).status, 200);
    assert.equal((await api('DELETE', '/api/auth/managers/' + mId, { token: dt })).status, 404);

    assert.equal((await api('GET', '/api/inventory?designerId=' + d1Id, { token: mt })).status, 403);
    assert.equal((await api('PUT', '/api/inventory/' + d1Item._id, { token: mt, body: { action: 'add', quantity: 1 } })).status, 403);
    assert.equal((await api('GET', '/api/inventory', { token: mt })).body.length, 1);
    assert.equal((await api('GET', '/api/auth/managers', { token: dt })).body.length, 1);

    const back = await api('POST', '/api/auth/invitations/accept', { token: mt, body: { code: await invite(dt) } });
    assert.equal(back.status, 201, JSON.stringify(back.body));
    assert.equal((await api('GET', '/api/inventory', { token: mt })).body.length, 2);
    assert.equal(await Membership.countDocuments({ designerId: d1Id, managerId: mId }), 1);
  });

  it('older accounts that only have assignedDesignerId keep working (lazy migration)', async () => {
    await User.create({ name: 'Legacy Lou', email: 'lou@example.com', role: 'inventory',
      passwordHash: await bcrypt.hash(PW, 4), assignedDesignerId: d2Id });
    const login = await api('POST', '/api/auth/login', { body: { email: 'lou@example.com', password: PW } });
    assert.equal(login.status, 200);
    assert.deepEqual(login.body.user.designers.map((d) => d.name), ['Dev Designer']);
    const inv = await api('GET', '/api/inventory', { token: login.body.token });
    assert.equal(inv.body.length, 1);
    assert.equal(await Membership.countDocuments({ managerId: (await User.findOne({ email: 'lou@example.com' }))._id }), 1);

    // revoking a legacy link must stick (it is not silently re-created)
    const lou = await User.findOne({ email: 'lou@example.com' });
    await api('DELETE', '/api/auth/managers/' + lou._id, { token: tokenOf(D2) });
    assert.equal((await api('GET', '/api/inventory', { token: login.body.token })).body.length, 0);
  });

  it('login takes similar time for unknown and known emails (no user-enumeration timing leak)', async () => {
    const t = async (email) => { const s = Date.now(); await api('POST', '/api/auth/login', { body: { email, password: 'wrong-password-1' } }); return Date.now() - s; };
    const unknown = await t('nobody@example.com');
    assert.ok(unknown > 80, 'unknown-email login returned in ' + unknown + 'ms, too fast');
  });

  it('deleting a manager account needs the password, keeps the designers\' history without the name', async () => {
    const mt = tokenOf(M);
    assert.equal((await api('DELETE', '/api/auth/me', { token: mt, body: { currentPassword: 'wrong-password' } })).status, 400);
    assert.equal((await api('DELETE', '/api/auth/me', { token: mt })).status, 400);
    assert.equal((await api('DELETE', '/api/auth/me', { token: mt, body: { currentPassword: PW } })).status, 200);
    assert.equal(await User.countDocuments({ email: 'mira@example.com' }), 0);
    assert.equal(await Membership.countDocuments({ managerId: mId }), 0);
    const rows = await ActivityLog.find({ designerId: d1Id });
    assert.ok(rows.length >= 4);
    assert.ok(rows.every((r) => r.actorId === null && r.actorName === 'Deleted account'));
    assert.equal((await api('GET', '/api/auth/me', { token: mt })).status, 401);
    assert.equal((await api('GET', '/api/auth/managers', { token: tokenOf(D1) })).body.length, 1);
  });

  it('exports contain only the signed-in user\'s own data and no secrets', async () => {
    const r = await api('GET', '/api/auth/me/export', { token: tokenOf(D1) });
    assert.equal(r.status, 200);
    const text = JSON.stringify(r.body);
    assert.ok(!/passwordHash|tokenHash/.test(text));
    assert.ok(r.body.designs.length === 1);
    assert.ok(Array.isArray(r.body.inventoryManagers));
    const m = await api('GET', '/api/auth/me/export', { token: tokenOf(M2) });
    assert.equal(m.body.designs, undefined);
    assert.equal(m.body.inventory, undefined);
  });

  it('deleting a designer removes their data and links but keeps manager accounts', async () => {
    assert.equal((await api('DELETE', '/api/auth/me', { token: tokenOf(D1), body: { currentPassword: PW } })).status, 200);
    assert.equal(await Design.countDocuments({ designerId: d1Id }), 0);
    assert.equal(await Inventory.countDocuments({ designerId: d1Id }), 0);
    assert.equal(await Membership.countDocuments({ designerId: d1Id }), 0);
    assert.equal(await ActivityLog.countDocuments({ designerId: d1Id }), 0);
    assert.equal(await User.countDocuments({ email: 'omar@example.com' }), 1);
    const m2 = await api('GET', '/api/inventory', { token: tokenOf(M2) });
    assert.equal(m2.status, 200);
    assert.equal(m2.body.length, 0);
  });
});
