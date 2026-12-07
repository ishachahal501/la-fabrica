const mongoose = require('mongoose');
const Membership = require('../models/Membership');

// Older accounts only have user.assignedDesignerId. Create the matching membership once.
// A revoked membership already exists as a document, so it is never silently re-created.
async function ensureLegacyMembership(user) {
    if (user.role !== 'inventory' || !user.assignedDesignerId) return;
    const exists = await Membership.exists({
        designerId: user.assignedDesignerId,
        managerId: user._id
    });
    if (exists) return;
    try {
        await Membership.create({
            designerId: user.assignedDesignerId,
            managerId: user._id,
            status: 'active'
        });
    } catch (err) {
        if (err.code !== 11000) throw err;   // another request created it first
    }
}

// Designer ids whose inventory this user may read or change.
async function getAccessibleDesignerIds(user) {
    if (!user) return [];
    if (user.role === 'designer') return [user._id];
    if (user.role !== 'inventory') return [];
    await ensureLegacyMembership(user);
    const rows = await Membership.find({ managerId: user._id, status: 'active' })
        .select('designerId')
        .lean();
    return rows.map((r) => r.designerId);
}

async function canAccessDesigner(user, designerId) {
    if (!designerId) return false;
    const ids = await getAccessibleDesignerIds(user);
    return ids.some((id) => String(id) === String(designerId));
}

// Optional ?designerId= narrows the scope to a single designer the user is allowed to see.
async function resolveScope(req) {
    const ids = await getAccessibleDesignerIds(req.user);
    const wanted = req.query && req.query.designerId;
    if (wanted === undefined || wanted === '' || wanted === 'all') return { ids };
    if (typeof wanted !== 'string' || !mongoose.isValidObjectId(wanted)) {
        return { ids: [], error: { status: 400, message: 'Invalid designerId' } };
    }
    if (!ids.some((id) => String(id) === wanted)) {
        return { ids: [], error: { status: 403, message: 'You do not have access to this designer' } };
    }
    return { ids: [new mongoose.Types.ObjectId(wanted)] };
}

module.exports = { getAccessibleDesignerIds, canAccessDesigner, resolveScope, ensureLegacyMembership };
