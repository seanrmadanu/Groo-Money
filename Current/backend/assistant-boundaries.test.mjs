import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { randomUUID } from 'node:crypto';
import * as cloud from './assistant-ledger.mjs';
import { makeRedactor, transactionReference, resolveTransaction } from './assistant-privacy.mjs';

const fixture = JSON.parse(await readFile(new URL('../shared/assistant-funding.json', import.meta.url)));
const now = new Date(fixture.now);
const accountID = fixture.ledger.accounts[0].id, categoryID = fixture.ledger.categories[0].id;
const otherCategoryID = fixture.ledger.categories[1].id;
const stamp = () => randomUUID().toUpperCase();
function state() {
  const s = cloud.newCloudState('synthetic-owner');
  cloud.publishLedger(s, { expectedRevision: 0, timeZone: fixture.timeZone, ledger: structuredClone(fixture.ledger) }, now);
  return s;
}
function command(s, kind, args, extra = {}) {
  return { requestID: randomUUID(), issuedAt: fixture.now, expectedRevision: s.revision, kind, arguments: args, ...extra };
}
function change(s, kind, args, extra = {}) { return cloud.applyAssistantChange(s, command(s, kind, args, extra), 'chatgpt', now); }
function rejectsAtomic(s, kind, args, status = 400, extra = {}) {
  const before = structuredClone(s);
  assert.throws(() => change(s, kind, args, extra), error => error instanceof cloud.LedgerFault && error.status === status);
  assert.deepEqual(s, before, 'failed change must preserve ledger, revision, events and request keys');
}
const purchase = extra => ({ accountID, categoryID, merchant: 'Synthetic lunch', amountCents: 1200, date: fixture.now, deductFromBalance: false, ...extra });
const grocery = extra => ({ name: 'Synthetic apples', quantity: 1, unit: 'each', remind: false, ...extra });
const recurring = extra => ({ name: 'Synthetic membership', amountCents: 1200, categoryID, cycle: 'Monthly', nextDue: '2026-12-01T19:00:00Z', remind: false, ...extra });

for (const [label, patch] of [
  ['zero cents', { amountCents: 0 }], ['negative cents', { amountCents: -1 }],
  ['fractional cents', { amountCents: 1.25 }], ['unsafe cents', { amountCents: Number.MAX_SAFE_INTEGER + 1 }],
  ['over-limit cents', { amountCents: 100_000_000_000 }], ['blank merchant', { merchant: '  ' }],
  ['control character merchant', { merchant: 'Lunch\nsecret' }], ['long merchant', { merchant: 'x'.repeat(201) }],
  ['invalid date', { date: 'invalid' }], ['future purchase', { date: '2026-11-02T19:00:00Z' }],
  ['missing balance decision', { deductFromBalance: undefined }], ['nonboolean balance decision', { deductFromBalance: 'false' }],
  ['unknown account', { accountID: stamp() }], ['unknown envelope', { categoryID: stamp() }],
  ['unknown fixed expense', { fixedExpenseID: stamp() }], ['invalid note', { note: 123 }],
]) test(`purchase rejects ${label} without consuming its request`, () => rejectsAtomic(state(), 'record_purchase', purchase(patch)));

test('a failed request can be corrected and saved with the same idempotency key', () => {
  const s = state(), requestID = randomUUID();
  rejectsAtomic(s, 'record_purchase', purchase({ amountCents: -1 }), 400, { requestID });
  change(s, 'record_purchase', purchase(), { requestID });
  assert.equal(s.ledger.expenses.length, 1);
  assert.equal(Object.keys(s.requests).length, 1);
});

test('deduction that would overflow the allowed negative balance rejects atomically', () => {
  const s = state(); s.ledger.accounts[0].available = -99_999_999_999;
  rejectsAtomic(s, 'record_purchase', purchase({ amountCents: 1, deductFromBalance: true }));
});

