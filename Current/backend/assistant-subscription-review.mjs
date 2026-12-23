import { createHash, randomUUID } from 'node:crypto';
import { makeRedactor } from './assistant-privacy.mjs';
import { saveRecurring } from './assistant-recurring-edits.mjs';

const dayMs = 86_400_000;
const cycles = ['Weekly', 'Monthly', 'Yearly'];
const noticeKinds = ['trial', 'renewal', 'cancellation'];
const rows = value => Array.isArray(value) ? value : [];
const stamp = date => date.toISOString().replace(/\.\d{3}Z$/, 'Z');
const merchantKey = name => name.normalize('NFC').toLowerCase().match(/[\p{L}\p{M}\p{N}]+/gu)?.join(' ') ?? '';
const reference = (type, id) => type + '_' + createHash('sha256').update(type + '\0' + id).digest('hex').slice(0, 32);

function normalizedDate(value) {
  if (typeof value !== 'string') return null;
  const [day] = value.split('T');
  const parsed = new Date(value);
  if (!/^\d{4}-\d{2}-\d{2}T(?:[01]\d|2[0-3]):[0-5]\d(?::[0-5]\d(?:\.\d+)?)?(?:Z|[+-](?:[01]\d|2[0-3]):[0-5]\d)$/.test(value) || !Number.isFinite(+parsed)) return null;
  if (new Date(day).toISOString().slice(0, 10) !== day) return null;
  return stamp(parsed);
}

function subscriptionText(ledger) {
  const clean = makeRedactor(ledger);
  const messageIDs = new Set();
  for (const notice of rows(ledger.subscriptionEmails)) {
    const id = notice?.id;
    if (typeof id === 'string') messageIDs.add(id.split(':').at(-1).toLowerCase());
  }
  for (const bill of [...rows(ledger.recurring), ...rows(ledger.archivedItems?.recurring)]) {
    const id = bill?.sourceEvidenceID;
    if (typeof id === 'string') messageIDs.add(id.split(':').at(-1).toLowerCase());
  }
  return value => clean(String(value ?? '')
    .replace(/(?:https?:\/\/|www\.)[^\s<>]+/gi, '[private link]')
    .replace(/[^\s<>@]+@[^\s<>@]+/gu, '[private address]')
    .replace(/[A-Za-z0-9_-]+/g, token => messageIDs.has(token.toLowerCase()) ? '[private]' : token))
    .replace(/[\u0000-\u001f\u007f]/g, ' ').trim();
}

function lowerBound(sorted, target) {
  let low = 0, high = sorted.length;
  while (low < high) {
    const mid = Math.floor((low + high) / 2);
    if (sorted[mid] < target) low = mid + 1;
    else high = mid;
  }
  return low;
}

function nextEstimate(lastDate, cycle, today) {
  if (cycle === 'Weekly') {
    const last = Date.parse(lastDate);
    const weeks = Math.max(1, Math.ceil((Date.parse(today) - last) / (7 * dayMs)));
    return new Date(last + weeks * 7 * dayMs).toISOString().slice(0, 10);
  }
  const [year, month, day] = lastDate.split('-').map(Number);
  const [currentYear, currentMonth] = today.split('-').map(Number);
  const step = cycle === 'Yearly' ? 12 : 1;
  const difference = (currentYear - year) * 12 + currentMonth - month;
  const at = count => {
    const target = new Date(Date.UTC(year, month - 1 + step * count, 1));
    const days = new Date(Date.UTC(target.getUTCFullYear(), target.getUTCMonth() + 1, 0)).getUTCDate();
    target.setUTCDate(Math.min(day, days));
    return target.toISOString().slice(0, 10);
  };
  const count = Math.max(1, Math.floor(difference / step));
  const estimate = at(count);
  return estimate >= today ? estimate : at(count + 1);
}

