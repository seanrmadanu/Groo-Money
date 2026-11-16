import test from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { applyAssistantChange, findPurchases, newCloudState, publishLedger, readAppSection } from './assistant-ledger.mjs';

const fixture = JSON.parse(await readFile(new URL('../shared/assistant-funding.json', import.meta.url)));
const now = new Date(fixture.now);
const cardID = fixture.ledger.accounts[0].id;
const cardKey = fixture.ledger.accounts[0].bankAccountKey;
const categoryID = fixture.ledger.categories[0].id;
const siblingID = 'BBBBBBBB-BBBB-4BBB-8BBB-BBBBBBBBBBBB';
const cashID = 'CCCCCCCC-CCCC-4CCC-8CCC-CCCCCCCCCCCC';
const receiptID = '11111111-1111-4111-8111-111111111112';
const siblingReceiptID = '11111111-1111-4111-8111-111111111113';
const bankID = 'production:bank:coffee';
const oldBankID = 'production:old:restaurant';
const missingBankID = 'production:old:missing';
const siblingBankID = 'production:bank:sibling';
const newSiblingBankID = 'production:bank:sibling-new';
const manualGroceryID = '22222222-2222-4222-8222-222222222223';
const bankGroceryID = '22222222-2222-4222-8222-222222222224';
const siblingGroceryID = '22222222-2222-4222-8222-222222222225';
const billID = '33333333-3333-4333-8333-333333333334';
const siblingBillID = '33333333-3333-4333-8333-333333333335';

function publish(state, ledger) {
  return publishLedger(state, { expectedRevision: state.revision, ledger, timeZone: fixture.timeZone, groceryBankLinksVersion: 1 }, now);
}

function change(state, kind, args) {
  return applyAssistantChange(state, { requestID: randomUUID(), expectedRevision: state.revision, issuedAt: fixture.now, kind, arguments: args }, 'chatgpt', now);
}

function archive(state, action) {
  return change(state, 'archive_item', { itemKind: 'account', itemID: cardID, action });
}

function linkedState() {
  const state = newCloudState('synthetic-owner');
  const ledger = structuredClone(fixture.ledger);
  const target = ledger.accounts[0];
  Object.assign(target, { bankDetails: { bankName: 'Synthetic Bank', currency: 'USD', institutionName: 'Synthetic Bank' }, source: 'Plaid', snapshotAt: target.updated, balanceRevision: cardID });
  const cash = { id: cashID, name: 'Wallet', available: 500, updated: target.updated, source: 'Manual', isCash: true };
  const sibling = { ...target, id: siblingID, name: 'Sibling', bankAccountKey: cardKey + '-sibling' };
  ledger.accounts.push(cash, sibling);
  ledger.primaryAccountID = cardID;
  const [targetTx] = ledger.bankActivity[0].transactions;
  ledger.bankActivity[0].transactions.push({ ...targetTx, id: siblingBankID, accountKey: sibling.bankAccountKey });
  ledger.bankActivity.push({ id: 'old', transactions: [{ ...targetTx, id: oldBankID }] });
  ledger.bankSync = { activityCheckedAt: fixture.now, balancesCheckedAt: target.updated, pendingImport: false };
  ledger.bankTransactionDetails = {
    [bankID]: { note: '', attachments: ['card-receipt.jpg'] },
    [missingBankID]: { note: 'Receipt from earlier activity', attachments: ['previous-receipt.jpg'] },
    [siblingBankID]: { note: 'Another card', attachments: [] },
  };
  const expense = { id: receiptID, accountID: cardID, categoryID, merchant: 'Synthetic receipt', amount: 1200, date: fixture.now, note: '', attachment: 'manual-receipt.jpg', bankTransactionID: missingBankID };
  ledger.expenses.push(expense, { ...expense, id: siblingReceiptID, accountID: siblingID, bankTransactionID: siblingBankID });
  const grocery = { id: manualGroceryID, name: 'Apples', quantity: 1, unit: 'each', checked: true, observations: [], purchasedAt: fixture.now };
  ledger.groceries.push({ ...grocery, expenseID: receiptID }, { ...grocery, id: bankGroceryID, bankPurchaseID: bankID }, { ...grocery, id: siblingGroceryID, bankPurchaseID: siblingBankID });
  const bill = { id: billID, name: 'Membership', amount: 900, categoryID, nextDue: '2026-12-01T19:00:00Z', cycle: 'Monthly', remind: true, bankSuggestionID: cardKey + ':membership' };
  ledger.recurring.push(bill, { ...bill, id: siblingBillID, bankSuggestionID: sibling.bankAccountKey + ':membership' });
  publish(state, ledger);
  change(state, 'transaction_note', { transactionID: bankID, note: 'Card transaction note' });
  return state;
}

