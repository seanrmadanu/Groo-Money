import test from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { applyAssistantChange, newCloudState, publishLedger, readAppSection } from './assistant-ledger.mjs';
import { subscriptionReviewData } from './assistant-subscription-review.mjs';

const now = new Date('2026-03-08T18:00:00Z');
const zone = 'America/Los_Angeles';
const accountID = '10000000-0000-4000-8000-000000000001';
const secondAccountID = '10000000-0000-4000-8000-000000000002';
const categoryID = '20000000-0000-4000-8000-000000000001';
const privateBankKey = 'production:private-account-001';
const mailbox = 'owner@example.test';
const messageID = 'provider-private-id-001';
const trial = {
  id: `${mailbox}:${messageID}`, mailbox, merchant: `Studio ${mailbox} ${messageID}`,
  subject: 'PRIVATE SUBJECT CONTENT', received: '2026-03-01T00:00:00Z', kind: 'trial',
  date: '2026-04-01T07:00:00Z', cycle: 'Monthly', reviewed: false,
};
const cancellation = {
  id: `${mailbox}:provider-private-id-002`, mailbox, merchant: 'Studio', subject: 'PRIVATE CANCELLATION SUBJECT',
  received: '2026-03-02T00:00:00Z', kind: 'cancellation', reviewed: false,
};
const scheduled = { name: 'Studio', amountCents: 1200, categoryID, nextDue: '2026-04-01T07:00:00Z', cycle: 'Monthly', remind: false };

function charge(id, date, details = {}) {
  return {
    id: `production:private-bank-item:${id}`, accountKey: privateBankKey, merchant: 'Studio+', amountCents: 1200,
    currency: 'USD', date, pending: false, category: '', isTransfer: false, ...details,
  };
}

function state({ transactions = [], expenses = [], recurring = [], notices = [], ignored = [] } = {}) {
  const s = newCloudState('synthetic-owner');
  publishLedger(s, { expectedRevision: 0, timeZone: zone, ledger: {
    schemaVersion: 1,
    accounts: [{ id: accountID, name: 'Bank card', available: 50_000, bankAccountKey: privateBankKey },
      { id: secondAccountID, name: 'Offline card', available: 10_000 }],
    categories: [{ id: categoryID, name: 'Subscriptions', symbol: 'repeat', limit: 0 }],
    expenses, recurring, groceries: [],
    bankActivity: [{ id: 'production:private-bank-item', transactions }],
    subscriptionEmails: notices,
    subscriptionMailboxes: [{ id: mailbox }],
    ignoredSubscriptionIDs: ignored,
  } }, now);
  return s;
}

const read = (s, section, options = {}) => readAppSection(s, { section, ...options }, now);
const change = (s, kind, args) => applyAssistantChange(s, {
  requestID: randomUUID(), issuedAt: now.toISOString(), expectedRevision: s.revision, kind, arguments: args,
}, 'chatgpt', now);

test('subscription suggestions deduplicate manual receipts and estimate the next anchored date from eligible charges', () => {
  const s = state({
    transactions: [charge('first', '2025-12-31'), charge('second', '2026-01-31'),
      charge('pending', '2026-02-28', { pending: true }), charge('transfer', '2026-02-28', { isTransfer: true }),
      charge('foreign', '2026-02-28', { currency: 'CAD' }), charge('credit', '2026-02-28', { amountCents: -1200 })],
    expenses: [{ id: randomUUID(), accountID, categoryID, merchant: 'Studio', amount: 1200, date: '2026-01-31T18:00:00Z', note: '' }],
  });
  const result = read(s, 'subscription_suggestions', { accountID });
  assert.equal(result.total, 1);
  const [item] = result.items;
  assert.match(item.id, /^suggestion_[a-f0-9]{32}$/);
  assert.deepEqual(item, {
    id: item.id, accountID, merchant: 'Studio+', estimatedAmountCents: 1200,
    cycle: 'Monthly', estimatedNextDue: '2026-03-31T07:00:00Z', occurrences: 2, earlyHint: true, ignored: false,
  });
  assert.equal(read(s, 'subscription_suggestions', { accountID: secondAccountID }).total, 0);
  assert.doesNotMatch(JSON.stringify(result), /private-bank-item|private-account/);
});

