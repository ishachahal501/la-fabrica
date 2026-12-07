const mongoose = require('mongoose');

// Links one inventory manager to one designer. A manager can have many active
// memberships (one per designer they work for); a designer can have many managers.
const membershipSchema = new mongoose.Schema({
    designerId: { type: mongoose.Schema.Types.ObjectId, ref: 'User', required: true },
    managerId: { type: mongoose.Schema.Types.ObjectId, ref: 'User', required: true },
    status: { type: String, enum: ['active', 'revoked'], default: 'active' },
    invitationId: { type: mongoose.Schema.Types.ObjectId, ref: 'Invitation' },
    linkedAt: { type: Date, default: Date.now },
    revokedAt: { type: Date }
}, { timestamps: true });

// One membership record per designer + manager pair (revoked records are reactivated, not duplicated).
membershipSchema.index({ designerId: 1, managerId: 1 }, { unique: true });
membershipSchema.index({ managerId: 1, status: 1 });
membershipSchema.index({ designerId: 1, status: 1 });

module.exports = mongoose.model('Membership', membershipSchema, 'memberships');
