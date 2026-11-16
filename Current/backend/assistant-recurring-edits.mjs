const stamp = date => date.toISOString().replace(/\.\d{3}Z$/, 'Z');
const calendarDay = 86_400_000;

function calendarFor(timeZone) {
  return new Intl.DateTimeFormat('en-CA', {
    timeZone, calendar: 'gregory', numberingSystem: 'latn', hourCycle: 'h23',
    year: 'numeric', month: 'numeric', day: 'numeric', hour: 'numeric', minute: 'numeric', second: 'numeric',
  });
}

function wallClockDate(timestamp, calendar) {
  const parts = Object.fromEntries(calendar.formatToParts(timestamp).map(({ type, value }) => [type, Number(value)]));
  // Use UTC fields for calendar arithmetic without applying the host time zone.
  const date = new Date(0);
  date.setUTCFullYear(parts.year, parts.month - 1, parts.day);
  date.setUTCHours(parts.hour, parts.minute, parts.second);
  return date;
}

function localInstant(date, calendar) {
  const target = +date;
  const candidates = [-calendarDay, calendarDay].map(delta => {
    const sample = target + delta;
    const offset = +wallClockDate(sample, calendar) - sample;
    return target - offset;
  });
  const matching = candidates.filter(candidate => +wallClockDate(candidate, calendar) === target);
  // Match Calendar's earlier time on an overlap and move forward through a gap.
  return new Date(matching.length ? Math.min(...matching) : Math.max(...candidates));
}

function lastDayOfMonth(date) {
  const end = new Date(date);
  end.setUTCMonth(end.getUTCMonth() + 1, 0);
  return end.getUTCDate();
}

const recurrenceAnchor = bill => Number.isFinite(Date.parse(bill.recurrenceAnchor)) ? bill.recurrenceAnchor : bill.nextDue;

function advanceBill(bill, anchor, zone) {
  const calendar = calendarFor(zone);
  const due = wallClockDate(Date.parse(bill.nextDue), calendar);
  if (bill.cycle === 'Weekly') {
    due.setUTCDate(due.getUTCDate() + 7);
    return localInstant(due, calendar);
  }

  const currentDay = due.getUTCDate();
  due.setUTCMonth(due.getUTCMonth() + (bill.cycle === 'Monthly' ? 1 : 12), 1);
  due.setUTCDate(Math.min(currentDay, lastDayOfMonth(due)));
  // Apply the anchor after the calendar addition, as the phone does.
  const target = wallClockDate(+localInstant(due, calendar), calendar);
  const anchorDay = wallClockDate(Date.parse(anchor), calendar).getUTCDate();
  target.setUTCDate(Math.min(anchorDay, lastDayOfMonth(target)));
  return localInstant(target, calendar);
}

function findBill(ledger, id, fail) {
  return (ledger.recurring ?? []).find(bill => bill.id === id) ?? fail('This recurring payment is unavailable.');
}

export function saveRecurring(ledger, args, { origin, entityID, zone, fail, cents, text, category }) {
  category(ledger, args.categoryID);
  const entity = args.recurringID ? findBill(ledger, args.recurringID, fail) : null;
  const isTrial = args.isTrial ?? Boolean(entity?.trialEndsAt);
  if (args.isTrial !== undefined && typeof args.isTrial !== 'boolean') fail('Specify whether this is a trial.');
  if (!cents(args.amountCents, !isTrial) || !['Weekly', 'Monthly', 'Yearly'].includes(args.cycle)) {
    fail('Provide a valid recurring amount and cycle. Only trials can have an unknown renewal price.');
  }
  if (!text(args.name)) fail('Provide a valid name.');
  if (!Number.isFinite(Date.parse(args.nextDue))) fail('Provide a valid due date.');
  if (typeof args.remind !== 'boolean') fail('Specify whether to request a reminder.');

  const nextDue = stamp(new Date(args.nextDue));
  const values = { name: args.name.trim(), amount: args.amountCents, categoryID: args.categoryID, nextDue,
    cycle: args.cycle, remind: args.remind && !entity?.cancelledAt, recurrenceAnchor: nextDue,
    renewalAmountUnknown: args.amountCents === 0 };
  if (isTrial) values.trialEndsAt = nextDue;
  const label = 'Recurring payment saved';
  if (!entity) {
    const bill = { id: entityID, ...values, assistantOrigin: origin };
    (ledger.recurring ??= []).push(bill);
    return { entity: bill, label };
  }

  const calendar = calendarFor(zone);
  const localDay = date => wallClockDate(Date.parse(date), calendar).setUTCHours(0, 0, 0, 0);
  if (entity.cycle === args.cycle && localDay(entity.nextDue) === localDay(nextDue)) {
    values.recurrenceAnchor = recurrenceAnchor(entity);
  }
  Object.assign(entity, values, { assistantLastEdit: origin });
  if (!isTrial) delete entity.trialEndsAt;
  return { entity, label };
}

export function markRecurringPaid(ledger, args, { origin, now, zone, fail, account, recordPurchase }) {
  const entity = findBill(ledger, args.recurringID, fail);
  if (entity.cancelledAt) fail('Resume tracking before recording a payment for a cancelled subscription.');
  if (entity.renewalAmountUnknown || entity.amount <= 0) fail('Save the confirmed renewal price before recording the payment.');
  const paidFrom = account(ledger, args.accountID);
  const anchor = recurrenceAnchor(entity);
  const nextDue = advanceBill(entity, anchor, zone);
  if (!(+nextDue > Date.parse(entity.nextDue))) fail('The recurring due date could not be advanced.');

  const expense = recordPurchase({
    accountID: paidFrom.id, categoryID: entity.categoryID, merchant: entity.name, amountCents: entity.amount,
    date: args.date === undefined ? stamp(now) : args.date, note: 'Recurring payment',
    deductFromBalance: paidFrom.bankAccountKey == null, confirmDistinct: args.confirmDistinct,
  });
  if (paidFrom.balanceRevision) expense.balanceRevision = paidFrom.balanceRevision;
  entity.nextDue = stamp(nextDue);
  entity.recurrenceAnchor = anchor;
  entity.assistantLastEdit = origin;
  delete entity.trialEndsAt;
  return { entity, label: 'Recurring payment recorded and due date advanced' };
}

export function setRecurringTracking(ledger, args, { origin, now, fail }) {
  const entity = findBill(ledger, args.recurringID, fail);
  let label;
  if (args.action === 'cancel') {
    if (args.remind !== undefined) fail('Reminders are turned off when cancellation is recorded.');
    entity.cancelledAt ??= stamp(now);
    entity.remind = false;
    label = 'Subscription cancellation recorded';
  } else if (args.action === 'resume') {
    if (args.remind !== undefined && typeof args.remind !== 'boolean') fail('Specify whether to request a reminder.');
    delete entity.cancelledAt;
    entity.remind = args.remind ?? entity.remind;
    label = 'Subscription tracking resumed';
  } else {
    fail('Choose whether to record a cancellation or resume tracking.');
  }
  entity.assistantLastEdit = origin;
  return { entity, label };
}
