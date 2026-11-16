import { isDeepStrictEqual } from 'node:util';

function archiveCard(ledger, account, fail) {
  const { id, bankAccountKey } = account;
  const archive = ledger.archivedCards ??= [];
  if (archive.length >= 100) fail('The card archive is full.', 409);

  const expenses = ledger.expenses.filter(expense => expense.accountID === id);
  const expenseIDs = new Set(expenses.map(expense => expense.id));
  const transactionIDs = new Set(expenses.map(expense => expense.bankTransactionID).filter(Boolean));
  const bankItems = [];
  for (const batch of ledger.bankActivity ?? []) {
    const transactions = batch.transactions.filter(transaction => transaction.accountKey === bankAccountKey);
    if (!transactions.length) continue;
    bankItems.push({ ...batch, transactions });
    for (const transaction of transactions) transactionIDs.add(transaction.id);
    batch.transactions = batch.transactions.filter(transaction => transaction.accountKey !== bankAccountKey);
  }
  if ((ledger.bankActivity ?? []).some(batch => batch.transactions.some(transaction => transactionIDs.has(transaction.id)))) fail('A saved purchase conflicts with another account’s bank activity.', 409);
  const relatedGrocery = grocery => expenseIDs.has(grocery.expenseID) || transactionIDs.has(grocery.bankPurchaseID);
  const relatedBill = bill => typeof bill.bankSuggestionID === 'string' && bill.bankSuggestionID.startsWith(bankAccountKey + ':');
  const details = Object.fromEntries(Object.entries(ledger.bankTransactionDetails ?? {}).filter(([transactionID]) => transactionIDs.has(transactionID)));
  archive.push({ id, expenses, bankItems, details, groceries: ledger.groceries.filter(relatedGrocery), recurring: ledger.recurring.filter(relatedBill) });
  ledger.expenses = ledger.expenses.filter(expense => !expenseIDs.has(expense.id));
  ledger.groceries = ledger.groceries.filter(grocery => !relatedGrocery(grocery));
  ledger.recurring = ledger.recurring.filter(bill => !relatedBill(bill));
  for (const transactionID of Object.keys(details)) delete ledger.bankTransactionDetails[transactionID];

  if (ledger.primaryAccountID === id) {
    const remaining = ledger.accounts.filter(candidate => candidate.id !== id && candidate.isArchived !== true);
    const next = remaining.find(candidate => candidate.isCash !== true) ?? remaining[0];
    if (next) ledger.primaryAccountID = next.id;
    else delete ledger.primaryAccountID;
  }
}

function restoreBankHistory(ledger, account, history, fail) {
  const bankActivity = ledger.bankActivity ??= [];
  const batches = new Map(bankActivity.map(batch => [batch.id, batch]));
  if (batches.size !== bankActivity.length) fail('Current bank activity has duplicate batches.', 409);
  const currentTransactions = new Map();
  for (const batch of bankActivity) {
    for (const transaction of batch.transactions) currentTransactions.set(transaction.id, { batchID: batch.id, accountKey: transaction.accountKey });
  }
  const savedTransactionIDs = new Set();
  const relatedIDs = new Set(history.expenses.map(expense => expense.bankTransactionID).filter(Boolean));
  for (const id of relatedIDs) {
    const current = currentTransactions.get(id);
    if (current && current.accountKey !== account.bankAccountKey) fail('A saved purchase conflicts with another account’s bank activity.', 409);
  }
  for (const saved of history.bankItems) {
    if (typeof saved?.id !== 'string' || !Array.isArray(saved.transactions)) fail('Archived bank activity is invalid.', 409);
    const additions = [];
    for (const transaction of saved.transactions) {
      if (transaction?.accountKey !== account.bankAccountKey || typeof transaction.id !== 'string' || savedTransactionIDs.has(transaction.id)) fail('Archived bank activity is invalid.', 409);
      savedTransactionIDs.add(transaction.id);
      relatedIDs.add(transaction.id);
      const current = currentTransactions.get(transaction.id);
      if (!current) additions.push(transaction);
      else if (current.batchID !== saved.id || current.accountKey !== account.bankAccountKey) fail('An archived transaction conflicts with current bank activity.', 409);
    }
    const batch = batches.get(saved.id);
    if (batch) batch.transactions = batch.transactions.concat(additions);
    else {
      const restored = { ...saved, transactions: additions };
      bankActivity.push(restored);
      batches.set(saved.id, restored);
    }
  }
  if (bankActivity.length > 100) fail('Restoring this account would exceed the bank activity limit.', 409);

  const details = ledger.bankTransactionDetails ??= {};
  for (const [id, saved] of Object.entries(history.details)) {
    if (!relatedIDs.has(id)) fail('An archived note is missing its purchase or transaction.', 409);
    if (Object.hasOwn(details, id) && !isDeepStrictEqual(details[id], saved)) fail('An archived note conflicts with current transaction details.', 409);
    details[id] = saved;
  }
  if (Object.keys(details).length > 100000) fail('Restoring this account would exceed the transaction details limit.', 409);
}

