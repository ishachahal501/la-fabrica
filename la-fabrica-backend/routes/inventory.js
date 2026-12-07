const express = require('express');
const mongoose = require('mongoose');
const { rateLimit, ipKeyGenerator } = require('express-rate-limit');
const Inventory = require('../models/Inventory');
const Design = require('../models/Design');
const User = require('../models/User');
const ActivityLog = require('../models/ActivityLog');
const { protect } = require('../middleware/authMiddleware');
const { resolveScope, canAccessDesigner } = require('../utils/access');
const { buildActivityEntries } = require('../utils/activity');

const router = express.Router();

const MAX_NOTE = 200;
const MAX_QTY = 1000000;
const MAX_PRICE = 10000000;

function safeNote(value, fallback) {
    const text = (typeof value === 'string' ? value : '').trim().slice(0, MAX_NOTE);
    return { $literal: text || fallback };
}

// Throttle authenticated inventory writes per user.
// In-memory storage is suitable for a single-instance demo.
// Use a shared store when deploying multiple backend instances.
const inventoryWriteLimiter = rateLimit({
    windowMs: 15 * 60 * 1000,
    limit: 600,
    standardHeaders: 'draft-7',
    legacyHeaders: false,
    keyGenerator: (req) => req.user?._id?.toString() || ipKeyGenerator(req.ip),
    skip: () => process.env.NODE_ENV === 'test',
    message: {
        message: 'Too many inventory updates. Please wait before trying again.'
    }
});

router.use(protect);

// Which designers' inventory the signed-in user may see is decided in utils/access.js:
// a designer sees their own; an inventory manager sees every designer they are linked to,
// optionally narrowed with ?designerId=.
async function designerNameMap(ids) {
    if (!ids.length) return new Map();
    const rows = await User.find({ _id: { $in: ids } }).select('name').lean();
    return new Map(rows.map((r) => [String(r._id), r.name]));
}

// Format apparel type as a human-readable label.
function formatApparelLabel(type) {
    switch ((type || '').toLowerCase()) {
        case 'tshirt': return 'T-Shirt';
        case 'hoodie': return 'Hoodie';
        case 'sweatshirt': return 'Sweatshirt';
        case 'tank': return 'Tank Top';
        case 'polo': return 'Polo Shirt';
        default: return type || 'T-Shirt';
    }
}

// GET all inventory items for the authenticated user / assigned designer.
router.get('/', async (req, res) => {
    try {
        const scope = await resolveScope(req);
        if (scope.error) {
            return res.status(scope.error.status).json({ message: scope.error.message });
        }
        if (!scope.ids.length) {
            return res.json([]);
        }

        const items = await Inventory.find({ designerId: { $in: scope.ids } })
            .populate('designId', 'name apparelType previewImage')
            .sort({ updatedAt: -1 });
        const names = await designerNameMap(scope.ids);

        const formatted = items.map(item => {
            const threshold = item.lowStockThreshold || 15;
            const isCritical = item.stockQuantity === 0;
            const isLow = item.stockQuantity < threshold;
            const status = isCritical
                ? 'critical'
                : (isLow ? 'low' : 'healthy');

            const targetStock = threshold * 2;
            const recommendedRestock = Math.max(
                0,
                targetStock - item.stockQuantity
            );

            return {
                _id: item._id,
                designerId: item.designerId,
                designerName: names.get(String(item.designerId)) || '',
                designId: item.designId?._id || item.designId,
                productName:
                    item.productName ||
                    item.designId?.name ||
                    'Apparel Item',
                apparelType: item.designId?.apparelType || 'tshirt',
                apparelLabel: formatApparelLabel(
                    item.designId?.apparelType
                ),
                stockQuantity: item.stockQuantity,
                unitPrice: item.unitPrice,
                totalValue: item.stockQuantity * item.unitPrice,
                lowStockThreshold: threshold,
                stockStatus: status,
                isLowStock: isLow,
                isCritical,
                recommendedRestock,
                recentChanges: (item.recentChanges || []).slice(0, 10),
                __v: item.__v ?? 0,
                createdAt: item.createdAt,
                updatedAt: item.updatedAt
            };
        });

        res.json(formatted);
    } catch (error) {
        console.error('GET INVENTORY ERROR:', error);
        res.status(500).json({
            message: 'Error fetching inventory'
        });
    }
});

