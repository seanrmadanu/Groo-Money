import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import test from 'node:test';
import { applyAssistantChange, newCloudState, publishLedger } from './assistant-ledger.mjs';

const accountID = '00000000-0000-0000-0000-000000000001';
const categoryID = '00000000-0000-0000-0000-000000000002';
const recurringID = '00000000-0000-0000-0000-000000000003';
const balanceRevision = '00000000-0000-0000-0000-000000000004';
const now = new Date('2026-11-05T19:20:00Z');
const bankAccountKey = 'example:checking';

function state({ bill = {}, linked = false, bankActivity = [] } = {}) {
  const state = newCloudState('test');
  publishLedger(state, { expectedRevision: 0, timeZone: 'America/New_York', ledger: {
    schemaVersion: 1,
    accounts: [{ id: accountID, name: 'Checking', available: 9000, updated: '2026-01-01T00:00:00Z', balanceRevision,
      ...(linked ? { bankAccountKey } : {}) }],
    categories: [{ id: categoryID, name: 'Services', limit: 0, symbol: 'tag' }],
    recurring: [{ id: recurringID, name: 'Example membership', categoryID, amount: 1300,
      nextDue: '2026-02-01T04:30:00Z', cycle: 'Monthly', remind: true, ...bill }],
    groceries: [], expenses: [], bankActivity,
  } }, now);
  return state;
}

function command(state, kind, args) {
  return { requestID: randomUUID(), issuedAt: now.toISOString(), expectedRevision: state.revision, kind, arguments: args };
}

const change = (state, kind, args) => applyAssistantChange(state, command(state, kind, args), 'chatgpt', now);
const markPaid = (state, args = {}) => change(state, 'mark_recurring_paid', { recurringID, accountID, ...args });

test('a paid recurring bill records the real purchase and preserves the original month-end anchor', () => {
  const s = state({ bill: { trialEndsAt: '2026-02-01T04:30:00Z' } });
  const paymentDate = '2026-01-31T13:00:00Z';
  const first = markPaid(s, { date: paymentDate });

  assert.equal(first.entityID, recurringID);
  assert.equal(s.ledger.recurring[0].nextDue, '2026-03-01T04:30:00Z');
  assert.equal(s.ledger.recurring[0].recurrenceAnchor, '2026-02-01T04:30:00Z');
  assert.equal(s.ledger.recurring[0].trialEndsAt, undefined);
  assert.equal(s.ledger.recurring[0].remind, true);
  assert.equal(s.ledger.recurring[0].assistantLastEdit.actionID, first.actionID);
  assert.deepEqual(s.ledger.expenses.map(e => ({ ...e, id: undefined, assistantOrigin: undefined })), [{
    id: undefined, merchant: 'Example membership', amount: 1300, categoryID, accountID, date: paymentDate,
    note: 'Recurring payment', balanceAppliedAt: '2026-11-05T19:20:00Z', balanceRevision, assistantOrigin: undefined,
  }]);
  assert.equal(s.ledger.expenses[0].assistantOrigin.actionID, first.actionID);
  assert.equal(s.ledger.accounts[0].available, 7700);

  markPaid(s, { date: '2026-02-28T13:00:00Z' });
  assert.equal(s.ledger.recurring[0].nextDue, '2026-04-01T03:30:00Z');
  assert.equal(s.ledger.expenses.length, 2);
});

test('weekly and yearly recurrence follow the local calendar across DST and leap days', () => {
  for (const [bill, nextDue] of [
    [{ cycle: 'Weekly', nextDue: '2026-03-01T23:30:00Z' }, '2026-03-08T22:30:00Z'],
    [{ cycle: 'Weekly', nextDue: '2026-03-01T07:30:00Z' }, '2026-03-08T07:30:00Z'],
    [{ cycle: 'Weekly', nextDue: '2026-10-25T05:30:00Z' }, '2026-11-01T05:30:00Z'],
    [{ cycle: 'Yearly', nextDue: '2024-02-29T16:15:00Z' }, '2025-02-28T16:15:00Z'],
    [{ cycle: 'Yearly', nextDue: '2027-02-28T16:15:00Z', recurrenceAnchor: '2024-02-29T16:15:00Z' }, '2028-02-29T16:15:00Z'],
  ]) {
    const s = state({ bill });
    markPaid(s);
    assert.equal(s.ledger.recurring[0].nextDue, nextDue);
    assert.equal(s.ledger.expenses[0].date, '2026-11-05T19:20:00Z');
  }
});

test('a recurring payment from a linked account uses its snapshot without changing its balance', () => {
  const s = state({ linked: true });
  const account = structuredClone(s.ledger.accounts[0]);
  markPaid(s);
  assert.deepEqual(s.ledger.accounts[0], account);
  assert.equal(s.ledger.expenses[0].balanceRevision, balanceRevision);
  assert.equal(s.ledger.expenses[0].balanceAppliedAt, undefined);
});

