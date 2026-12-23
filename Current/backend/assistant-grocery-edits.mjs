import { transactionReference } from './assistant-privacy.mjs';

export const bankTransactionReferencePattern = /^txn_[a-f0-9]{32}$/;
const isReference = value => typeof value === 'string' && value.length === 36 && bankTransactionReferencePattern.test(value);
const activeAccount = account => account.isArchived !== true;

export function groceryBankPurchaseFields(item) {
  return {
    bankPurchaseLinked: Boolean(item.bankPurchaseID),
    bankTransactionID: item.bankPurchaseID ? transactionReference(item.bankPurchaseID) : null,
  };
}

function grocery(ledger, groceryID, fail) {
  return ledger.groceries.find(item => item.id === groceryID) ?? fail('This grocery is unavailable. Read the current grocery list.', 409);
}

export function linkGroceryToManualExpense(ledger, groceryID, expense, origin, now, fail) {
  const item = grocery(ledger, groceryID, fail);
  if (item.purchasedAt != null || item.expenseID != null || item.bankPurchaseID != null) {
    fail('Choose a planned grocery without a recorded purchase.', 409);
  }
  if (!expense || expense.importedFromBank || expense.bankTransactionID ||
      !ledger.accounts.some(account => account.id === expense.accountID && activeAccount(account)) ||
      !Number.isFinite(Date.parse(expense.date)) || Date.parse(expense.date) > +now) {
    fail('Choose an existing manual purchase on an active account.');
  }
  Object.assign(item, { expenseID: expense.id, purchasedAt: expense.date, checked: true, remind: false, assistantLastEdit: origin });
  return item;
}

function postedPurchase(ledger, reference, now, bankDate, fail) {
  const transaction = (ledger.bankActivity ?? []).flatMap(item => item.transactions).find(tx => transactionReference(tx.id) === reference);
  const day = transaction?.date;
  const utc = Date.parse(day);
  if (!transaction || transaction.pending || transaction.isTransfer || transaction.currency !== 'USD' ||
      !Number.isSafeInteger(transaction.amountCents) || transaction.amountCents <= 0 ||
      !ledger.accounts.some(account => account.bankAccountKey === transaction.accountKey && activeAccount(account)) ||
      !Number.isFinite(utc) || new Date(utc).toISOString().slice(0, 10) !== day || Number(day.slice(0, 4)) < 1900) {
    fail('Choose a posted USD bank purchase on an active account.');
  }
  const date = bankDate(day);
  if (Date.parse(date) > +now) fail('Choose a posted USD bank purchase dated today or earlier.');
  return { transaction, date };
}

export function applyGroceryPurchaseChange(ledger, args, origin, now, { fail, bankDate }) {
  const { action, groceryID, transactionID, replacingTransactionID, expenseID } = args;
  if (action === 'link_manual') {
    if (transactionID !== undefined || replacingTransactionID !== undefined) fail('Provide the manual expense ID for this action.');
    const expense = ledger.expenses.find(entry => entry.id === expenseID);
    const entity = linkGroceryToManualExpense(ledger, groceryID, expense, origin, now, fail);
    return { entity, label: 'Manual purchase linked to grocery' };
  }
  if (!['link_bank', 'unlink_bank'].includes(action) || expenseID !== undefined || (action === 'unlink_bank' && replacingTransactionID !== undefined)) {
    fail('Choose a grocery purchase link action and its matching fields.');
  }
  if (!isReference(transactionID) || (replacingTransactionID !== undefined && !isReference(replacingTransactionID))) {
    fail('Use an opaque bank transaction reference from Groo Money.');
  }
  const item = grocery(ledger, groceryID, fail);
  const current = groceryBankPurchaseFields(item).bankTransactionID;
  const stale = () => fail('The linked bank purchase changed. Read the grocery and try again.', 409);
  if (action === 'unlink_bank') {
    if (current !== transactionID) stale();
    const manual = ledger.expenses.find(entry => entry.id === item.expenseID);
    delete item.bankPurchaseID;
    if (manual) item.purchasedAt = manual.date;
    else delete item.purchasedAt;
    item.checked = Boolean(manual);
    item.assistantLastEdit = origin;
    return { entity: item, label: 'Bank purchase unlinked from grocery' };
  }
  if (current !== transactionID && current !== (replacingTransactionID ?? null)) stale();
  const { transaction, date } = postedPurchase(ledger, transactionID, now, bankDate, fail);
  Object.assign(item, { bankPurchaseID: transaction.id, purchasedAt: date, checked: true, assistantLastEdit: origin });
  const label = current && current !== transactionID ? 'Grocery bank purchase replaced' : 'Bank purchase linked to grocery';
  return { entity: item, label };
}