test('request timestamps accept the 24-hour boundary and reject one millisecond beyond it', () => {
  const s = state();
  rejectsAtomic(s, 'record_purchase', purchase(), 400, { issuedAt: new Date(+now - 86400001).toISOString() });
  change(s, 'record_purchase', purchase(), { issuedAt: new Date(+now - 86400000).toISOString() });
  assert.equal(s.ledger.expenses.length, 1);
});

test('canonical replay ignores object-key order while preserving the original result', () => {
  const s = state(), c = command(s, 'record_purchase', purchase()), saved = cloud.applyAssistantChange(s, c, 'chatgpt', now);
  const reordered = Object.fromEntries(Object.entries(c).reverse());
  reordered.arguments = Object.fromEntries(Object.entries(c.arguments).reverse());
  assert.deepEqual(cloud.applyAssistantChange(s, reordered, 'chatgpt', now), { ...saved, repeated: true });
  assert.equal(s.revision, 2);
});

test('recent request limit fails closed and an expired request no longer consumes capacity', () => {
  const s = state();
  s.requests = Object.fromEntries(Array.from({ length: 5000 }, (_, i) => ['saved-' + i, { savedAt: +now }]));
  rejectsAtomic(s, 'record_purchase', purchase(), 429);
  s.requests['saved-0'].savedAt = +now - 2 * 86400000;
  change(s, 'record_purchase', purchase());
  assert.equal(Object.keys(s.requests).length, 5000);
  assert.equal(s.requests['saved-0'], undefined);
});

test('successful saves retain at most the latest 500 activity events', () => {
  const s = state(); s.events = Array.from({ length: 500 }, (_, i) => ({ id: 'old-' + i }));
  const r = change(s, 'record_purchase', purchase());
  assert.equal(s.events.length, 500); assert.equal(s.events[0].id, 'old-1'); assert.equal(s.events.at(-1).id, r.actionID);
});

for (const [label, patch] of [
  ['transfer', { isTransfer: true }], ['credit', { amountCents: -1000 }], ['zero amount', { amountCents: 0 }],
  ['foreign currency', { currency: 'CAD' }], ['missing currency', { currency: null }],
]) test(`categorization rejects ${label} without creating a purchase`, () => {
  const s = state(); Object.assign(s.ledger.bankActivity[0].transactions[0], patch);
  rejectsAtomic(s, 'categorize_transaction', { transactionID: 'production:bank:coffee', categoryID });
});

test('archived bank accounts block both categorization and note writes', () => {
  const s = state(); s.ledger.accounts[0].isArchived = true;
  rejectsAtomic(s, 'categorize_transaction', { transactionID: 'production:bank:coffee', categoryID });
  rejectsAtomic(s, 'transaction_note', { transactionID: 'production:bank:coffee', note: 'Unavailable' });
});

test('bank amount edits and invalid manual receipt matches reject atomically', () => {
  const s = state(), r = change(s, 'categorize_transaction', { transactionID: 'production:bank:coffee', categoryID });
  rejectsAtomic(s, 'edit_purchase', { expenseID: r.entityID, merchant: 'Edited', amountCents: 1, categoryID, date: fixture.now, note: '' });
  const fresh = state();
  rejectsAtomic(fresh, 'categorize_transaction', { transactionID: 'production:bank:coffee', categoryID, matchExpenseID: stamp() });
});

