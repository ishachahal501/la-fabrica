const mongoose = require('mongoose');

const RETENTION_DAYS = Math.max(Number(process.env.ACTIVITY_RETENTION_DAYS) || 180, 7);

// Audit trail of stock changes made by inventory managers, shown to the designer.
const activityLogSchema = new mongoose.Schema({
    designerId: { type: mongoose.Schema.Types.ObjectId, ref: 'User', required: true },
    actorId: { type: mongoose.Schema.Types.ObjectId, ref: 'User', default: null },
    actorName: { type: String, default: '' },          // snapshot, so history survives renames/deletions
    actorRole: { type: String, enum: ['inventory', 'designer'], default: 'inventory' },
    inventoryId: { type: mongoose.Schema.Types.ObjectId, ref: 'Inventory' },
    designId: { type: mongoose.Schema.Types.ObjectId, ref: 'Design' },
    productName: { type: String, default: '' },
    action: {
        type: String,
        enum: ['stock_add', 'stock_reduce', 'stock_set', 'price_change', 'threshold_change'],
        required: true
    },
    quantity: { type: Number },
    previousStock: { type: Number },
    newStock: { type: Number },
    previousPrice: { type: Number },
    newPrice: { type: Number },
    previousThreshold: { type: Number },
    newThreshold: { type: Number },
    note: { type: String, default: '' },
    createdAt: { type: Date, default: Date.now }
}, { versionKey: false });

activityLogSchema.index({ designerId: 1, _id: -1 });
activityLogSchema.index({ designerId: 1, actorId: 1, _id: -1 });
// Data minimisation: entries are deleted automatically after the retention period.
activityLogSchema.index({ createdAt: 1 }, { expireAfterSeconds: RETENTION_DAYS * 24 * 3600 });

module.exports = mongoose.model('ActivityLog', activityLogSchema, 'activitylogs');