function restoreCard(ledger, account, history, { fail, fallback }) {
  if (!history) return;
  if (![history.expenses, history.groceries, history.recurring, history.bankItems].every(Array.isArray) || !history.details || typeof history.details !== 'object' || Array.isArray(history.details)) fail('Archived card history is invalid.', 409);

  const expenseIDs = new Set(ledger.expenses.map(expense => expense.id.toLowerCase()));
  const importedIDs = new Set(ledger.expenses.map(expense => expense.bankTransactionID).filter(Boolean));
  const groceryIDs = new Set(ledger.groceries.map(grocery => grocery.id.toLowerCase()));
  const billIDs = new Set(ledger.recurring.map(bill => bill.id.toLowerCase()));
  const categoryIDs = new Set(ledger.categories.map(category => category.id));
  const repairCategory = item => {
    if (!categoryIDs.has(item.categoryID)) {
      item.categoryID = fallback();
      categoryIDs.add(item.categoryID);
    }
  };
  for (const expense of history.expenses) {
    if (expense?.accountID !== account.id || typeof expense.id !== 'string') fail('An archived purchase does not belong to this account.', 409);
    const id = expense.id.toLowerCase();
    if (expenseIDs.has(id) || importedIDs.has(expense.bankTransactionID)) fail('A saved purchase already exists.', 409);
    expenseIDs.add(id);
    if (expense.bankTransactionID) importedIDs.add(expense.bankTransactionID);
    repairCategory(expense);
    ledger.expenses.push(expense);
  }
  for (const bill of history.recurring) {
    if (typeof bill?.id !== 'string') fail('An archived recurring payment is invalid.', 409);
    if (billIDs.has(bill.id.toLowerCase())) continue;
    billIDs.add(bill.id.toLowerCase());
    repairCategory(bill);
    ledger.recurring.push(bill);
  }
  for (const grocery of history.groceries) {
    if (typeof grocery?.id !== 'string') fail('An archived grocery is invalid.', 409);
    if (groceryIDs.has(grocery.id.toLowerCase())) continue;
    groceryIDs.add(grocery.id.toLowerCase());
    ledger.groceries.push(grocery);
  }
  if (ledger.categories.length > 100) fail('Restoring this account would exceed the envelope limit.', 409);
  restoreBankHistory(ledger, account, history, fail);
  ledger.archivedCards = ledger.archivedCards.filter(card => card.id !== account.id);
}

export function changeLinkedCardArchive(ledger, account, restore, { fail, fallback }) {
  if (restore !== (account.isArchived === true)) fail(restore ? 'Account is already active.' : 'Account is already archived.', 409);
  if (ledger.accounts.some(candidate => candidate.id !== account.id && candidate.bankAccountKey === account.bankAccountKey)) fail('This linked account has a duplicate ledger entry.', 409);
  const cards = ledger.archivedCards ?? [];
  if (!Array.isArray(cards)) fail('Archived card history is invalid.', 409);
  const histories = cards.filter(card => card?.id === account.id);
  if (histories.length > 1 || (!restore && histories.length)) fail('This account already has archived history.', 409);
  if (restore) restoreCard(ledger, account, histories[0], { fail, fallback });
  else archiveCard(ledger, account, fail);
}