// GET dashboard summary and stock-health analytics.
router.get('/dashboard/summary', async (req, res) => {
    try {
        const scope = await resolveScope(req);
        if (scope.error) {
            return res.status(scope.error.status).json({ message: scope.error.message });
        }

        if (!scope.ids.length) {
            return res.json({
                totalProducts: 0,
                availableStock: 0,
                lowStockItems: 0,
                totalInventoryValue: 0,
                criticalStockItems: 0,
                healthyStockItems: 0,
                stockHealthScore: 100,
                healthStatus: 'OPTIMAL',
                replenishmentList: [],
                recentActivity: []
            });
        }

        const designerFilter = { $in: scope.ids };

        const stats = await Inventory.aggregate([
            { $match: { designerId: designerFilter } },
            {
                $group: {
                    _id: null,
                    totalProducts: { $sum: 1 },
                    availableStock: { $sum: '$stockQuantity' },
                    lowStockItems: {
                        $sum: {
                            $cond: [
                                {
                                    $and: [
                                        { $gt: ['$stockQuantity', 0] },
                                        {
                                            $lt: [
                                                '$stockQuantity',
                                                {
                                                    $ifNull: [
                                                        '$lowStockThreshold',
                                                        15
                                                    ]
                                                }
                                            ]
                                        }
                                    ]
                                },
                                1,
                                0
                            ]
                        }
                    },
                    criticalStockItems: {
                        $sum: {
                            $cond: [
                                { $eq: ['$stockQuantity', 0] },
                                1,
                                0
                            ]
                        }
                    },
                    healthyStockItems: {
                        $sum: {
                            $cond: [
                                {
                                    $gte: [
                                        '$stockQuantity',
                                        {
                                            $ifNull: [
                                                '$lowStockThreshold',
                                                15
                                            ]
                                        }
                                    ]
                                },
                                1,
                                0
                            ]
                        }
                    },
                    totalInventoryValue: {
                        $sum: {
                            $multiply: [
                                '$stockQuantity',
                                '$unitPrice'
                            ]
                        }
                    }
                }
            }
        ]);

        // Fetch low-stock items for replenishment recommendations.
        const lowItems = await Inventory.find({
            designerId: designerFilter,
            $expr: {
                $lt: [
                    '$stockQuantity',
                    { $ifNull: ['$lowStockThreshold', 15] }
                ]
            }
        })
            .populate('designId', 'name apparelType previewImage')
            .sort({ stockQuantity: 1 })
            .limit(8);

        const replenishmentList = lowItems.map(item => {
            const threshold = item.lowStockThreshold || 15;

            return {
                _id: item._id,
                designId: item.designId?._id || item.designId,
                productName:
                    item.productName ||
                    item.designId?.name ||
                    'Apparel Item',
                apparelType: item.designId?.apparelType || 'tshirt',
                stockQuantity: item.stockQuantity,
                unitPrice: item.unitPrice,
                recommendedRestock: Math.max(
                    0,
                    (threshold * 2) - item.stockQuantity
                ),
                urgency: item.stockQuantity === 0
                    ? 'CRITICAL'
                    : (
                        item.stockQuantity <= 5
                            ? 'URGENT'
                            : 'LOW'
                    )
            };
        });

        // Fetch recent stock movements from embedded inventory history.
        const recentItems = await Inventory.find({
            designerId: designerFilter,
            'recentChanges.0': { $exists: true }
        })
            .populate('designId', 'name apparelType')
            .select('productName recentChanges designId');

        const recentActivity = [];

        for (const item of recentItems) {
            for (const change of (item.recentChanges || [])) {
                recentActivity.push({
                    inventoryId: item._id,
                    productName:
                        item.productName ||
                        item.designId?.name ||
                        'Item',
                    action: change.action,
                    quantity: change.quantity,
                    previousStock: change.previousStock,
                    newStock: change.newStock,
                    note: change.note,
                    timestamp: change.timestamp
                });
            }
        }

        recentActivity.sort(
            (a, b) => new Date(b.timestamp) - new Date(a.timestamp)
        );

        const baseTotal = stats.length ? stats[0].totalProducts : 0;
        const lowCount = stats.length ? stats[0].lowStockItems : 0;
        const critCount = stats.length
            ? stats[0].criticalStockItems
            : 0;
        const healthyCount = stats.length
            ? stats[0].healthyStockItems
            : 0;

        let healthScore = 100;

        if (baseTotal > 0) {
            healthScore = Math.max(
                0,
                Math.min(
                    100,
                    Math.round((healthyCount / baseTotal) * 100)
                )
            );
        }

        let healthStatus = 'OPTIMAL';

        if (critCount > 0 || healthScore < 50) {
            healthStatus = 'CRITICAL';
        } else if (lowCount > 0 || healthScore < 80) {
            healthStatus = 'ATTENTION NEEDED';
        }

        const summary = stats.length > 0
            ? {
                totalProducts: stats[0].totalProducts,
                availableStock: stats[0].availableStock,
                lowStockItems: stats[0].lowStockItems,
                totalInventoryValue: stats[0].totalInventoryValue,
                criticalStockItems: critCount,
                healthyStockItems: healthyCount,
                stockHealthScore: healthScore,
                healthStatus,
                replenishmentList,
                recentActivity: recentActivity.slice(0, 15)
            }
            : {
                totalProducts: 0,
                availableStock: 0,
                lowStockItems: 0,
                totalInventoryValue: 0,
                criticalStockItems: 0,
                healthyStockItems: 0,
                stockHealthScore: 100,
                healthStatus: 'OPTIMAL',
                replenishmentList: [],
                recentActivity: []
            };

        res.json(summary);
    } catch (error) {
        console.error('GET DASHBOARD SUMMARY ERROR:', error);
        res.status(500).json({
            message: 'Error fetching summary'
        });
    }
});

