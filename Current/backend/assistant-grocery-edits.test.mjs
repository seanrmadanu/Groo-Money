import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import { applyAssistantChange, findPurchases, newCloudState, publishLedger, readAppSection } from './assistant-ledger.mjs';

const fixture = JSON.parse(await readFile(new URL('../shared/assistant-funding.json', import.meta.url)));
const now = new Date(fixture.now);
const accountID = fixture.ledger.accounts[0].id;
const categoryID = fixture.ledger.categories[0].id;
const first = 'production:synthetic:grocer-first';
const second = 'production:synthetic:grocer-second';
const manualDate = '2026-10-30T19:30:00Z';

function state(transactions = []) {
  const s = newCloudState('synthetic-owner');
  const ledger = structuredClone(fixture.ledger);
  const base = { ...ledger.bankActivity[0].transactions[0], merchant: 'Test market', amountCents: 2400 };
  ledger.bankActivity[0].transactions = [
    { ...base, id: first },
    { ...base, id: second, merchant: 'Test orchard', date: '2026-10-31' },
    ...transactions.map(transaction => ({ ...base, ...transaction })),
  ];
  ledger.groceries = ['Eggs', 'Milk'].map(name => ({ id: randomUUID(), name, quantity: 1, unit: 'each', checked: false, observations: [], plannedAt: '2026-11-02T19:00:00Z', remind: true }));
  publishLedger(s, { expectedRevision: 0, timeZone: fixture.timeZone, ledger }, now);
  return s;
}

function command(s, kind, args) {
  return { requestID: randomUUID(), issuedAt: fixture.now, expectedRevision: s.revision, kind, arguments: args };
}
const change = (s, kind, args) => applyAssistantChange(s, command(s, kind, args), 'chatgpt', now);
const grocery = (s, action, args) => change(s, 'grocery_purchase', { groceryID: s.ledger.groceries[0].id, action, ...args });
const findBank = (s, merchant) => findPurchases(s, { merchant }).purchases[0].bankTransactionID;
const readGroceries = s => readAppSection(s, { section: 'groceries' }, now).items;
const manual = args => ({ accountID, categoryID, amountCents: 1700, merchant: 'Test bakery', date: manualDate, deductFromBalance: true, ...args });

function rejectsWithoutChanges(s, operation, message) {
  const before = structuredClone(s);
  assert.throws(operation, message);
  assert.deepEqual(s, before);
}

test('one posted charge verifies multiple groceries without creating an expense or spending again', () => {
  const s = state();
  const { accounts, expenses, bankActivity } = structuredClone(s.ledger);
  const transactionID = findBank(s, 'Test market');
  for (const { id: groceryID } of s.ledger.groceries) {
    const result = grocery(s, 'link_bank', { groceryID, transactionID });
    assert.equal(result.entityID, groceryID);
    assert.equal(s.events.at(-1).entityID, groceryID);
  }
  for (const item of readGroceries(s)) {
    assert.equal(item.checked, true);
    assert.equal(item.purchasedAt, '2026-11-01T07:00:00Z');
    assert.equal(item.remind, true);
    assert.equal(item.bankPurchaseLinked, true);
    assert.equal(item.bankTransactionID, transactionID);
    assert.equal(item.bankPurchaseID, undefined);
    assert.equal(item.assistantLastEdit.provider, 'chatgpt');
    assert.equal(JSON.stringify(item).includes(first), false);
  }
  assert.deepEqual(s.ledger.accounts, accounts);
  assert.deepEqual(s.ledger.expenses, expenses);
  assert.deepEqual(s.ledger.bankActivity, bankActivity);
});

test('replacing and unlinking grocery bank purchases require the observed link', () => {
  const s = state();
  const original = findBank(s, 'Test market'), replacement = findBank(s, 'Test orchard');
  grocery(s, 'link_bank', { transactionID: original });
  rejectsWithoutChanges(s, () => grocery(s, 'link_bank', { transactionID: replacement }), /linked bank purchase changed/i);
  rejectsWithoutChanges(s, () => grocery(s, 'link_bank', { transactionID: replacement, replacingTransactionID: replacement }), /linked bank purchase changed/i);
  grocery(s, 'link_bank', { transactionID: replacement, replacingTransactionID: original });
  assert.equal(readGroceries(s)[0].bankTransactionID, replacement);
  assert.equal(readGroceries(s)[0].purchasedAt, '2026-10-31T07:00:00Z');
  assert.match(s.events.at(-1).title, /replaced/i);
  rejectsWithoutChanges(s, () => grocery(s, 'unlink_bank', { transactionID: original }), /linked bank purchase changed/i);
  grocery(s, 'unlink_bank', { transactionID: replacement });
  assert.equal(readGroceries(s)[0].bankTransactionID, null);
  assert.equal(readGroceries(s)[0].bankPurchaseLinked, false);
  assert.equal(readGroceries(s)[0].purchasedAt, undefined);
  assert.equal(readGroceries(s)[0].checked, false);
  assert.equal(readGroceries(s)[0].remind, true);
});