test('marking a bill paid rejects an existing bank charge before advancing', () => {
  const s = state({ linked: true, bankActivity: [{ transactions: [{
    id: 'example-charge', accountKey: bankAccountKey, merchant: 'Example membership', amountCents: 1300,
    date: '2026-11-05', currency: 'USD', pending: false, isTransfer: false,
  }] }] });
  const before = structuredClone(s);
  assert.throws(() => markPaid(s), { status: 409, message: /possible matching purchase/i });
  assert.deepEqual(s, before);
});

test('replaying or repeating a successful recurring payment does not advance twice', () => {
  const s = state();
  const request = command(s, 'mark_recurring_paid', { recurringID, accountID });
  const result = applyAssistantChange(s, request, 'chatgpt', now);
  const saved = structuredClone(s);
  assert.deepEqual(applyAssistantChange(s, request, 'chatgpt', now), { ...result, repeated: true });
  assert.throws(() => markPaid(s), { status: 409, message: /possible matching purchase/i });
  assert.deepEqual(s, saved);
});

test('rejecting an out-of-range balance leaves the recurring schedule and purchase history unchanged', () => {
  const s = state();
  s.ledger.accounts[0].available = -99_999_999_999;
  const before = structuredClone(s);
  assert.throws(() => markPaid(s), /invalid account balance/i);
  assert.deepEqual(s, before);
});

test('cancelled subscriptions and unknown-price trials cannot be marked paid', () => {
  for (const [bill, message] of [
    [{ cancelledAt: '2026-01-01T00:00:00Z' }, /cancelled/i],
    [{ amount: 0, renewalAmountUnknown: true, trialEndsAt: '2026-02-01T04:30:00Z' }, /renewal price/i],
  ]) {
    const s = state({ bill });
    const before = structuredClone(s);
    assert.throws(() => markPaid(s), { message });
    assert.deepEqual(s, before);
  }
});

test('saving an unknown-price trial excludes a fabricated charge and permits adding the real price later', () => {
  const s = state();
  const args = { name: 'Example trial', amountCents: 0, categoryID, nextDue: '2026-11-20T05:00:00Z', cycle: 'Monthly', remind: true };
  const before = structuredClone(s);
  assert.throws(() => change(s, 'save_recurring', args), /trial|amount/i);
  assert.deepEqual(s, before);

  const created = change(s, 'save_recurring', { ...args, isTrial: true });
  const trial = s.ledger.recurring.find(bill => bill.id === created.entityID);
  assert.equal(trial.amount, 0);
  assert.equal(trial.renewalAmountUnknown, true);
  assert.equal(trial.trialEndsAt, '2026-11-20T05:00:00Z');
  assert.equal(trial.remind, true);

  change(s, 'save_recurring', { ...args, recurringID: created.entityID, amountCents: 500, nextDue: '2026-11-21T05:00:00Z' });
  const updated = s.ledger.recurring.find(bill => bill.id === created.entityID);
  assert.equal(updated.amount, 500);
  assert.equal(updated.renewalAmountUnknown, false);
  assert.equal(updated.trialEndsAt, '2026-11-21T05:00:00Z');
  assert.equal(s.ledger.expenses.length, 0);
});

test('editing the same local due date retains the anchor but changing billing frequency resets it', () => {
  const s = state({ bill: { nextDue: '2026-03-01T04:30:00Z', recurrenceAnchor: '2026-02-01T04:30:00Z' } });
  const args = { recurringID, name: 'Example membership', amountCents: 1300, categoryID, nextDue: '2026-02-28T18:00:00Z', cycle: 'Monthly', remind: true };
  change(s, 'save_recurring', args);
  assert.equal(s.ledger.recurring[0].recurrenceAnchor, '2026-02-01T04:30:00Z');

  change(s, 'save_recurring', { ...args, cycle: 'Yearly' });
  assert.equal(s.ledger.recurring[0].recurrenceAnchor, '2026-02-28T18:00:00Z');
});

test('recording cancellation stops reminders and resuming can turn them back on', () => {
  const s = state();
  const due = s.ledger.recurring[0].nextDue;
  const cancelled = change(s, 'set_recurring_tracking', { recurringID, action: 'cancel' });
  assert.equal(cancelled.entityID, recurringID);
  assert.equal(s.ledger.recurring[0].cancelledAt, '2026-11-05T19:20:00Z');
  assert.equal(s.ledger.recurring[0].remind, false);
  assert.equal(s.ledger.recurring[0].assistantLastEdit.actionID, cancelled.actionID);

  change(s, 'set_recurring_tracking', { recurringID, action: 'resume', remind: true });
  assert.equal(s.ledger.recurring[0].cancelledAt, undefined);
  assert.equal(s.ledger.recurring[0].remind, true);
  assert.equal(s.ledger.recurring[0].nextDue, due);
  assert.equal(s.ledger.expenses.length, 0);
});