test('suggestions keep offline receipts grouped by account and compare the latest four amounts', () => {
  const receipt = (date, amount, details = {}) => ({ id: randomUUID(), accountID: secondAccountID, categoryID,
    merchant: 'Weekly Studio', amount, date: `${date}T18:00:00Z`, note: '', ...details });
  const s = state({ expenses: [receipt('2026-02-01', 5000), receipt('2026-02-08', 1100), receipt('2026-02-15', 1250),
    receipt('2026-02-22', 1200), receipt('2026-03-01', 1200), receipt('2026-03-01', 1200, { accountID })] });
  assert.equal(read(s, 'subscription_suggestions').total, 0);
  s.ledger.expenses[1].amount = 1125;
  const [result] = read(s, 'subscription_suggestions', { accountID: secondAccountID }).items;
  assert.equal(result.cycle, 'Weekly');
  assert.equal(result.occurrences, 4);
  assert.equal(result.earlyHint, false);
  assert.equal(result.estimatedNextDue, '2026-03-08T08:00:00Z');
});

test('ignoring and revisiting a suggestion use its opaque ID and preserve unrelated ignored suggestions', () => {
  const s = state({ transactions: [charge('first', '2025-12-31'), charge('second', '2026-01-31')], ignored: ['other:merchant'] });
  const [{ id }] = read(s, 'subscription_suggestions').items;
  const ignored = change(s, 'review_subscription_suggestion', { action: 'ignore', suggestionID: id });
  assert.equal(ignored.entityID, id);
  assert.equal(read(s, 'subscription_suggestions').total, 0);
  assert.equal(read(s, 'subscription_suggestions', { includeIgnored: true, itemID: id }).items[0].ignored, true);
  assert.throws(() => change(s, 'confirm_subscription_suggestion', { ...scheduled, suggestionID: id }), /available suggestion/i);
  change(s, 'review_subscription_suggestion', { action: 'revisit', suggestionID: id });
  assert.deepEqual(s.ledger.ignoredSubscriptionIDs, ['other:merchant']);
  assert.equal(read(s, 'subscription_suggestions').items[0].id, id);
  change(s, 'review_subscription_suggestion', { action: 'revisit' });
  assert.deepEqual(s.ledger.ignoredSubscriptionIDs, []);
});

test('confirming a suggestion creates one tracked schedule with reviewed values and no payment', () => {
  const s = state({ transactions: [charge('first', '2025-12-31'), charge('second', '2026-01-31')] });
  const [{ id }] = read(s, 'subscription_suggestions').items;
  const rawID = `${privateBankKey}:studio`;
  assert.throws(() => change(s, 'confirm_subscription_suggestion', { ...scheduled, suggestionID: rawID }), /available suggestion/i);
  const { entityID } = change(s, 'confirm_subscription_suggestion', { ...scheduled, suggestionID: id, name: 'Studio reviewed', amountCents: 1500 });
  const [saved] = s.ledger.recurring;
  assert.equal(saved.id, entityID);
  assert.equal(saved.amount, 1500);
  assert.equal(saved.nextDue, scheduled.nextDue);
  assert.equal(saved.recurrenceAnchor, scheduled.nextDue);
  assert.equal(saved.bankSuggestionID, rawID);
  assert.equal(saved.assistantOrigin.provider, 'chatgpt');
  assert.equal(read(s, 'subscription_suggestions').total, 0);
  assert.throws(() => change(s, 'confirm_subscription_suggestion', { ...scheduled, suggestionID: id }), /available suggestion/i);
  assert.equal(s.ledger.expenses.length, 0);
  assert.equal(s.ledger.accounts[0].available, 50_000);
});

test('notice reads expose extracted details only and ignoring a notice leaves subscriptions alone', () => {
  const s = state({ notices: [trial, cancellation] });
  const result = read(s, 'subscription_notices', { limit: 1 });
  assert.equal(result.nextOffset, 1);
  assert.equal(result.items[0].kind, 'cancellation');
  const [item] = read(s, 'subscription_notices', { offset: result.nextOffset }).items;
  assert.match(item.id, /^notice_[a-f0-9]{32}$/);
  assert.equal(item.amountCents, null);
  assert.equal(item.date, trial.date);
  assert.equal(item.cycle, 'Monthly');
  assert.doesNotMatch(JSON.stringify([result, item]), /example\.test|provider-private|PRIVATE SUBJECT|PRIVATE CANCELLATION/);
  assert.throws(() => change(s, 'ignore_subscription_notice', { noticeID: trial.id }), /available notice/i);
  assert.equal(change(s, 'ignore_subscription_notice', { noticeID: item.id }).entityID, item.id);
  assert.equal(read(s, 'subscription_notices').total, 1);
  assert.equal(read(s, 'subscription_notices', { itemID: item.id, includeReviewed: true }).items[0].reviewed, true);
  assert.equal(s.ledger.recurring.length, 0);
});

test('notice reads discard invalid parsed dates instead of rolling them forward', () => {
  const s = state({ notices: [{ ...trial, date: '2026-02-31T07:00:00Z' }] });
  const [item] = subscriptionReviewData(s.ledger, { section: 'subscription_notices' }, { now, zone }).items;
  assert.equal(item.date, null);
});