function suggestions(ledger, { now, zone, bankDate }, accountID) {
  const accounts = ledger.accounts.filter(a => !a.isArchived && (accountID == null || a.id === accountID));
  const byAccount = new Map(accounts.map(a => [a.id, a]));
  const byBankKey = new Map(accounts.filter(a => a.bankAccountKey).map(a => [a.bankAccountKey, a]));
  const bankIDs = new Set(), bankCharges = new Map(), groups = new Map();
  const groupsFor = (account, merchant) => {
    const name = merchantKey(merchant);
    if (!name) return;
    const key = `${account.bankAccountKey ?? account.id.toUpperCase()}:${name}`;
    if (!groups.has(key)) groups.set(key, { key, accountID: account.id, name, charges: [] });
    return groups.get(key);
  };
  for (const item of ledger.bankActivity ?? []) for (const tx of item.transactions) {
    const account = byBankKey.get(tx.accountKey);
    if (!account || tx.pending || tx.isTransfer || tx.currency !== 'USD' || tx.amountCents <= 0 || tx.date < '1900-01-01') continue;
    bankIDs.add(tx.id);
    const group = groupsFor(account, tx.merchant);
    if (!group) continue;
    group.charges.push(tx);
    const chargeKey = `${group.key}:${tx.amountCents}`;
    if (!bankCharges.has(chargeKey)) bankCharges.set(chargeKey, []);
    bankCharges.get(chargeKey).push(tx.date);
  }
  for (const dates of bankCharges.values()) dates.sort();

  const formatter = new Intl.DateTimeFormat('en-CA', { timeZone: zone, year: 'numeric', month: '2-digit', day: '2-digit' });
  const localDay = value => formatter.format(new Date(value));
  const bankInstants = new Map();
  const nearbyCharge = (dates, day, expenseTime) => {
    if (!dates?.length) return false;
    const index = lowerBound(dates, day);
    return [dates[index - 1], dates[index]].some(candidate => {
      if (!candidate || Math.abs(Date.parse(candidate) - Date.parse(day)) > 4 * dayMs) return false;
      if (!bankInstants.has(candidate)) bankInstants.set(candidate, Date.parse(bankDate(candidate, zone)));
      return Math.abs(bankInstants.get(candidate) - expenseTime) < 4 * dayMs;
    });
  };
  for (const expense of ledger.expenses) {
    const account = byAccount.get(expense.accountID);
    if (!account || bankIDs.has(expense.bankTransactionID)) continue;
    const group = groupsFor(account, expense.merchant);
    if (!group) continue;
    const date = localDay(expense.date);
    if (date < '1900-01-01' || nearbyCharge(bankCharges.get(`${group.key}:${expense.amount}`), date, Date.parse(expense.date))) continue;
    group.charges.push({ merchant: expense.merchant, amountCents: expense.amount, date });
  }

  const trackedNames = new Set(ledger.recurring.map(bill => merchantKey(bill.name)));
  const normalizedKeys = values => new Set(values.filter(value => typeof value === 'string').map(value => value.normalize('NFC')));
  const trackedKeys = normalizedKeys(ledger.recurring.map(bill => bill.bankSuggestionID));
  const ignoredKeys = normalizedKeys(rows(ledger.ignoredSubscriptionIDs));
  const today = localDay(now);
  const candidates = [];
  for (const { key, accountID, name, charges } of groups.values()) {
    if (charges.length < 2 || trackedNames.has(name) || trackedKeys.has(key)) continue;
    const recent = charges.sort((a, b) => a.date.localeCompare(b.date)).slice(-4);
    const prices = recent.map(charge => charge.amountCents);
    const maxPrice = Math.max(...prices);
    if (maxPrice - Math.min(...prices) > Math.max(100, Math.floor(maxPrice / 10))) continue;
    const gaps = recent.slice(1).map((charge, i) => (Date.parse(charge.date) - Date.parse(recent[i].date)) / dayMs);
    let cycle;
    if (gaps.every(gap => gap >= 6 && gap <= 8)) cycle = 'Weekly';
    else if (gaps.every(gap => gap >= 26 && gap <= 35)) cycle = 'Monthly';
    else if (gaps.every(gap => gap >= 350 && gap <= 380)) cycle = 'Yearly';
    else continue;
    const last = recent.at(-1);
    const nextDate = nextEstimate(last.date, cycle, today);
    if (!/^\d{4}-\d{2}-\d{2}$/.test(nextDate)) continue;
    candidates.push({ key, accountID, merchant: last.merchant, estimatedAmountCents: last.amountCents, cycle, nextDate,
      occurrences: recent.length, earlyHint: recent.length === 2, ignored: ignoredKeys.has(key) });
  }
  return candidates.sort((a, b) => a.nextDate.localeCompare(b.nextDate) || a.key.localeCompare(b.key));
}