test('fixed expenses create and update attribution, reject duplicates, and release only unpaid reserves', () => {
  const s = state(), created = change(s, 'fixed_expense', { name: '  Utilities  ', amountCents: 5000 });
  assert.equal(s.ledger.monthlyFixedExpenses['2026-11'].at(-1).name, 'Utilities');
  assert.equal(s.ledger.monthlyFixedExpenses['2026-11'].at(-1).assistantOrigin.provider, 'chatgpt');
  rejectsAtomic(s, 'fixed_expense', { name: 'utilities', amountCents: 5000 }, 409);
  change(s, 'fixed_expense', { fixedExpenseID: created.entityID, name: 'Utilities', amountCents: 7000 });
  assert.equal(s.ledger.monthlyFixedExpenses['2026-11'].at(-1).assistantLastEdit.provider, 'chatgpt');
  const fixedExpenseID = fixture.ledger.fixedExpenses[0].id;
  change(s, 'record_purchase', purchase({ amountCents: 5000, fixedExpenseID }));
  assert.equal(cloud.funding(s.ledger, now, fixture.timeZone).reserve, 22000);
  change(s, 'archive_item', { itemKind: 'fixed_expense', itemID: fixedExpenseID, action: 'archive' });
  assert.equal(cloud.funding(s.ledger, now, fixture.timeZone).reserve, 7000);
  rejectsAtomic(s, 'record_purchase', purchase({ fixedExpenseID }));
  change(s, 'archive_item', { itemKind: 'fixed_expense', itemID: fixedExpenseID, action: 'restore' });
  assert.equal(cloud.funding(s.ledger, now, fixture.timeZone).reserve, 22000);
});

for (const [label, args] of [
  ['missing envelope', { totalCents: 0, allocations: { [categoryID]: 0 } }],
  ['extra envelope', { totalCents: 0, allocations: { [categoryID]: 0, [otherCategoryID]: 0, extra: 0 } }],
  ['array allocations', { totalCents: 0, allocations: [0, 0] }],
  ['fractional allocation', { totalCents: 0, allocations: { [categoryID]: 0.5, [otherCategoryID]: 0 } }],
]) test(`monthly allocation rejects ${label}`, () => rejectsAtomic(state(), 'monthly_allocations', args));

test('a case-insensitive duplicate envelope name cannot replace an existing envelope', () => {
  const s = state(); rejectsAtomic(s, 'save_envelope', { name: 'gROCERIES', symbol: 'tag', allocationCents: 0 }, 409);
});

for (const [label, patch] of [
  ['zero quantity', { quantity: 0 }], ['excessive quantity', { quantity: 1000 }], ['fractional quantity', { quantity: 1.5 }],
  ['invalid checked status', { checked: 'yes' }], ['invalid planned date', { plannedAt: 'invalid' }],
]) test(`grocery rejects ${label} atomically`, () => rejectsAtomic(state(), 'save_grocery', grocery(patch)));

test('grocery edits clear planned dates, retain origin, and cannot uncheck a linked purchase', () => {
  const s = state(), r = change(s, 'save_grocery', grocery({ plannedAt: fixture.now, checked: true }));
  change(s, 'save_grocery', grocery({ groceryID: r.entityID, plannedAt: null, quantity: 999 }));
  assert.equal(s.ledger.groceries[0].plannedAt, null); assert.equal(s.ledger.groceries[0].quantity, 999);
  assert.equal(s.ledger.groceries[0].assistantOrigin.provider, 'chatgpt');
  assert.equal(s.ledger.groceries[0].assistantLastEdit.provider, 'chatgpt');
  s.ledger.groceries[0].expenseID = stamp();
  rejectsAtomic(s, 'save_grocery', grocery({ groceryID: r.entityID, checked: false }));
});

test('grocery price invalid amounts and dates leave its observations unchanged', () => {
  const s = state(), r = change(s, 'save_grocery', grocery());
  for (const patch of [{ priceCents: 0 }, { priceCents: 1.5 }, { date: 'invalid' }, { storeName: ' ' }])
    rejectsAtomic(s, 'grocery_price', { groceryID: r.entityID, priceCents: 100, storeName: 'Market', date: fixture.now, ...patch });
});

for (const [label, patch] of [
  ['zero amount', { amountCents: 0 }], ['unknown cycle', { cycle: 'Daily' }], ['invalid due date', { nextDue: 'invalid' }],
  ['invalid reminders', { remind: 'yes' }], ['unknown envelope', { categoryID: stamp() }],
]) test(`recurring payment rejects ${label} without saving`, () => rejectsAtomic(state(), 'save_recurring', recurring(patch)));

