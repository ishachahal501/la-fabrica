const { describe, it } = require('node:test');
const assert = require('node:assert/strict');
const { buildActivityEntries, cleanNote } = require('../utils/activity');

const actor = { _id: 'm1', name: 'Mira Manager', role: 'inventory' };
const current = { productName: 'Tee', stockQuantity: 50, unitPrice: 700, lowStockThreshold: 15 };
const updated = (over = {}) => ({
  _id: 'inv1', designerId: 'd1', designId: 'dz1', productName: 'Tee',
  stockQuantity: 55, unitPrice: 700, lowStockThreshold: 15,
  recentChanges: [{ action: 'add', quantity: 5, previousStock: 50, newStock: 55 }],
  ...over,
});

describe('buildActivityEntries', () => {
  it('records a relative add using the atomic history entry', () => {
    const [e, ...rest] = buildActivityEntries({
      currentItem: current, updatedItem: updated(),
      body: { action: 'add', quantity: 5, note: '  restock  ' }, actor,
    });
    assert.equal(rest.length, 0);
    assert.equal(e.action, 'stock_add');
    assert.equal(e.quantity, 5);
    assert.equal(e.previousStock, 50);
    assert.equal(e.newStock, 55);
    assert.equal(e.note, 'restock');
    assert.equal(e.actorName, 'Mira Manager');
    assert.equal(e.designerId, 'd1');
  });

  it('uses the stock the update really saw when another change raced ahead', () => {
    const [e] = buildActivityEntries({
      currentItem: current,
      updatedItem: updated({ stockQuantity: 48, recentChanges: [{ previousStock: 53, newStock: 48 }] }),
      body: { action: 'reduce', quantity: 5 }, actor,
    });
    assert.equal(e.action, 'stock_reduce');
    assert.equal(e.previousStock, 53);
    assert.equal(e.newStock, 48);
  });

  it('records an absolute stock set, price change and threshold change separately', () => {
    const entries = buildActivityEntries({
      currentItem: current,
      updatedItem: updated({
        stockQuantity: 80, unitPrice: 750, lowStockThreshold: 20,
        recentChanges: [{ previousStock: 50, newStock: 80 }],
      }),
      body: { stockQuantity: 80, unitPrice: 750, lowStockThreshold: 20 }, actor,
    });
    assert.deepEqual(entries.map((e) => e.action), ['stock_set', 'price_change', 'threshold_change']);
    assert.equal(entries[0].quantity, 30);
    assert.equal(entries[1].previousPrice, 700);
    assert.equal(entries[1].newPrice, 750);
    assert.equal(entries[2].previousThreshold, 15);
    assert.equal(entries[2].newThreshold, 20);
  });

  it('skips no-op edits', () => {
    const entries = buildActivityEntries({
      currentItem: current,
      updatedItem: updated({ stockQuantity: 50, recentChanges: [{ previousStock: 50, newStock: 50 }] }),
      body: { stockQuantity: 50, unitPrice: 700, lowStockThreshold: 15 }, actor,
    });
    assert.equal(entries.length, 0);
  });

  it('cleans notes: trims, caps at 200 characters and ignores non-strings', () => {
    assert.equal(cleanNote('x'.repeat(500)).length, 200);
    assert.equal(cleanNote({ $toString: '$$ROOT' }), '');
    assert.equal(cleanNote(undefined), '');
  });
});