function savedNotices(ledger) {
  return rows(ledger.subscriptionEmails).filter(notice => notice && typeof notice.id === 'string' && notice.id.length &&
    typeof notice.mailbox === 'string' && typeof notice.merchant === 'string' && typeof notice.reviewed === 'boolean' &&
    noticeKinds.includes(notice.kind) && normalizedDate(notice.received));
}

export function subscriptionReviewData(ledger, query, context) {
  const { now, zone, bankDate, fail } = context;
  const { section, offset = 0, limit = 50, itemID } = query;
  if (!Number.isInteger(offset) || offset < 0 || !Number.isInteger(limit) || limit < 1 || limit > 100) fail('Use a nonnegative offset and a limit from 1–100.');
  const clean = subscriptionText(ledger);
  let items, total;
  if (section === 'subscription_suggestions') {
    const visible = suggestions(ledger, { now, zone, bankDate }, query.accountID).filter(candidate =>
      (query.includeIgnored || !candidate.ignored) && (itemID === undefined || reference('suggestion', candidate.key) === itemID));
    total = visible.length;
    items = visible.slice(offset, offset + limit).map(({ key, merchant, nextDate, ...item }) => ({
      id: reference('suggestion', key), merchant: clean(merchant), estimatedNextDue: bankDate(nextDate, zone), ...item,
    }));
  } else if (section === 'subscription_notices') {
    const visible = savedNotices(ledger).filter(notice => (query.includeReviewed || !notice.reviewed) &&
      (itemID === undefined || reference('notice', notice.id) === itemID));
    visible.sort((a, b) => Date.parse(b.received) - Date.parse(a.received) || a.id.localeCompare(b.id));
    total = visible.length;
    items = visible.slice(offset, offset + limit).map(notice => ({
      id: reference('notice', notice.id), merchant: clean(notice.merchant), kind: notice.kind,
      receivedAt: normalizedDate(notice.received), date: normalizedDate(notice.date),
      amountCents: Number.isSafeInteger(notice.amount) && notice.amount >= 0 && notice.amount <= 99_999_999_999 ? notice.amount : null,
      cycle: cycles.includes(notice.cycle) ? notice.cycle : null, reviewed: notice.reviewed,
    }));
  } else fail('Choose a subscription review section.');
  return { section, total, offset, items, nextOffset: offset + limit < total ? offset + limit : null };
}

function availableSuggestion(ledger, suggestionID, context) {
  const found = suggestions(ledger, context).find(candidate => !candidate.ignored && reference('suggestion', candidate.key) === suggestionID);
  return found ?? context.fail('Choose an available suggestion from Groo Money.', 409);
}

function availableNotice(ledger, noticeID, fail) {
  const found = savedNotices(ledger).filter(notice => reference('notice', notice.id) === noticeID);
  if (found.length !== 1 || found[0].reviewed) fail('Choose an available notice from Groo Money.', 409);
  return found[0];
}

function uncategorized(ledger, fail) {
  const existing = ledger.categories.find(category => category.name.toLowerCase() === 'uncategorized');
  if (existing) return existing.id;
  if (ledger.categories.length >= 100) fail('Choose an existing envelope. Groo Money has reached its envelope limit.', 409);
  const id = randomUUID().toUpperCase();
  ledger.categories.push({ id, name: 'Uncategorized', limit: 0, symbol: 'tag' });
  return id;
}

