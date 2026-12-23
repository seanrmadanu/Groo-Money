import { createHash } from 'node:crypto';
import { appData, applyAppChange, fixedExpensesForMonth, saveMonthlyFixedExpense, spendingEntries } from './assistant-app.mjs';
import { applyGroceryPurchaseChange, linkGroceryToManualExpense } from './assistant-grocery-edits.mjs';
import { markRecurringPaid, saveRecurring, setRecurringTracking } from './assistant-recurring-edits.mjs';
import { applySubscriptionReview, subscriptionReviewData } from './assistant-subscription-review.mjs';
import { safeText, makeRedactor, safeAccount, transactionReference, resolveTransaction } from './assistant-privacy.mjs';

export class LedgerFault extends Error {
  constructor(message, status = 400) { super(message); this.status = status; }
}
const fail = (message, status) => { throw new LedgerFault(message, status); };
const uuid = v => typeof v === 'string' && /^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/i.test(v);
const cents = (v, positive = false) => Number.isSafeInteger(v) && v >= (positive ? 1 : 0) && v <= 99_999_999_999;
const text = (v, max = 80) => typeof v === 'string' && v.trim().length > 0 && v.length <= max && !/[\u0000-\u001f\u007f]/.test(v);
const optionalBooleans = (record, fields) => fields.every(field => record[field] == null || typeof record[field] === 'boolean');
const canonical = v => JSON.stringify(v, (_, x) => x && typeof x === 'object' && !Array.isArray(x) ? Object.fromEntries(Object.keys(x).sort().map(k => [k, x[k]])) : x);
const hash = v => createHash('sha256').update(canonical(v)).digest('hex');
const stamp = date => date.toISOString().replace(/\.\d{3}Z$/, 'Z');
const active = a => a.isArchived !== true;
function bankDate(date, zone) {
  const target = Date.parse(date + 'T00:00:00Z'); let candidate = target;
  const formatter = new Intl.DateTimeFormat('en-US', { timeZone: zone, year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', second: '2-digit', hourCycle: 'h23' });
  for (let i = 0; i < 3; i++) {
    const p = Object.fromEntries(formatter.formatToParts(candidate).map(p => [p.type, p.value]));
    const offset = Date.UTC(+p.year, +p.month - 1, +p.day, +p.hour, +p.minute, +p.second) - candidate;
    candidate = target - offset;
  }
  return stamp(new Date(candidate));
}
const monthKey = (date, zone) => new Intl.DateTimeFormat('en-CA', { timeZone: zone, year: 'numeric', month: '2-digit' }).format(new Date(date));
export const budgetMonthPattern = /^(?!0000)\d{4}-(0[1-9]|1[0-2])$/;
const validBudgetMonth = month => typeof month === 'string' && month.length === 7 && budgetMonthPattern.test(month);
function selectBudgetMonth(month, currentMonth) {
  if (month === undefined) return currentMonth;
  if (!validBudgetMonth(month)) fail('Provide a budget month in YYYY-MM format.');
  return month;
}
const budgetPlan = (ledger, month, currentMonth) => ledger.monthlyBudgetPlans?.[month] ??
  (month > currentMonth ? { total: 0, envelopeAllocations: {} } : undefined);
const allocation = (category, plan) => plan ? (plan.envelopeAllocations[category.id.toUpperCase()] ?? 0) : category.limit;
const budgetTotal = (ledger, plan) => plan?.total ?? ledger.monthlyAllocation ?? ledger.categories.reduce((sum, category) => sum + category.limit, 0);
const validBudgetTotal = total => Number.isSafeInteger(total) && total >= 0 && total <= 9_999_999_999_900;
const record = value => value != null && typeof value === 'object' && !Array.isArray(value);
function groceryRecords(ledger) {
  const array = value => Array.isArray(value) ? value : [];
  return [...array(ledger?.groceries), ...array(ledger?.archivedItems?.groceries),
    ...array(ledger?.archivedItems?.expenses).flatMap(entry => array(entry?.groceryLinks)),
    ...array(ledger?.archivedCards).flatMap(card => array(card?.groceries))].filter(record);
}
export function funding(ledger, now = new Date(), zone = 'UTC') {
  const paid = new Map(), month = monthKey(now, zone);
  for (const e of ledger.expenses) if (e.bankPaymentPending !== true && e.fixedExpenseID && monthKey(e.date, zone) === month) paid.set(e.fixedExpenseID, (paid.get(e.fixedExpenseID) ?? 0) + e.amount);
  const reserve = fixedExpensesForMonth(ledger, month).filter(f => !f.archivedAt && f.paidExternally !== true).reduce((s, f) => s + Math.max(0, f.amount - (paid.get(f.id) ?? 0)), 0);
  const balance = ledger.accounts.filter(active).reduce((s, a) => s + a.available, 0);
  return { balance, reserve, available: Math.max(0, balance - reserve) };
}
export function validateLedger(l, previous, now = new Date(), zone = 'UTC') {
  function safe(value, depth = 0) {
    if (depth > 40) fail('Ledger nesting is too deep.');
    if (value && typeof value === 'object') for (const key of Object.keys(value)) {
      if (['__proto__', 'prototype', 'constructor'].includes(key)) fail('Invalid ledger key.');
      safe(value[key], depth + 1);
    }
  }
  safe(l);
  if (!l || l.schemaVersion !== 1 || l.isDemo === true || !Array.isArray(l.accounts) || !Array.isArray(l.categories) || !Array.isArray(l.expenses)) fail('Use a personal Groo Money ledger.');
  if (Buffer.byteLength(JSON.stringify(l)) > 8_000_000) fail('This ledger exceeds the current 8 MB cloud limit.', 413);
  for (const [key, limit] of [['accounts', 1000], ['categories', 1000], ['expenses', 100000], ['fixedExpenses', 1000]]) {
    const list = l[key] ?? [];
    if (!Array.isArray(list) || list.length > limit || list.some(x => !x || !uuid(x.id)) || new Set(list.map(x => x.id.toLowerCase())).size !== list.length) fail('Invalid ledger records.');
  }
  if (l.accounts.some(a => !text(a.name) || !Number.isSafeInteger(a.available) || Math.abs(a.available) > 99_999_999_999 || !optionalBooleans(a, ['isCash', 'needsReconnection', 'isArchived', 'usesStandardCardDisplay']))) fail('Invalid account balance.');
  if (l.categories.some(c => !text(c.name) || !cents(c.limit))) fail('Invalid envelope.');
  if ((l.fixedExpenses ?? []).some(f => !text(f.name) || !cents(f.amount, true))) fail('Invalid fixed expense.');
  if (l.monthlyFixedExpenses != null && (!record(l.monthlyFixedExpenses) || Object.entries(l.monthlyFixedExpenses).some(([month, entries]) =>
    !validBudgetMonth(month) || !Array.isArray(entries) || entries.length > 1000 ||
    entries.some(f => !record(f) || !uuid(f.id) || !text(f.name) || !cents(f.amount, true) || !optionalBooleans(f, ['paidExternally']) || (f.paymentAccountID != null && !uuid(f.paymentAccountID))) ||
    new Set(entries.map(f => f.id.toUpperCase())).size !== entries.length))) fail('Invalid monthly fixed expenses.');
  if (l.profileName != null && !text(l.profileName)) fail('Invalid profile name.');
  if (l.appPreferences != null && typeof l.appPreferences.remindersEnabled !== 'boolean') fail('Invalid reminder preference.');
  if (l.assistantScreenRequest != null && (!uuid(l.assistantScreenRequest.id) || !['home', 'budgets', 'groceries', 'activity', 'profile', 'accounts', 'updates', 'archive', 'backup', 'privacy', 'ai_connections', 'shopping', 'add_purchase'].includes(l.assistantScreenRequest.screen) || (l.assistantScreenRequest.createdAt != null && !Number.isFinite(Date.parse(l.assistantScreenRequest.createdAt))))) fail('Invalid screen request.');
  for (const [key, limit] of [['recurring', 1000], ['groceries', 10000]]) {
    if (!Array.isArray(l[key]) || l[key].length > limit || l[key].some(x => !x || !uuid(x.id)) || new Set(l[key].map(x => x.id)).size !== l[key].length) fail('Invalid app items.');
  }
  if (l.recurring.some(b => !text(b.name) || !Number.isSafeInteger(b.amount) || b.amount < 0 || b.amount > 99_999_999_999 || !optionalBooleans(b, ['renewalAmountUnknown']) || (b.amount === 0 && !(b.renewalAmountUnknown && b.trialEndsAt)) || !l.categories.some(c => c.id === b.categoryID) || !Number.isFinite(Date.parse(b.nextDue)) || !['Weekly', 'Monthly', 'Yearly'].includes(b.cycle) || typeof b.remind !== 'boolean')) fail('Invalid recurring payment.');
  if (l.groceries.some(g => !text(g.name) || !Number.isInteger(g.quantity) || g.quantity < 1 || g.quantity > 999 || typeof g.checked !== 'boolean' || !optionalBooleans(g, ['remind']) || !Array.isArray(g.observations) || g.observations.length > 10000 || g.observations.some(p => !uuid(p.id) || !cents(p.price, true) || !Number.isFinite(Date.parse(p.date))))) fail('Invalid grocery item.');
  if (groceryRecords(l).some(g => g.bankPurchaseID != null && (!text(g.bankPurchaseID, 500) || !g.checked || !Number.isFinite(Date.parse(g.purchasedAt))))) fail('Invalid grocery purchase link.');
  const accounts = new Set(l.accounts.map(a => a.id)), categories = new Set(l.categories.map(c => c.id));
  if (l.expenses.some(e => !text(e.merchant, 200) || !cents(e.amount, true) || !accounts.has(e.accountID) || !categories.has(e.categoryID) || !Number.isFinite(Date.parse(e.date)) || Date.parse(e.date) > +now || typeof e.note !== 'string' || e.note.length > 10000 || !optionalBooleans(e, ['importedFromBank', 'bankPaymentPending']))) fail('Invalid purchase.');
  const imported = l.expenses.map(e => e.bankTransactionID).filter(Boolean);
  if (new Set(imported).size !== imported.length) fail('An imported purchase is duplicated.');
  if (!Array.isArray(l.bankActivity ?? []) || (l.bankActivity ?? []).some(i => !Array.isArray(i.transactions))) fail('Invalid bank activity.');
  const transactions = (l.bankActivity ?? []).flatMap(i => i.transactions);
  if (transactions.length > 100000 || new Set(transactions.map(t => t.id)).size !== transactions.length || transactions.some(t => typeof t.id !== 'string' || !t.id.length || t.id.length > 500 || typeof t.accountKey !== 'string' || typeof t.merchant !== 'string' || t.merchant.length > 500 || !Number.isSafeInteger(t.amountCents) || Math.abs(t.amountCents) > 99_999_999_999 || !/^\d{4}-\d{2}-\d{2}$/.test(t.date) || !Number.isFinite(Date.parse(t.date)) || new Date(t.date).toISOString().slice(0, 10) !== t.date || typeof t.pending !== 'boolean' || typeof t.isTransfer !== 'boolean')) fail('Invalid bank activity.');
  const allocated = l.categories.reduce((s, c) => s + c.limit, 0), budget = l.monthlyAllocation ?? allocated;
  if (!validBudgetTotal(budget)) fail('Invalid monthly allocation.');
  if (l.monthlyBudgetPlans != null && (!record(l.monthlyBudgetPlans) || Object.entries(l.monthlyBudgetPlans).some(([month, plan]) =>
    !validBudgetMonth(month) || !record(plan) || !validBudgetTotal(plan.total) ||
    !record(plan.envelopeAllocations) || Object.entries(plan.envelopeAllocations).some(([id, amount]) => !uuid(id) || id !== id.toUpperCase() || !cents(amount))))) fail('Invalid monthly budget plan.');
  // Old plans may become overfunded after spending; only allocation edits must
  // meet today's cap. Never reject the whole saved ledger for an old plan.
  const oldAmounts = previous?.categories.map(c => [c.id, c.limit]) ?? [];
  const oldLimits = new Map(oldAmounts);
  const changed = previous && (budget !== (previous.monthlyAllocation ?? previous.categories.reduce((s, c) => s + c.limit, 0)) || l.categories.some(c => oldLimits.has(c.id) ? c.limit !== oldLimits.get(c.id) : c.limit > 0));
  if (changed && (budget > funding(l, now, zone).available || allocated > budget)) fail('Allocation exceeds the balance after fixed expenses.', 422);
  return l;
}
export function stripUnverifiedOrigins(ledger, previous) {
  const next = structuredClone(ledger);
  const archivedDetailMaps = value => (Array.isArray(value?.archivedCards) ? value.archivedCards : [])
    .map(card => card?.details).filter(record);
  // Plaid replaces a pending transaction ID with a posted ID. Carry only the
  // server's existing attribution across that bank-supplied relationship.
  const previousDetails = new Map([
    ...archivedDetailMaps(previous).flatMap(details => Object.entries(details)),
    ...Object.entries(previous?.bankTransactionDetails ?? {}),
  ]);
  const detailMaps = new WeakSet([
    next.bankTransactionDetails, ...archivedDetailMaps(next),
  ].filter(record));
  for (const tx of (next.bankActivity ?? []).flatMap(item => item.transactions)) {
    if (tx.pendingID && !previousDetails.has(tx.id) && previousDetails.has(tx.pendingID)) {
      previousDetails.set(tx.id, previousDetails.get(tx.pendingID));
    }
  }
  const known = new Map();
  function collect(value) {
    if (!value || typeof value !== 'object') return;
    if (uuid(value.id) && (value.assistantOrigin || value.assistantLastEdit)) known.set(value.id.toUpperCase(), value);
    for (const item of Object.values(value)) collect(item);
  }
  collect(previous);
  const legacyFixed = new Map((previous?.fixedExpenses ?? []).map(f => [f.id.toUpperCase(), f]));
  function walk(value, old, fixedScope = false) {
    if (!value || typeof value !== 'object') return;
    if (Array.isArray(value)) {
      const byID = new Map((Array.isArray(old) ? old : []).filter(v => v?.id).map(v => [v.id, v]));
      value.forEach(v => walk(v, byID.get(v?.id), fixedScope)); return;
    }
    const id = uuid(value.id) ? value.id.toUpperCase() : undefined;
    const original = fixedScope ? old ?? legacyFixed.get(id) : known.get(id) ?? old;
    for (const field of ['assistantOrigin', 'assistantLastEdit']) {
      delete value[field]; if (original?.[field]) value[field] = structuredClone(original[field]);
    }
    for (const [key, item] of Object.entries(value)) if (!['assistantOrigin', 'assistantLastEdit'].includes(key)) {
      walk(item, detailMaps.has(value) ? previousDetails.get(key) : old?.[key], fixedScope || key === 'fixedExpenses' || key === 'monthlyFixedExpenses');
    }
  }
  walk(next, previous); return next;
}
export function newCloudState(owner) { return { owner, revision: 0, epoch: 0, connected: false, ledger: null, events: [], requests: {}, connections: {}, timeZone: 'UTC' }; }
export function publishLedger(state, input, now = new Date()) {
  if (input.expectedRevision !== state.revision) fail('Your phone and cloud changed at the same time. Sync and resolve the conflict.', 409);
  try { new Intl.DateTimeFormat('en-US', { timeZone: input.timeZone }).format(now); } catch { fail('Invalid time zone.'); }
  const uploaded = structuredClone(input.ledger);
  if (uploaded.monthlyBudgetPlans == null && state.ledger?.monthlyBudgetPlans != null) {
    uploaded.monthlyBudgetPlans = structuredClone(state.ledger.monthlyBudgetPlans);
  }
  if (input.monthlyFixedExpensesVersion !== 1 && uploaded.monthlyFixedExpenses == null && state.ledger?.monthlyFixedExpenses != null) {
    uploaded.monthlyFixedExpenses = structuredClone(state.ledger.monthlyFixedExpenses);
  }
  if (input.groceryBankLinksVersion !== 1) {
    const previous = new Map(groceryRecords(state.ledger).reverse().map(item => [item.id, item]));
    for (const item of groceryRecords(uploaded)) {
      const linked = previous.get(item.id);
      if (item.bankPurchaseID == null && linked?.bankPurchaseID) {
        item.bankPurchaseID = linked.bankPurchaseID;
        item.purchasedAt = linked.purchasedAt;
        item.checked = true;
      }
    }
  }
  // Build 9 cannot encode these fields. Preserve them across old-client
  // syncs; current clients declare support and may deliberately clear them.
  if (input.appAccessVersion !== 1) for (const key of ['appPreferences', 'assistantScreenRequest']) {
    if (!Object.hasOwn(uploaded, key) && state.ledger?.[key] !== undefined) uploaded[key] = structuredClone(state.ledger[key]);
  }
  validateLedger(uploaded, state.ledger, now, input.timeZone);
  const next = stripUnverifiedOrigins(uploaded, state.ledger);
  validateLedger(next, state.ledger, now, input.timeZone);
  state.ledger = next; state.timeZone = input.timeZone; state.connected = true; state.revision++;
  return state;
}
function account(ledger, id) { return ledger.accounts.find(a => a.id === id && active(a)) ?? fail('Choose an active account.'); }
function category(ledger, id) { return ledger.categories.find(c => c.id === id) ?? fail('Choose an existing envelope.'); }
function fixed(ledger, id, month) {
  if (id == null) return;
  return fixedExpensesForMonth(ledger, month).find(f => f.id === id && !f.archivedAt) ?? fail('Choose an active fixed expense for the purchase month.');
}
function bankPurchase(ledger, id) {
  const tx = resolveTransaction(ledger, id);
  if (!tx || tx.pending || tx.isTransfer || tx.currency !== 'USD' || !cents(tx.amountCents, true)) fail('Choose a posted USD bank purchase.');
  const a = ledger.accounts.find(a => a.bankAccountKey === tx.accountKey && active(a)) ?? fail('Bank account is unavailable.');
  return { tx, account: a };
}
function recordManualPurchase(ledger, args, entityID, origin, now, zone) {
  const a = account(ledger, args.accountID);
  category(ledger, args.categoryID);
  const date = Date.parse(args.date);
  if (!cents(args.amountCents, true) || !text(args.merchant, 200) || !Number.isFinite(date) || date > +now) {
    fail('Provide a positive USD amount, merchant and past purchase date.');
  }
  fixed(ledger, args.fixedExpenseID, monthKey(date, zone));
  // Resolve a possible duplicate before recording another purchase or applying a deduction.
  const similar = ledger.expenses.some(e => e.accountID === a.id && e.amount === args.amountCents && Math.abs(Date.parse(e.date) - date) < 4 * 86400000)
    || (ledger.bankActivity ?? []).some(i => i.transactions.some(t => t.accountKey === a.bankAccountKey && t.amountCents === args.amountCents && Math.abs(Date.parse(t.date) - date) < 4 * 86400000));
  if (similar && args.confirmDistinct !== true) fail('A possible matching purchase exists. Find and categorize it, or ask the user whether this is a separate purchase.', 409);
  if (typeof args.deductFromBalance !== 'boolean') fail('Specify whether this purchase is already reflected in the account balance.');
  const expense = { id: entityID, merchant: args.merchant.trim(), amount: args.amountCents, categoryID: args.categoryID, accountID: a.id, date: stamp(new Date(date)), note: args.note ?? '', assistantOrigin: origin };
  if (args.fixedExpenseID) expense.fixedExpenseID = args.fixedExpenseID;
  if (args.deductFromBalance) {
    a.available -= args.amountCents;
    a.updated = stamp(now);
    expense.balanceAppliedAt = stamp(now);
    if (a.balanceRevision) expense.balanceRevision = a.balanceRevision;
  }
  ledger.expenses.push(expense);
  return expense;
}
export function applyAssistantChange(state, command, source, now = new Date()) {
  if (!state.connected || !state.ledger) fail('Open Groo Money and connect this assistant in AI Connections first.', 403);
  if (!['chatgpt', 'claude', 'assistant'].includes(source)) fail('Invalid connection source.', 403);
  if (!uuid(command.requestID) || !Number.isFinite(Date.parse(command.issuedAt)) || Math.abs(+now - Date.parse(command.issuedAt)) > 86400000) fail('This request expired. Create a new request.');
  const digest = hash(command), saved = state.requests[command.requestID];
  if (saved) { if (saved.hash !== digest || saved.source !== source) fail('Request ID was reused for a different change.', 409); return { ...saved.result, repeated: true }; }
  if (command.expectedRevision !== state.revision) fail('The ledger changed. Read the current context and try again.', 409);
  if (Object.values(state.requests).filter(r => +now - r.savedAt < 2 * 86400000).length >= 5000) fail('The connection has reached its change limit. Try later.', 429);
  const l = structuredClone(state.ledger), args = command.arguments ?? {}, entityID = command.requestID.toUpperCase();
  const currentMonth = monthKey(now, state.timeZone);
  const editsBudget = ['monthly_allocations', 'save_envelope'].includes(command.kind);
  const editsFixed = command.kind === 'fixed_expense' || (command.kind === 'archive_item' && args.itemKind === 'fixed_expense');
  const targetMonth = editsBudget || editsFixed ? selectBudgetMonth(args.month, currentMonth) : currentMonth;
  const purchaseMonth = date => monthKey(date, state.timeZone);
  let plan = l.monthlyBudgetPlans?.[targetMonth];
  if (editsBudget && args.month !== undefined && !plan) {
    // Match the phone's blank future plans and legacy defaults for unsaved past/current months.
    plan = budgetPlan(l, targetMonth, currentMonth) ?? {
      total: budgetTotal(l),
      envelopeAllocations: Object.fromEntries(l.categories.filter(c => c.limit > 0).map(c => [c.id.toUpperCase(), c.limit])),
    };
    (l.monthlyBudgetPlans ??= {})[targetMonth] = plan;
  }
  const origin = { provider: source, actionID: command.requestID, createdAt: stamp(now) };
  let entity, label;
  switch (command.kind) {
    case 'record_purchase': {
      entity = recordManualPurchase(l, args, entityID, origin, now, state.timeZone);
      if (args.groceryID !== undefined) linkGroceryToManualExpense(l, args.groceryID, entity, origin, now, fail);
      label = 'Purchase recorded'; break;
    }
    case 'grocery_purchase':
      ({ entity, label } = applyGroceryPurchaseChange(l, args, origin, now, { fail, bankDate: day => bankDate(day, state.timeZone) }));
      break;
    case 'save_recurring':
      ({ entity, label } = saveRecurring(l, args, { origin, entityID, zone: state.timeZone, fail, cents, text, category }));
      break;
    case 'mark_recurring_paid':
      ({ entity, label } = markRecurringPaid(l, args, { origin, now, zone: state.timeZone, fail, account,
        recordPurchase: values => recordManualPurchase(l, values, entityID, origin, now, state.timeZone) }));
      break;
    case 'set_recurring_tracking':
      ({ entity, label } = setRecurringTracking(l, args, { origin, now, fail }));
      break;
    case 'review_subscription_suggestion':
    case 'confirm_subscription_suggestion':
    case 'ignore_subscription_notice':
    case 'confirm_subscription_notice':
    case 'confirm_subscription_cancellation':
      ({ entity, label } = applySubscriptionReview(l, command.kind, args, {
        origin, now, entityID, zone: state.timeZone, bankDate, fail, cents, text, category,
      }));
      break;
    case 'categorize_transaction': {
      const { tx, account: a } = bankPurchase(l, args.transactionID); category(l, args.categoryID);
      entity = l.expenses.find(e => e.bankTransactionID === tx.id);
      if (!entity && args.matchExpenseID) {
        entity = l.expenses.find(e => e.id === args.matchExpenseID && !e.bankTransactionID && e.accountID === a.id && e.amount === tx.amountCents && Math.abs(Date.parse(e.date) - Date.parse(tx.date)) < 4 * 86400000);
        if (!entity) fail('That manual receipt cannot match this bank purchase.');
        entity.bankTransactionID = tx.id;
      }
      if (!entity) {
        const candidates = l.expenses.some(e => e.accountID === a.id && !e.bankTransactionID && e.amount === tx.amountCents && Math.abs(Date.parse(e.date) - Date.parse(tx.date)) < 4 * 86400000);
        if (candidates && args.confirmDistinct !== true) fail('Resolve the possible manual receipt match before categorizing.', 409);
        // Bank amounts already include the debit. Never deduct a second time.
        entity = { id: entityID, merchant: tx.merchant, amount: tx.amountCents, accountID: a.id, date: bankDate(tx.date, state.timeZone), note: '', bankTransactionID: tx.id, importedFromBank: true, assistantOrigin: origin };
        l.expenses.push(entity);
      }
      if (args.fixedExpenseID !== undefined) {
        entity.fixedExpenseID = fixed(l, args.fixedExpenseID, purchaseMonth(entity.date))?.id ?? null;
      }
      entity.categoryID = args.categoryID; entity.assistantLastEdit = origin; label = 'Transaction categorized'; break;
    }
    case 'transaction_note': {
      if (typeof args.note !== 'string' || args.note.length > 10000) fail('Keep notes under 10,000 characters.');
      const tx = resolveTransaction(l, args.transactionID);
      if (!tx || !l.accounts.some(a => active(a) && a.bankAccountKey === tx.accountKey)) fail('Transaction is unavailable.');
      l.bankTransactionDetails ??= {}; entity = l.bankTransactionDetails[tx.id] ??= { note: '', attachments: [] };
      entity.note = args.note; entity.assistantLastEdit = origin; label = 'Transaction note updated'; break;
    }
    case 'fixed_expense': {
      if (!text(args.name) || !cents(args.amountCents, true)) fail('Provide a name and a positive monthly amount.');
      const name = args.name.trim();
      entity = args.fixedExpenseID ? { ...fixed(l, args.fixedExpenseID, targetMonth) } : null;
      if (fixedExpensesForMonth(l, targetMonth).some(f => f.id !== entity?.id && !f.archivedAt && f.name.trim().toLowerCase() === name.toLowerCase())) {
        fail('A fixed expense with this name already exists. Update it instead.', 409);
      }
      if (!entity) {
        entity = { id: entityID, name, amount: args.amountCents, assistantOrigin: origin };
      } else { entity.name = name; entity.amount = args.amountCents; entity.assistantLastEdit = origin; }
      saveMonthlyFixedExpense(l, targetMonth, entity);
      label = 'Fixed expense saved'; break;
    }
    case 'monthly_allocations': {
      if (!validBudgetTotal(args.totalCents) || !record(args.allocations) || Object.keys(args.allocations).length !== l.categories.length) fail('Provide the monthly total and every envelope allocation.');
      for (const c of l.categories) {
        if (!Object.hasOwn(args.allocations, c.id) || !cents(args.allocations[c.id])) fail('Invalid envelope allocations.');
        if (args.month === undefined || allocation(c, plan) !== args.allocations[c.id]) c.assistantLastEdit = origin;
        if (plan) {
          const id = c.id.toUpperCase();
          if (args.allocations[c.id] === 0) delete plan.envelopeAllocations[id];
          else plan.envelopeAllocations[id] = args.allocations[c.id];
        } else c.limit = args.allocations[c.id];
      }
      if (plan) plan.total = args.totalCents;
      else l.monthlyAllocation = args.totalCents;
      label = args.month === undefined ? 'Monthly allocations saved' : `Monthly allocations saved for ${targetMonth}`; break;
    }
    default: ({ entity, label } = applyAppChange(l, command.kind, args, origin, now, entityID, { fail, cents, text, account, category, fixed, plan, targetMonth, purchaseMonth }));
  }
  const currentFunding = funding(l, now, state.timeZone);
  if (plan && editsBudget) {
    const assigned = l.categories.reduce((sum, c) => sum + allocation(c, plan), 0);
    const edited = command.kind === 'monthly_allocations' ? plan.total : assigned;
    if (targetMonth === currentMonth && edited > currentFunding.available) fail('Allocation exceeds the balance after fixed expenses.', 422);
    if (assigned > plan.total) fail('Envelope allocations exceed the monthly total.', 422);
  }
  validateLedger(l, state.ledger, now, state.timeZone);
  // Atomic staging: even requests with out-of-range resulting balances never
  // mutate the persisted ledger or consume an idempotency key on failure.
  const revision = state.revision + 1;
  const result = { status: 'saved', revision, actionID: command.requestID, entityID: entity?.id ?? null, message: label, source, funding: currentFunding,
    ...(editsBudget || editsFixed ? { budgetMonth: targetMonth } : {}) };
  state.ledger = l; state.revision = revision;
  state.events = [...state.events, { id: command.requestID, provider: source, createdAt: stamp(now), kind: command.kind, title: label, entityID: entity?.id ?? null }].slice(-500);
  state.requests = Object.fromEntries(Object.entries(state.requests).filter(([, r]) => +now - r.savedAt < 2 * 86400000));
  state.requests[command.requestID] = { hash: digest, source, savedAt: +now, result };
  return result;
}
export function assistantContext(state, now = new Date(), requestedMonth) {
  if (!state.connected || !state.ledger) fail('Open Groo Money and connect this assistant in AI Connections first.', 403);
  const l = state.ledger, clean = makeRedactor(state.ledger);
  const currentMonth = monthKey(now, state.timeZone);
  const month = selectBudgetMonth(requestedMonth, currentMonth);
  const plan = budgetPlan(l, month, currentMonth);
  const currentFunding = funding(l, now, state.timeZone);
  return { revision: state.revision, timeZone: state.timeZone, currency: 'USD', now: stamp(now), funding: currentFunding,
    currentMonth, budgetMonth: month, budgetFundingLimitCents: month === currentMonth ? currentFunding.available : null,
    balancesAreSavedSnapshots: true, accounts: l.accounts.filter(active).map(a => safeAccount(a, l, clean)),
    envelopes: l.categories.map(c => ({ id: c.id, name: clean(c.name), allocationCents: allocation(c, plan) })), monthlyAllocationCents: budgetTotal(l, plan),
    fixedExpenses: fixedExpensesForMonth(l, month).filter(f => !f.archivedAt).map(f => ({ id: f.id, name: clean(f.name), monthlyCents: f.amount })),
    settings: appData(l, { section: 'settings' }, fail), appSections: ['groceries', 'recurring', 'subscription_suggestions', 'subscription_notices', 'envelopes', 'fixed_expenses', 'accounts', 'archive', 'receipt', 'report', 'shopping', 'settings'] };
}
export function wipeCloudBankRecords(state) {
  if (state.ledger) {
    const l = structuredClone(state.ledger), ids = new Set(l.accounts.filter(a => a.bankAccountKey).map(a => a.id));
    const expenses = new Set(l.expenses.filter(e => ids.has(e.accountID)).map(e => e.id));
    l.accounts = l.accounts.filter(a => !ids.has(a.id)); l.expenses = l.expenses.filter(e => !ids.has(e.accountID));
    if (l.archivedItems?.expenses) l.archivedItems.expenses = l.archivedItems.expenses.filter(e => !ids.has(e.expense.accountID));
    if (l.archivedCards) l.archivedCards = l.archivedCards.filter(c => !ids.has(c.id));
    if (ids.has(l.primaryAccountID)) delete l.primaryAccountID;
    delete l.bankActivity; delete l.bankTransactionDetails; delete l.bankSync;
    for (const item of l.groceries ?? []) if (expenses.has(item.expenseID)) { delete item.expenseID; delete item.purchasedAt; item.checked = false; item.remind = false; }
    const manualDates = new Map(l.expenses.map(expense => [expense.id, expense.date]));
    for (const item of groceryRecords(l)) if (item.bankPurchaseID != null) {
      delete item.bankPurchaseID;
      const manualDate = manualDates.get(item.expenseID);
      if (manualDate) item.purchasedAt = manualDate;
      else delete item.purchasedAt;
      item.checked = Boolean(manualDate);
    }
    state.ledger = l;
  }
  state.connected = false; state.epoch++; state.revision++; state.connections = {}; state.requests = {}; state.events = [];
}
export function findPurchases(state, query = {}) {
  assistantContext(state);
  for (const day of [query.from, query.to].filter(v => v !== undefined)) if (!/^\d{4}-\d{2}-\d{2}$/.test(day) || !Number.isFinite(Date.parse(day)) || new Date(day).toISOString().slice(0, 10) !== day) fail('Invalid date range.');
  const l = state.ledger, lower = query.from ? Date.parse(bankDate(query.from, state.timeZone)) : -Infinity;
  // Advance the calendar date, then resolve local midnight. Adding 24 hours to
  // a local timestamp would be wrong across daylight-saving transitions.
  const upper = query.to ? Date.parse(bankDate(new Date(Date.parse(query.to) + 86400000).toISOString().slice(0, 10), state.timeZone)) : Infinity;
  if (Number.isNaN(lower) || Number.isNaN(upper) || lower > upper) fail('Invalid date range.');
  const accountIDs = new Set(l.accounts.filter(active).map(a => a.id));
  const accounts = new Map(l.accounts.filter(active).filter(a => a.bankAccountKey).map(a => [a.bankAccountKey, a.id]));
  const matches = (merchant, accountID, date) => accountIDs.has(accountID) && (!query.accountID || query.accountID === accountID) && (!query.merchant || merchant.toLowerCase().includes(query.merchant.toLowerCase())) && Date.parse(date) >= lower && Date.parse(date) < upper;
  const clean = makeRedactor(l);
  const manual = l.expenses.filter(e => matches(e.merchant, e.accountID, e.date)).map(e => ({ expenseID: e.id, bankTransactionID: e.bankTransactionID ? transactionReference(e.bankTransactionID) : null, accountID: e.accountID, merchant: clean(e.merchant), amountCents: e.amount, date: e.date, categoryID: e.categoryID, fixedExpenseID: e.fixedExpenseID ?? null, note: clean(e.note) }));
  const bank = (l.bankActivity ?? []).flatMap(i => i.transactions).filter(t => matches(t.merchant, accounts.get(t.accountKey), bankDate(t.date, state.timeZone))).map(t => ({ bankTransactionID: transactionReference(t.id), accountID: accounts.get(t.accountKey), merchant: clean(t.merchant), amountCents: t.amountCents, currency: t.currency, date: t.date, pending: t.pending, isTransfer: t.isTransfer, note: clean(l.bankTransactionDetails?.[t.id]?.note) }));
  return { revision: state.revision, purchases: [...bank, ...manual].sort((a, b) => Date.parse(b.date) - Date.parse(a.date)).slice(0, 100), limit: 100, manualAndBankMatchesMayBothAppear: true };
}

export function readAppSection(state, query = {}, now = new Date()) {
  assistantContext(state, now);
  const l = state.ledger;
  if (['subscription_suggestions', 'subscription_notices'].includes(query.section)) {
    return { revision: state.revision, ...subscriptionReviewData(l, query, { now, zone: state.timeZone, bankDate, fail }) };
  }
  const month = monthKey(now, state.timeZone);
  const plan = l.monthlyBudgetPlans?.[month];
  if (!['report', 'shopping'].includes(query.section)) {
    const data = query.section === 'envelopes' && plan ? { ...l, categories: l.categories.map(c => ({ ...c, limit: allocation(c, plan) })) } : l;
    return { revision: state.revision, ...appData(data, { ...query, month: selectBudgetMonth(query.month, month) }, fail) };
  }
  // Reuse date validation from the purchase read boundary without its 100-row
  // display limit. Report totals must include the entire requested period.
  findPurchases(state, { from: query.from, to: query.to });
  const start = Date.parse(bankDate(query.from ?? month + '-01', state.timeZone));
  const end = query.to ? Date.parse(bankDate(new Date(Date.parse(query.to) + 86400000).toISOString().slice(0, 10), state.timeZone)) : +now + 1;
  const entries = spendingEntries(l, state.timeZone, bankDate).filter(e => Date.parse(e.date) >= start && Date.parse(e.date) < end);
  if (query.section === 'shopping') {
    category(l, query.categoryID); if (!cents(query.amountCents, true)) fail('Provide a positive proposed cost.');
    const spent = entries.filter(e => e.categoryID === query.categoryID && !e.fixedExpenseID).reduce((s, e) => s + e.amount, 0);
    const envelopeAfterCents = allocation(category(l, query.categoryID), plan) - spent - query.amountCents;
    const cashAfterCents = funding(l, now, state.timeZone).available - query.amountCents;
    return { revision: state.revision, fits: l.accounts.some(active) && envelopeAfterCents >= 0 && cashAfterCents >= 0, envelopeAfterCents, cashAfterCents };
  }
  const clean = makeRedactor(l);
  const reportMonth = query.from?.slice(0, 7) ?? month;
  const reportPlan = budgetPlan(l, reportMonth, month);
  const days = new Map(), envelopeTotals = new Map();
  const dayFormatter = new Intl.DateTimeFormat('en-CA', { timeZone: state.timeZone, year: 'numeric', month: '2-digit', day: '2-digit' });
  let totalCents = 0, fixedExpenseCents = 0, unassignedCents = 0;
  for (const entry of entries) {
    const day = dayFormatter.format(new Date(entry.date));
    days.set(day, (days.get(day) ?? 0) + entry.amount);
    totalCents += entry.amount;
    if (entry.fixedExpenseID) fixedExpenseCents += entry.amount;
    else if (!entry.categoryID) unassignedCents += entry.amount;
    else envelopeTotals.set(entry.categoryID, (envelopeTotals.get(entry.categoryID) ?? 0) + entry.amount);
  }
  const categories = l.categories.map(c => ({ id: c.id, name: clean(c.name), spentCents: envelopeTotals.get(c.id) ?? 0, allocationCents: allocation(c, reportPlan) }));
  return { revision: state.revision, from: query.from ?? month + '-01', to: query.to ?? null, totalCents, purchaseCount: entries.length, fixedExpenseCents, unassignedCents, categories, days: [...days].sort().map(([date, spentCents]) => ({ date, spentCents })), funding: funding(l, now, state.timeZone) };
}