test('recurring edits retain the anchor until the due date changes', () => {
  const s = state(), r = change(s, 'save_recurring', recurring());
  change(s, 'save_recurring', recurring({ recurringID: r.entityID, amountCents: 1500 }));
  assert.equal(s.ledger.recurring[0].recurrenceAnchor, '2026-12-01T19:00:00Z');
  change(s, 'save_recurring', recurring({ recurringID: r.entityID, nextDue: '2026-12-15T19:00:00Z' }));
  assert.equal(s.ledger.recurring[0].recurrenceAnchor, '2026-12-15T19:00:00Z');
});

test('offline accounts permit debt but reject out-of-range balances and duplicate cash wallets', () => {
  const s = state(), r = change(s, 'save_offline_account', { name: 'Cash', balanceCents: -100, isCash: true });
  assert.equal(s.ledger.accounts.at(-1).available, -100);
  rejectsAtomic(s, 'save_offline_account', { name: 'Second cash', balanceCents: 0, isCash: true }, 409);
  rejectsAtomic(s, 'save_offline_account', { accountID: r.entityID, name: 'Cash', balanceCents: -100_000_000_000, isCash: true });
});

test('grocery restore removes broken purchase links when its purchase no longer exists', () => {
  const s = state(), r = change(s, 'save_grocery', grocery());
  Object.assign(s.ledger.groceries[0], { expenseID: stamp(), purchasedAt: fixture.now, checked: true });
  change(s, 'archive_item', { itemKind: 'grocery', itemID: r.entityID, action: 'archive' });
  change(s, 'archive_item', { itemKind: 'grocery', itemID: r.entityID, action: 'restore' });
  assert.equal(s.ledger.groceries[0].expenseID, undefined); assert.equal(s.ledger.groceries[0].purchasedAt, undefined);
  assert.equal(s.ledger.groceries[0].checked, false);
});

test('recurring restore replaces a removed envelope with Uncategorized', () => {
  const s = state(), r = change(s, 'save_recurring', recurring());
  change(s, 'archive_item', { itemKind: 'recurring', itemID: r.entityID, action: 'archive' });
  change(s, 'archive_item', { itemKind: 'envelope', itemID: categoryID, action: 'archive' });
  change(s, 'archive_item', { itemKind: 'recurring', itemID: r.entityID, action: 'restore' });
  assert.equal(s.ledger.categories.find(c => c.id === s.ledger.recurring[0].categoryID).name, 'Uncategorized');
});

test('envelope restore preserves a purchase that the user reassigned after archive', () => {
  const s = state(), p = change(s, 'record_purchase', purchase());
  change(s, 'archive_item', { itemKind: 'envelope', itemID: categoryID, action: 'archive' });
  change(s, 'edit_purchase', { expenseID: p.entityID, merchant: 'Lunch', amountCents: 1200, categoryID: otherCategoryID, date: fixture.now, note: '' });
  change(s, 'archive_item', { itemKind: 'envelope', itemID: categoryID, action: 'restore' });
  assert.equal(s.ledger.expenses[0].categoryID, otherCategoryID);
});

test('purchase restore after a new balance snapshot never deducts an old purchase again', () => {
  const s = state(); s.ledger.accounts[0].balanceRevision = stamp();
  const p = change(s, 'record_purchase', purchase({ deductFromBalance: true }));
  change(s, 'archive_item', { itemKind: 'purchase', itemID: p.entityID, action: 'archive' });
  Object.assign(s.ledger.accounts[0], { available: 42000, balanceRevision: stamp() });
  change(s, 'archive_item', { itemKind: 'purchase', itemID: p.entityID, action: 'restore' });
  assert.equal(s.ledger.accounts[0].available, 42000); assert.equal(s.ledger.expenses[0].balanceAppliedAt, undefined);
});