// GET one inventory item by ID.
router.get('/:id', async (req, res) => {
    try {
        if (!mongoose.isValidObjectId(req.params.id)) {
            return res.status(400).json({
                message: 'Invalid inventory ID format'
            });
        }

        const item = await Inventory.findById(req.params.id)
            .populate('designId', 'name apparelType');

        if (!item) {
            return res.status(404).json({
                message: 'Inventory item not found'
            });
        }

        if (!(await canAccessDesigner(req.user, item.designerId))) {
            return res.status(403).json({
                message: 'Forbidden: You are not authorized to view this inventory item'
            });
        }

        res.json({
            _id: item._id,
            designerId: item.designerId,
            designId: item.designId?._id || item.designId,
            productName:
                item.productName ||
                item.designId?.name ||
                'Apparel Item',
            apparelType: item.designId?.apparelType || 'tshirt',
            apparelLabel: formatApparelLabel(
                item.designId?.apparelType
            ),
            stockQuantity: item.stockQuantity,
            unitPrice: item.unitPrice,
            totalValue: item.stockQuantity * item.unitPrice,
            __v: item.__v ?? 0,
            createdAt: item.createdAt,
            updatedAt: item.updatedAt
        });
    } catch (error) {
        if (error.name === 'CastError') {
            return res.status(400).json({
                message: 'Invalid inventory ID format'
            });
        }

        console.error('GET INVENTORY ITEM ERROR:', error);
        res.status(500).json({
            message: 'Error fetching inventory item'
        });
    }
});