for (const [label, fields] of [
  ['pending purchase', { pending: true }],
  ['transfer', { isTransfer: true }],
  ['credit', { amountCents: -100 }],
  ['non-USD purchase', { currency: 'CAD' }],
  ['future purchase', { date: '2026-11-02' }],
]) test(`a ${label} cannot verify a grocery`, () => {
  const s = state([{ id: 'production:synthetic:ineligible', merchant: 'Test ineligible', ...fields }]);
  const transactionID = findBank(s, 'Test ineligible');
  rejectsWithoutChanges(s, () => grocery(s, 'link_bank', { transactionID }), /posted USD bank purchase/i);
});

test('grocery bank edits reject raw provider IDs and references to an archived account', () => {
  const s = state(), transactionID = findBank(s, 'Test market');
  rejectsWithoutChanges(s, () => grocery(s, 'link_bank', { transactionID: first }), /opaque bank transaction reference/i);
  grocery(s, 'link_bank', { transactionID });
  rejectsWithoutChanges(s, () => grocery(s, 'unlink_bank', { transactionID: first }), /opaque bank transaction reference/i);
  const ledger = structuredClone(s.ledger);
  ledger.accounts[0].isArchived = true;
  publishLedger(s, { expectedRevision: s.revision, timeZone: fixture.timeZone, ledger, groceryBankLinksVersion: 1 }, now);
  rejectsWithoutChanges(s, () => grocery(s, 'link_bank', { transactionID }), /posted USD bank purchase/i);
});

test('an opaque grocery reference can unlink a transaction missing after a legacy phone sync', () => {
  const s = state();
  const transactionID = findBank(s, 'Test market');
  grocery(s, 'link_bank', { transactionID });
  const ledger = structuredClone(s.ledger);
  delete ledger.groceries[0].bankPurchaseID;
  ledger.bankActivity[0].transactions = ledger.bankActivity[0].transactions.filter(t => t.id !== first);
  publishLedger(s, { expectedRevision: s.revision, timeZone: fixture.timeZone, ledger }, now);
  const item = readGroceries(s)[0];
  assert.equal(item.bankTransactionID, transactionID);
  grocery(s, 'unlink_bank', { transactionID: item.bankTransactionID });
  assert.equal(readGroceries(s)[0].bankPurchaseLinked, false);
});

test('linking an existing manual expense preserves balances and provides a fallback after unlinking a bank charge', () => {
  const s = state();
  const { entityID: expenseID } = change(s, 'record_purchase', manual());
  const { accounts, expenses } = structuredClone(s.ledger);
  grocery(s, 'link_manual', { expenseID });
  const linked = readGroceries(s)[0];
  assert.equal(linked.expenseID, expenseID);
  assert.equal(linked.purchasedAt, manualDate);
  assert.equal(linked.checked, true);
  assert.equal(linked.remind, false);
  const transactionID = findBank(s, 'Test market');
  grocery(s, 'link_bank', { transactionID });
  grocery(s, 'unlink_bank', { transactionID });
  const unlinked = readGroceries(s)[0];
  assert.equal(unlinked.purchasedAt, manualDate);
  assert.equal(unlinked.expenseID, expenseID);
  assert.equal(unlinked.checked, true);
  assert.deepEqual(s.ledger.accounts, accounts);
  assert.deepEqual(s.ledger.expenses, expenses);
});

test('a categorized bank charge cannot be linked as a manual expense', () => {
  const s = state();
  const transactionID = findBank(s, 'Test market');
  const { entityID: expenseID } = change(s, 'categorize_transaction', { categoryID, transactionID });
  rejectsWithoutChanges(s, () => grocery(s, 'link_manual', { expenseID }), /existing manual purchase/i);
});

test('recording a purchase and its grocery association uses one revision and one balance deduction', () => {
  const s = state(), startRevision = s.revision, groceryID = s.ledger.groceries[0].id;
  const cmd = command(s, 'record_purchase', manual({ groceryID }));
  const result = applyAssistantChange(s, cmd, 'chatgpt', now);
  assert.equal(result.revision, startRevision + 1);
  assert.equal(s.ledger.accounts[0].available, 48_300);
  assert.equal(s.ledger.expenses.length, 1);
  assert.equal(s.events.length, 1);
  const item = readGroceries(s)[0];
  assert.equal(item.expenseID, result.entityID);
  assert.equal(item.purchasedAt, manualDate);
  assert.equal(item.checked, true);
  assert.equal(item.remind, false);
  assert.equal(item.assistantLastEdit.actionID, result.actionID);
  assert.equal(applyAssistantChange(s, cmd, 'chatgpt', now).repeated, true);
  assert.equal(s.ledger.accounts[0].available, 48_300);
  rejectsWithoutChanges(s, () => change(s, 'record_purchase', manual({ groceryID, amountCents: 1900 })), /planned grocery/i);
});

test('a missing grocery prevents recording a standalone expense or charging the balance', () => {
  const s = state();
  rejectsWithoutChanges(s, () => change(s, 'record_purchase', manual({ groceryID: randomUUID() })), /grocery.*unavailable/i);
});