test('offline account archive moves only its history and clears the primary account', () => {
  const s = state(), a = change(s, 'save_offline_account', { name: 'Offline debit', balanceCents: 5000, isCash: false });
  const p = change(s, 'record_purchase', purchase({ accountID: a.entityID }));
  const g = change(s, 'save_grocery', grocery());
  Object.assign(s.ledger.groceries[0], { expenseID: p.entityID, checked: true });
  cloud.publishLedger(s, { expectedRevision: s.revision, timeZone: fixture.timeZone, ledger: { ...s.ledger, primaryAccountID: a.entityID }, appAccessVersion: 1 }, now);
  change(s, 'archive_item', { itemKind: 'account', itemID: a.entityID, action: 'archive' });
  assert.equal(s.ledger.primaryAccountID, undefined); assert.equal(s.ledger.expenses.length, 0); assert.equal(s.ledger.groceries.length, 0);
  assert.equal(s.ledger.archivedCards[0].groceries[0].id, g.entityID); assert.equal(s.ledger.accounts[0].isArchived, undefined);
  rejectsAtomic(s, 'archive_item', { itemKind: 'account', itemID: a.entityID, action: 'archive' }, 409);
});

test('offline account restore with conflicting or historical bank data rolls back every staged addition', () => {
  for (const withBankHistory of [false, true]) {
    const s = state(), id = stamp(), expense = { id: stamp(), merchant: 'Archived', amount: 700, accountID: id, categoryID, date: fixture.now, note: '' };
    s.ledger.accounts.push({ id, name: 'Offline', available: 0, isArchived: true });
    s.ledger.archivedCards = [{ id, expenses: [expense], groceries: [], recurring: [], bankItems: withBankHistory ? [{ transactions: [{ id: 'bank' }] }] : [], details: {} }];
    if (!withBankHistory) s.ledger.expenses.push(structuredClone(expense));
    rejectsAtomic(s, 'archive_item', { itemKind: 'account', itemID: id, action: 'restore' }, withBankHistory ? 400 : 409);
  }
});

test('app list pagination reports totals, stable offsets and an empty final page', () => {
  const s = state(); for (let i = 0; i < 3; i++) change(s, 'save_grocery', grocery({ name: 'Item ' + i }));
  const first = cloud.readAppSection(s, { section: 'groceries', limit: 2 }, now);
  assert.equal(first.total, 3); assert.equal(first.items.length, 2); assert.equal(first.nextOffset, 2);
  assert.equal(cloud.readAppSection(s, { section: 'groceries', limit: 2, offset: 2 }, now).nextOffset, null);
  assert.deepEqual(cloud.readAppSection(s, { section: 'groceries', offset: 10 }, now).items, []);
  for (const query of [{ offset: -1 }, { offset: 0.5 }, { limit: 0 }, { limit: 101 }, { limit: 1.5 }, { section: 'credentials' }])
    assert.throws(() => cloud.readAppSection(s, { section: 'groceries', ...query }, now), cloud.LedgerFault);
});

test('reports include all records beyond the 100-purchase display limit', () => {
  const s = state(); s.ledger.bankActivity = [];
  s.ledger.expenses = Array.from({ length: 125 }, (_, i) => ({ id: stamp(), merchant: 'Purchase ' + i, amount: 100, accountID, categoryID, date: fixture.now, note: '' }));
  assert.equal(cloud.findPurchases(s).purchases.length, 100);
  const r = cloud.readAppSection(s, { section: 'report', from: '2026-11-01', to: '2026-11-01' }, now);
  assert.equal(r.purchaseCount, 125); assert.equal(r.totalCents, 12500); assert.equal(r.days[0].spentCents, 12500);
});