// PUT update stock quantity or unit price with concurrency control.
router.put('/:id', inventoryWriteLimiter, async (req, res) => {
    try {
        if (!mongoose.isValidObjectId(req.params.id)) {
            return res.status(400).json({
                message: 'Invalid inventory ID format'
            });
        }

        // Load current record for ownership and version checks.
        const currentItem = await Inventory.findById(req.params.id);

        if (!currentItem) {
            return res.status(404).json({
                message: 'Inventory item not found'
            });
        }

        // Designers may edit their own items; managers only items of designers they are linked to.
        if (!(await canAccessDesigner(req.user, currentItem.designerId))) {
            return res.status(403).json({
                message: 'Forbidden: You are not authorized to modify this inventory item'
            });
        }
        const targetDesignerId = currentItem.designerId;

        const {
            stockQuantity,
            unitPrice,
            action,
            quantity,
            expectedVersion,
            version,
            note
        } = req.body;

        const requestedVersion = expectedVersion !== undefined
            ? expectedVersion
            : version;

        // Compare-and-swap: prevent overwriting a record changed by
        // another request after it was read.
        const filter = {
            _id: req.params.id,
            designerId: targetDesignerId
        };

        let expectedVersionForWrite;

        if (requestedVersion !== undefined) {
            const vNum = Number(requestedVersion);

            if (!Number.isInteger(vNum) || vNum < 0) {
                return res.status(400).json({
                    message: 'Version must be a non-negative integer'
                });
            }

            expectedVersionForWrite = vNum;
        } else {
            expectedVersionForWrite = Number.isInteger(currentItem.__v)
                ? currentItem.__v
                : null;
        }

        if (expectedVersionForWrite !== null) {
            filter.__v = expectedVersionForWrite;
        } else {
            // Support older documents without a version field.
            filter.$or = [
                { __v: { $exists: false } },
                { __v: null }
            ];
        }

        let updatePipeline;

        if (action !== undefined) {
            // Relative stock adjustment: add or reduce.
            if (action !== 'add' && action !== 'reduce') {
                return res.status(400).json({
                    message: 'Invalid action. Action must be "add" or "reduce"'
                });
            }

            if (quantity === undefined) {
                return res.status(400).json({
                    message: 'Quantity is required when action is specified'
                });
            }

            const numQty = Number(quantity);

            if (!Number.isInteger(numQty) || numQty <= 0) {
                return res.status(400).json({
                    message: 'Quantity must be a positive integer'
                });
            }

            if (numQty > MAX_QTY) {
                return res.status(400).json({
                    message: `Quantity cannot exceed ${MAX_QTY}`
                });
            }

            if (action === 'reduce') {
                if (currentItem.stockQuantity < numQty) {
                    return res.status(400).json({
                        message: `Insufficient stock: requested reduction of ${numQty} exceeds available stock (${currentItem.stockQuantity})`,
                        availableStock: currentItem.stockQuantity
                    });
                }

                // Enforce the stock boundary inside the atomic update too.
                filter.stockQuantity = { $gte: numQty };
            }

            const delta = action === 'add' ? numQty : -numQty;

            const logNote = safeNote(
                note,
                action === 'add'
                    ? `Replenished +${numQty} units`
                    : `Dispatched -${numQty} units`
            );

            updatePipeline = [
                {
                    $set: {
                        __v: {
                            $add: [
                                { $ifNull: ['$__v', 0] },
                                1
                            ]
                        },
                        stockQuantity: {
                            $add: ['$stockQuantity', delta]
                        },
                        recentChanges: {
                            $slice: [
                                {
                                    $concatArrays: [
                                        [{
                                            action,
                                            quantity: numQty,
                                            previousStock: '$stockQuantity',
                                            newStock: {
                                                $add: [
                                                    '$stockQuantity',
                                                    delta
                                                ]
                                            },
                                            note: logNote,
                                            timestamp: '$$NOW'
                                        }],
                                        {
                                            $ifNull: [
                                                '$recentChanges',
                                                []
                                            ]
                                        }
                                    ]
                                },
                                25
                            ]
                        },
                        updatedAt: '$$NOW'
                    }
                }
            ];
        } else {
            // Absolute updates: stockQuantity, unitPrice, lowStockThreshold.
            let hasChanges = false;

            const setStage = {
                __v: {
                    $add: [
                        { $ifNull: ['$__v', 0] },
                        1
                    ]
                },
                updatedAt: '$$NOW'
            };

            if (stockQuantity !== undefined) {
                const numStock = Number(stockQuantity);

                if (!Number.isInteger(numStock) || numStock < 0) {
                    return res.status(400).json({
                        message: 'stockQuantity must be a non-negative integer'
                    });
                }

                if (numStock > MAX_QTY) {
                    return res.status(400).json({
                        message: `stockQuantity cannot exceed ${MAX_QTY}`
                    });
                }

                setStage.stockQuantity = numStock;

                setStage.recentChanges = {
                    $cond: {
                        if: { $ne: ['$stockQuantity', numStock] },
                        then: {
                            $slice: [
                                {
                                    $concatArrays: [
                                        [{
                                            action: 'set',
                                            quantity: {
                                                $abs: {
                                                    $subtract: [
                                                        numStock,
                                                        '$stockQuantity'
                                                    ]
                                                }
                                            },
                                            previousStock: '$stockQuantity',
                                            newStock: numStock,
                                            note: safeNote(
                                                note,
                                                `Manual adjustment to ${numStock} units`
                                            ),
                                            timestamp: '$$NOW'
                                        }],
                                        {
                                            $ifNull: [
                                                '$recentChanges',
                                                []
                                            ]
                                        }
                                    ]
                                },
                                25
                            ]
                        },
                        else: {
                            $ifNull: ['$recentChanges', []]
                        }
                    }
                };

                hasChanges = true;
            }

            if (unitPrice !== undefined) {
                const numPrice = Number(unitPrice);

                if (!Number.isFinite(numPrice) || numPrice < 0) {
                    return res.status(400).json({
                        message: 'unitPrice must be a non-negative finite number'
                    });
                }

                if (numPrice > MAX_PRICE) {
                    return res.status(400).json({
                        message: `unitPrice cannot exceed ${MAX_PRICE}`
                    });
                }

                setStage.unitPrice = numPrice;
                hasChanges = true;
            }

            if (req.body.lowStockThreshold !== undefined) {
                const numThresh = Number(req.body.lowStockThreshold);

                if (!Number.isInteger(numThresh) || numThresh < 1) {
                    return res.status(400).json({
                        message: 'lowStockThreshold must be an integer >= 1'
                    });
                }

                setStage.lowStockThreshold = numThresh;
                hasChanges = true;
            }

            if (!hasChanges) {
                return res.status(400).json({
                    message: 'No valid update fields provided'
                });
            }

            updatePipeline = [{ $set: setStage }];
        }


        // Execute atomic update. Retry stale-version conflicts for
        // relative stock adjustments; keep absolute edits conflict-safe.
        let updatedItem = null;
        const hasExplicitVersion = requestedVersion !== undefined;
        const maxAttempts = action !== undefined && !hasExplicitVersion ? 5 : 1;

        for (let attempt = 0; attempt < maxAttempts; attempt++) {
            updatedItem = await Inventory.findOneAndUpdate(
                filter,
                updatePipeline,
                { returnDocument: 'after', updatePipeline: true }
            );

            if (updatedItem) {
                break;
            }

            const latestDoc = await Inventory.findOne({
                _id: req.params.id,
                designerId: targetDesignerId
            });

            if (!latestDoc) {
                return res.status(404).json({
                    message: 'Inventory item no longer exists'
                });
            }

            const versionChanged =
                expectedVersionForWrite !== null
                    ? latestDoc.__v !== expectedVersionForWrite
                    : Number.isInteger(latestDoc.__v);

            // Retry relative adjustments after refreshing the version filter.
            if (
                versionChanged &&
                action !== undefined &&
                attempt < maxAttempts - 1
            ) {
                expectedVersionForWrite = Number.isInteger(latestDoc.__v)
                    ? latestDoc.__v
                    : null;

                if (expectedVersionForWrite !== null) {
                    filter.__v = expectedVersionForWrite;
                    delete filter.$or;
                } else {
                    delete filter.__v;
                    filter.$or = [
                        { __v: { $exists: false } },
                        { __v: null }
                    ];
                }

                // Recheck stock after a concurrent reduction.
                if (
                    action === 'reduce' &&
                    latestDoc.stockQuantity < Number(quantity)
                ) {
                    return res.status(400).json({
                        message: `Insufficient stock: only ${latestDoc.stockQuantity} units available`,
                        availableStock: latestDoc.stockQuantity
                    });
                }

                continue;
            }

            if (
                action === 'reduce' &&
                latestDoc.stockQuantity < Number(quantity)
            ) {
                return res.status(400).json({
                    message: `Insufficient stock: only ${latestDoc.stockQuantity} units available`,
                    availableStock: latestDoc.stockQuantity
                });
            }

            if (versionChanged) {
                return res.status(409).json({
                    message: 'Conflict: Stale version detected. The inventory record has been modified concurrently. Refresh and retry.',
                    currentVersion: latestDoc.__v,
                    expectedVersion: expectedVersionForWrite
                });
            }

            return res.status(409).json({
                message: 'Concurrent update conflict. Please retry your request with latest inventory state.',
                currentStock: latestDoc.stockQuantity,
                currentVersion: latestDoc.__v
            });
        }

        if (!updatedItem) {
            return res.status(409).json({
                message: 'Inventory changed repeatedly. Please retry.'
            });
        }


        // Record what an inventory manager changed so the designer can review it.
        // Logging is best effort: a logging failure must never undo or block the stock update.
        if (req.user.role === 'inventory') {
            try {
                const entries = buildActivityEntries({
                    currentItem,
                    updatedItem,
                    body: req.body,
                    actor: req.user
                });
                if (entries.length) await ActivityLog.insertMany(entries);
            } catch (logErr) {
                console.error('ACTIVITY LOG ERROR:', logErr.message || logErr);
            }
        }

        return res.json({
            _id: updatedItem._id,
            designerId: updatedItem.designerId,
            designId: updatedItem.designId,
            productName: updatedItem.productName,
            stockQuantity: updatedItem.stockQuantity,
            unitPrice: updatedItem.unitPrice,
            totalValue: updatedItem.stockQuantity * updatedItem.unitPrice,
            lowStockThreshold: updatedItem.lowStockThreshold || 15,
            recentChanges: updatedItem.recentChanges || [],
            __v: updatedItem.__v,
            updatedAt: updatedItem.updatedAt
        });
    } catch (error) {
        if (error.name === 'CastError') {
            return res.status(400).json({
                message: 'Invalid inventory ID format'
            });
        }

        console.error('UPDATE INVENTORY ERROR:', error);
        return res.status(500).json({
            message: 'Error updating inventory'
        });
    }
});

module.exports = router;