function reviewSuggestion(ledger, args, context) {
  const { action, suggestionID } = args;
  const { fail } = context;
  const ignored = rows(ledger.ignoredSubscriptionIDs);
  if (action === 'ignore') {
    const found = availableSuggestion(ledger, suggestionID, context);
    if (ignored.length >= 1000) fail('Groo Money has reached its ignored suggestion limit.', 409);
    ledger.ignoredSubscriptionIDs = [...ignored, found.key];
    return { entity: { id: suggestionID }, label: 'Subscription suggestion ignored' };
  }
  if (action !== 'revisit') fail('Choose whether to ignore or revisit a suggestion.');
  const key = typeof suggestionID === 'string' && ignored.find(id => typeof id === 'string' && reference('suggestion', id.normalize('NFC')) === suggestionID);
  if (suggestionID !== undefined && !key) fail('Choose an ignored suggestion from Groo Money.', 409);
  ledger.ignoredSubscriptionIDs = key ? ignored.filter(id => id !== key) : [];
  return { entity: key ? { id: suggestionID } : undefined, label: 'Ignored subscription suggestions reopened' };
}

export function applySubscriptionReview(ledger, kind, args, context) {
  const { fail, origin, now, cents } = context;
  if (kind === 'review_subscription_suggestion') return reviewSuggestion(ledger, args, context);
  if (kind === 'confirm_subscription_suggestion') {
    const found = availableSuggestion(ledger, args.suggestionID, context);
    const { name, amountCents, categoryID, nextDue, cycle, remind } = args;
    if (!cents(amountCents, true)) fail('Provide the reviewed positive subscription amount.');
    if (!normalizedDate(nextDue)) fail('Provide the reviewed due date.');
    const { entity } = saveRecurring(ledger, { name, amountCents, categoryID, nextDue, cycle, remind }, context);
    entity.source = 'Estimated from purchase history';
    entity.bankSuggestionID = found.key;
    return { entity, label: 'Subscription suggestion confirmed' };
  }

  const notice = availableNotice(ledger, args.noticeID, fail);
  if (kind === 'ignore_subscription_notice') {
    notice.reviewed = true;
    return { entity: { id: args.noticeID }, label: 'Subscription notice ignored' };
  }
  const existing = ledger.recurring.find(bill => bill.id === args.recurringID);
  if (args.recurringID !== null && !existing) fail('Choose an existing subscription, or explicitly create a separate subscription.');

  let entity, label;
  if (kind === 'confirm_subscription_cancellation') {
    if (notice.kind !== 'cancellation') fail('Choose a cancellation notice.');
    if (!existing) fail('Choose which existing subscription was cancelled.');
    entity = existing;
    entity.cancelledAt = stamp(new Date(Math.min(Date.parse(notice.received), +now)));
    entity.remind = false;
    entity.source = 'Cancellation confirmed from email';
    entity.assistantLastEdit = origin;
    label = 'Subscription cancellation recorded in Groo Money';
  } else if (kind === 'confirm_subscription_notice') {
    if (notice.kind === 'cancellation') fail('Use cancellation confirmation for this notice.');
    if (args.dateConfirmed !== true || !normalizedDate(args.nextDue)) fail('Explicitly confirm the reviewed trial end or renewal date.');
    const isTrial = notice.kind === 'trial';
    if (!(isTrial && args.amountCents === null) && !cents(args.amountCents, true)) fail('Provide a positive reviewed renewal price, or explicitly leave a trial price unknown.');
    const { name, amountCents, nextDue, cycle, remind } = args;
    const categoryID = args.categoryID ?? existing?.categoryID ?? uncategorized(ledger, fail);
    ({ entity } = saveRecurring(ledger, {
      recurringID: existing?.id, name, amountCents: amountCents ?? 0, categoryID, nextDue, cycle, remind, isTrial,
    }, context));
    entity.recurrenceAnchor = entity.nextDue;
    delete entity.cancelledAt;
    entity.remind = remind;
    entity.source = 'Email detected · user confirmed';
    label = isTrial ? 'Trial notice confirmed' : 'Renewal notice confirmed';
  } else fail('Choose a supported subscription review change.');

  entity.sourceMailbox = notice.mailbox;
  entity.sourceEvidenceID = notice.id;
  notice.reviewed = true;
  return { entity, label };
}