test('report duplicate matching requires a unique merchant, amount, account and local day', () => {
  const s = state();
  change(s, 'record_purchase', purchase({ merchant: 'COF-FEE', amountCents: 1000, confirmDistinct: true }));
  assert.equal(cloud.readAppSection(s, { section: 'report' }, now).totalCents, 1000);
  s.ledger.bankActivity[0].transactions.push({ ...s.ledger.bankActivity[0].transactions[0], id: 'production:bank:second-coffee' });
  const ambiguous = cloud.readAppSection(s, { section: 'report' }, now);
  assert.equal(ambiguous.totalCents, 3000); assert.equal(ambiguous.unassignedCents, 2000);
});

test('archived bank purchases disappear from report totals without removing provider history', () => {
  const s = state(), p = change(s, 'categorize_transaction', { transactionID: 'production:bank:coffee', categoryID });
  change(s, 'archive_item', { itemKind: 'purchase', itemID: p.entityID, action: 'archive' });
  assert.equal(cloud.readAppSection(s, { section: 'report' }, now).totalCents, 0);
  assert.equal(s.ledger.bankActivity[0].transactions.length, 1);
});

test('shopping excludes fixed payments from envelope usage while reserving unpaid obligations', () => {
  const s = state(); s.ledger.categories[0].limit = 5000; s.ledger.monthlyAllocation = 5000;
  change(s, 'record_purchase', purchase({ amountCents: 2000, fixedExpenseID: fixture.ledger.fixedExpenses[0].id }));
  const r = cloud.readAppSection(s, { section: 'shopping', categoryID, amountCents: 5000 }, now);
  assert.equal(r.fits, true); assert.equal(r.envelopeAfterCents, 0); assert.equal(r.cashAfterCents, 27000);
  assert.throws(() => cloud.readAppSection(s, { section: 'shopping', categoryID, amountCents: 0 }, now), cloud.LedgerFault);
});

test('privacy redaction covers archived bank identifiers and preserves ordinary financial labels', () => {
  const s = state();
  s.ledger.archivedCards = [{ bankItems: [{ id: 'archived-item-private', transactions: [{ id: 'production:archived:txn-private', accountKey: 'production:archived-account-private', pendingID: 'production:archived:pending-private' }] }], expenses: [] }];
  const clean = makeRedactor(s.ledger);
  const text = clean('archived-item-private production:archived:txn-private production:archived-account-private production:archived:pending-private; Groceries $12.34');
  assert.equal(text.includes('private'), true); // Redaction markers remain readable.
  for (const value of ['archived-item-private', 'txn-private', 'archived-account-private', 'pending-private']) assert.equal(text.includes(value), false);
  assert.ok(text.endsWith('Groceries $12.34'));
  assert.equal(resolveTransaction(s.ledger, transactionReference('production:bank:coffee')).id, 'production:bank:coffee');
});

test('bank privacy wipe clears bank-linked archived history, primary selection, grocery links and grants', () => {
  const s = state(), p = change(s, 'categorize_transaction', { transactionID: 'production:bank:coffee', categoryID });
  const g = change(s, 'save_grocery', grocery());
  Object.assign(s.ledger.groceries[0], { expenseID: p.entityID, purchasedAt: fixture.now, checked: true, remind: true });
  s.ledger.primaryAccountID = accountID;
  s.ledger.archivedCards = [{ id: accountID, expenses: [], bankItems: [{ id: 'private' }] }];
  s.connections = { active: { id: 'grant' } };
  cloud.wipeCloudBankRecords(s);
  assert.equal(s.ledger.primaryAccountID, undefined); assert.deepEqual(s.ledger.archivedCards, []);
  assert.equal(s.ledger.groceries[0].id, g.entityID); assert.equal(s.ledger.groceries[0].checked, false); assert.equal(s.ledger.groceries[0].remind, false);
  assert.equal(s.ledger.groceries[0].expenseID, undefined); assert.deepEqual(s.connections, {}); assert.deepEqual(s.requests, {}); assert.deepEqual(s.events, []);
  assert.throws(() => cloud.readAppSection(s), error => error.status === 403);
});