test('a trial notice needs explicitly reviewed values and preserves an unknown renewal price', () => {
  const s = state({ notices: [trial] });
  const [{ id }] = read(s, 'subscription_notices').items;
  const args = { ...scheduled, noticeID: id, recurringID: null, amountCents: null, dateConfirmed: true };
  const before = structuredClone(s);
  for (const invalid of [{ dateConfirmed: false }, { amountCents: undefined }, { recurringID: undefined }, { remind: undefined }]) {
    assert.throws(() => change(s, 'confirm_subscription_notice', { ...args, ...invalid }));
    assert.deepEqual(s, before);
  }
  const { entityID } = change(s, 'confirm_subscription_notice', args);
  assert.deepEqual(s.ledger.recurring.map(({ id, amount, renewalAmountUnknown, trialEndsAt, sourceEvidenceID }) => (
    { id, amount, renewalAmountUnknown, trialEndsAt, sourceEvidenceID }
  )), [{ id: entityID, amount: 0, renewalAmountUnknown: true, trialEndsAt: scheduled.nextDue, sourceEvidenceID: trial.id }]);
  assert.equal(s.ledger.subscriptionEmails[0].reviewed, true);
  assert.throws(() => change(s, 'confirm_subscription_notice', args), /available notice/i);
  assert.equal(s.ledger.expenses.length, 0);
});

test('a reviewed renewal updates the explicitly matched item and requires a positive price', () => {
  const recurringID = randomUUID();
  const recurring = { id: recurringID, name: 'Studio', amount: 0, renewalAmountUnknown: true, trialEndsAt: trial.date,
    categoryID, nextDue: trial.date, cycle: 'Monthly', remind: false, cancelledAt: '2026-03-02T00:00:00Z' };
  const s = state({ notices: [{ ...trial, kind: 'renewal' }], recurring: [recurring] });
  const [{ id }] = read(s, 'subscription_notices').items;
  const args = { noticeID: id, recurringID, name: 'Studio', nextDue: '2026-05-01T07:00:00Z', cycle: 'Monthly', remind: true, dateConfirmed: true };
  assert.throws(() => change(s, 'confirm_subscription_notice', { ...args, amountCents: null }), /positive/i);
  assert.throws(() => change(s, 'confirm_subscription_notice', { ...args, amountCents: 1200, recurringID: randomUUID() }), /subscription/i);
  change(s, 'confirm_subscription_notice', { ...args, amountCents: 1200 });
  const [saved] = s.ledger.recurring;
  assert.equal(saved.id, recurringID);
  assert.equal(saved.amount, 1200);
  assert.equal(saved.renewalAmountUnknown, false);
  assert.equal(saved.trialEndsAt ?? null, null);
  assert.equal(saved.cancelledAt ?? null, null);
  assert.equal(saved.recurrenceAnchor, args.nextDue);
  assert.equal(saved.remind, true);
  assert.equal(s.ledger.subscriptionEmails[0].reviewed, true);
});

test('cancellation notice stops only the matched subscription reminders and retains tracking history', () => {
  const recurringID = randomUUID();
  const recurring = { id: recurringID, name: 'Studio', amount: 1200, categoryID, nextDue: scheduled.nextDue, cycle: 'Monthly', remind: true };
  const s = state({ notices: [trial, cancellation], recurring: [recurring] });
  const items = read(s, 'subscription_notices').items;
  const id = items.find(item => item.kind === 'cancellation').id;
  assert.throws(() => change(s, 'confirm_subscription_cancellation', { noticeID: items[1].id, recurringID }), /cancellation notice/i);
  assert.throws(() => change(s, 'confirm_subscription_cancellation', { noticeID: id, recurringID: randomUUID() }), /subscription/i);
  const result = change(s, 'confirm_subscription_cancellation', { noticeID: id, recurringID });
  assert.equal(result.entityID, recurringID);
  assert.doesNotMatch(JSON.stringify(result), /example\.test|provider-private/);
  assert.equal(s.ledger.recurring[0].cancelledAt, cancellation.received);
  assert.equal(s.ledger.recurring[0].remind, false);
  assert.equal(s.ledger.recurring[0].nextDue, scheduled.nextDue);
  assert.equal(s.ledger.recurring[0].sourceEvidenceID, cancellation.id);
  assert.equal(s.ledger.subscriptionEmails.find(email => email.id === cancellation.id).reviewed, true);
  assert.equal(s.ledger.expenses.length, 0);
  assert.equal(s.ledger.accounts[0].available, 50_000);
});