test('linked-card archive moves only its saved history and reselects a primary card', () => {
  const state = linkedState();
  const original = structuredClone(state.ledger);
  const result = archive(state, 'archive');
  const ledger = state.ledger;
  const card = ledger.accounts.find(account => account.id === cardID);
  assert.equal(result.entityID, cardID);
  assert.deepEqual(card, { ...original.accounts[0], isArchived: true, assistantLastEdit: { provider: 'chatgpt', actionID: result.actionID, createdAt: fixture.now } });
  assert.deepEqual(ledger.bankSync, original.bankSync);
  assert.equal(ledger.primaryAccountID, siblingID);
  assert.deepEqual(ledger.expenses.map(expense => expense.id), [siblingReceiptID]);
  assert.deepEqual(ledger.groceries.map(grocery => grocery.id), [siblingGroceryID]);
  assert.deepEqual(ledger.recurring.map(bill => bill.id), [siblingBillID]);
  assert.deepEqual(ledger.bankActivity.map(batch => batch.transactions.map(transaction => transaction.id)), [[siblingBankID], []]);
  assert.deepEqual(ledger.bankTransactionDetails, { [siblingBankID]: original.bankTransactionDetails[siblingBankID] });
  assert.deepEqual(ledger.archivedCards, [{
    id: cardID,
    expenses: [original.expenses[0]],
    bankItems: [{ ...original.bankActivity[0], transactions: [original.bankActivity[0].transactions[0]] }, original.bankActivity[1]],
    details: { [bankID]: original.bankTransactionDetails[bankID], [missingBankID]: original.bankTransactionDetails[missingBankID] },
    groceries: original.groceries.slice(0, 2),
    recurring: [original.recurring[0]],
  }]);
  assert.deepEqual(findPurchases(state, { accountID: cardID }).purchases, []);
  const archived = readAppSection(state, { section: 'archive' }, now).items.find(item => item.id === cardID);
  assert.deepEqual(archived, { kind: 'account', id: cardID, name: 'Synthetic Bank', availableCents: 50000, bankLinked: true, isCash: false, updatedAt: original.accounts[0].updated });
});

test('linked-card restore joins refreshed batches and recovers saved history with a fallback envelope', () => {
  const state = linkedState();
  const original = structuredClone(state.ledger);
  archive(state, 'archive');
  const refreshed = structuredClone(state.ledger);
  const fallbackID = refreshed.categories[1].id;
  refreshed.categories = [{ ...refreshed.categories[1], name: 'uncategorized' }];
  refreshed.expenses[0].categoryID = fallbackID;
  refreshed.recurring[0].categoryID = fallbackID;
  refreshed.bankActivity = [{ id: 'bank', checkedAt: fixture.now, transactions: [{ ...original.bankActivity[0].transactions[1], id: newSiblingBankID }] }];
  publish(state, refreshed);

  const result = archive(state, 'restore');
  const ledger = state.ledger;
  assert.equal(result.entityID, cardID);
  assert.equal(ledger.accounts[0].isArchived, false);
  assert.equal(ledger.accounts[0].available, original.accounts[0].available);
  assert.equal(ledger.accounts[0].balanceRevision, original.accounts[0].balanceRevision);
  assert.equal(ledger.primaryAccountID, siblingID);
  assert.deepEqual(ledger.bankSync, original.bankSync);
  assert.deepEqual(ledger.archivedCards, []);
  assert.deepEqual(ledger.bankActivity, [
    { ...refreshed.bankActivity[0], transactions: [...refreshed.bankActivity[0].transactions, original.bankActivity[0].transactions[0]] },
    original.bankActivity[1],
  ]);
  assert.deepEqual(ledger.expenses.find(expense => expense.id === receiptID), { ...original.expenses[0], categoryID: fallbackID });
  assert.deepEqual(ledger.recurring.find(bill => bill.id === billID), { ...original.recurring[0], categoryID: fallbackID });
  assert.deepEqual(ledger.groceries.slice(1), original.groceries.slice(0, 2));
  assert.deepEqual(ledger.bankTransactionDetails, original.bankTransactionDetails);
});