for (const [label, mutate] of [
  ['demo ledger', l => { l.isDemo = true; }], ['wrong schema', l => { l.schemaVersion = 2; }],
  ['case-insensitive duplicate account IDs', l => { l.accounts.push({ ...l.accounts[0], id: accountID.toLowerCase() }); }],
  ['invalid Gregorian bank date', l => { l.bankActivity[0].transactions[0].date = '2026-02-30'; }],
  ['duplicate bank transaction IDs', l => { l.bankActivity[0].transactions.push({ ...l.bankActivity[0].transactions[0] }); }],
  ['prototype key', l => { l.extra = JSON.parse('{"constructor":{"x":1}}'); }],
]) test(`phone publish rejects ${label} atomically`, () => {
  const s = state(), before = structuredClone(s), ledger = structuredClone(s.ledger); mutate(ledger);
  assert.throws(() => cloud.publishLedger(s, { expectedRevision: s.revision, timeZone: fixture.timeZone, ledger }, now), cloud.LedgerFault);
  assert.deepEqual(s, before);
});

test('phone publish rejects invalid time zones and excessive nested data without mutation', () => {
  const s = state(), before = structuredClone(s), ledger = structuredClone(s.ledger);
  assert.throws(() => cloud.publishLedger(s, { expectedRevision: s.revision, timeZone: 'Invalid/Zone', ledger }, now), cloud.LedgerFault);
  let node = ledger; for (let i = 0; i < 45; i++) node = node.extra = {};
  assert.throws(() => cloud.publishLedger(s, { expectedRevision: s.revision, timeZone: fixture.timeZone, ledger }, now), cloud.LedgerFault);
  assert.deepEqual(s, before);
});

const optionalBooleanFields = [
  ['account', 'isCash'], ['account', 'needsReconnection'], ['account', 'isArchived'], ['account', 'usesStandardCardDisplay'],
  ['grocery', 'remind'], ['recurring', 'renewalAmountUnknown'], ['expense', 'importedFromBank'],
];
function recordForBoolean(l, entity) {
  if (entity === 'account') return l.accounts[0];
  if (entity === 'grocery') {
    const item = { id: stamp(), name: 'Milk', quantity: 1, unit: 'bottle', checked: false, observations: [] };
    l.groceries.push(item); return item;
  }
  if (entity === 'recurring') {
    const item = { id: stamp(), name: 'Membership', amount: 100, categoryID, nextDue: fixture.now, cycle: 'Monthly', remind: false };
    l.recurring.push(item); return item;
  }
  const item = { id: stamp(), merchant: 'Lunch', amount: 100, accountID, categoryID, date: fixture.now, note: '' };
  l.expenses.push(item); return item;
}
for (const [entity, field] of optionalBooleanFields) {
  test(`phone publish rejects malformed ${entity}.${field} without changing saved state`, () => {
    for (const value of ['yes', 0, [], {}]) {
      const s = state(), before = structuredClone(s), ledger = structuredClone(s.ledger);
      recordForBoolean(ledger, entity)[field] = value;
      assert.throws(() => cloud.publishLedger(s, { expectedRevision: s.revision, timeZone: fixture.timeZone, ledger }, now), cloud.LedgerFault);
      assert.deepEqual(s, before);
    }
  });
  test(`phone publish preserves supported optional ${entity}.${field} values`, () => {
    for (const value of [undefined, null, false, true]) {
      const s = state(), ledger = structuredClone(s.ledger), item = recordForBoolean(ledger, entity);
      if (value !== undefined) item[field] = value;
      cloud.publishLedger(s, { expectedRevision: s.revision, timeZone: fixture.timeZone, ledger }, now);
      const list = { account: 'accounts', grocery: 'groceries', recurring: 'recurring', expense: 'expenses' }[entity];
      assert.equal(s.ledger[list].find(x => x.id === item.id)[field], value);
    }
  });
}
