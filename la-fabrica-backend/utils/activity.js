const MAX_NOTE = 200;

function cleanNote(value) {
    return (typeof value === 'string' ? value : '').trim().slice(0, MAX_NOTE);
}

// Turns one successful stock request into audit entries (usually one, sometimes several).
// Stock before/after comes from the atomic history entry the update itself wrote, so it stays
// correct even when two managers update the same item at the same moment.
function buildActivityEntries({ currentItem, updatedItem, body, actor }) {
    const entries = [];
    const base = {
        designerId: updatedItem.designerId,
        actorId: actor._id,
        actorName: actor.name || '',
        actorRole: actor.role === 'designer' ? 'designer' : 'inventory',
        inventoryId: updatedItem._id,
        designId: updatedItem.designId,
        productName: updatedItem.productName || currentItem.productName || 'Apparel item',
        note: cleanNote(body.note)
    };
    const latest = (updatedItem.recentChanges && updatedItem.recentChanges[0]) || null;

    if (body.action === 'add' || body.action === 'reduce') {
        const qty = Number(body.quantity);
        const prev = latest ? latest.previousStock : currentItem.stockQuantity;
        const next = latest ? latest.newStock : updatedItem.stockQuantity;
        entries.push({
            ...base,
            action: body.action === 'add' ? 'stock_add' : 'stock_reduce',
            quantity: qty,
            previousStock: prev,
            newStock: next
        });
        return entries;
    }

    if (body.stockQuantity !== undefined) {
        const prev = latest ? latest.previousStock : currentItem.stockQuantity;
        const next = updatedItem.stockQuantity;
        if (prev !== next) {
            entries.push({
                ...base,
                action: 'stock_set',
                quantity: Math.abs(next - prev),
                previousStock: prev,
                newStock: next
            });
        }
    }
    if (body.unitPrice !== undefined && Number(currentItem.unitPrice) !== Number(updatedItem.unitPrice)) {
        entries.push({
            ...base,
            action: 'price_change',
            previousPrice: currentItem.unitPrice,
            newPrice: updatedItem.unitPrice
        });
    }
    if (body.lowStockThreshold !== undefined) {
        const prevT = currentItem.lowStockThreshold || 15;
        const nextT = updatedItem.lowStockThreshold || 15;
        if (prevT !== nextT) {
            entries.push({
                ...base,
                action: 'threshold_change',
                previousThreshold: prevT,
                newThreshold: nextT
            });
        }
    }
    return entries;
}

module.exports = { buildActivityEntries, cleanNote, MAX_NOTE };