test('linked-card restore rejects a transaction ID already belonging to another account atomically', () => {
  const state = linkedState();
  archive(state, 'archive');
  const changed = structuredClone(state.ledger);
  changed.bankActivity[0].transactions[0].id = bankID;
  publish(state, changed);
  const original = structuredClone(state);
  assert.throws(() => archive(state, 'restore'), error => error.status === 409);
  assert.deepEqual(state, original);
});

test('linked-card restore rejects a duplicate saved purchase atomically', () => {
  const state = linkedState();
  archive(state, 'archive');
  const changed = structuredClone(state.ledger);
  changed.expenses[0].bankTransactionID = missingBankID;
  publish(state, changed);
  const original = structuredClone(state);
  assert.throws(() => archive(state, 'restore'), error => error.status === 409);
  assert.deepEqual(state, original);
});

test('linked-card restore preserves a conflicting active note and the archived original', () => {
  const state = linkedState();
  archive(state, 'archive');
  const changed = structuredClone(state.ledger);
  changed.bankTransactionDetails[bankID] = { note: 'A different note', attachments: [] };
  publish(state, changed);
  const original = structuredClone(state);
  assert.throws(() => archive(state, 'restore'), error => error.status === 409);
  assert.deepEqual(state, original);
});

test('linked-card restore accepts a legacy archived account without a history snapshot', () => {
  const state = linkedState();
  const olderLedger = structuredClone(state.ledger);
  olderLedger.accounts[0].isArchived = true;
  publish(state, olderLedger);
  archive(state, 'restore');
  assert.equal(state.ledger.accounts[0].isArchived, false);
  assert.equal(state.ledger.archivedCards, undefined);
  assert.deepEqual(state.ledger.bankActivity, olderLedger.bankActivity);
  assert.deepEqual(state.ledger.expenses, olderLedger.expenses);
});

test('phone archive and restore retain verified assistant attribution on transaction notes', () => {
  const state = linkedState();
  const original = structuredClone(state.ledger);
  const phoneArchive = structuredClone(original);
  const [transaction] = phoneArchive.bankActivity[0].transactions.splice(0, 1);
  const details = phoneArchive.bankTransactionDetails[bankID];
  const unverified = { note: 'A second saved note', attachments: [], assistantLastEdit: details.assistantLastEdit };
  phoneArchive.archivedCards = [{ id: cardID, expenses: [], bankItems: [{ id: 'bank', transactions: [transaction] }], details: { [bankID]: details, [oldBankID]: unverified }, groceries: [], recurring: [] }];
  delete phoneArchive.bankTransactionDetails[bankID];
  phoneArchive.accounts[0].isArchived = true;
  publish(state, phoneArchive);
  assert.deepEqual(state.ledger.archivedCards[0].details[bankID], original.bankTransactionDetails[bankID]);
  assert.equal(state.ledger.archivedCards[0].details[oldBankID].assistantLastEdit, undefined);

  const phoneRestore = structuredClone(original);
  publish(state, phoneRestore);
  assert.deepEqual(state.ledger.bankTransactionDetails[bankID], original.bankTransactionDetails[bankID]);
});
