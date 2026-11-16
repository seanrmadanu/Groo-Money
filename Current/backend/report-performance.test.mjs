import test from 'node:test';
import assert from 'node:assert/strict';
import { spendingEntries } from './assistant-app.mjs';

const manual = (extra = {}) => ({ id: 'manual', accountID: 'account', merchant: 'Example store', amount: 100,
  categoryID: 'category', date: '2026-11-01T12:00:00Z', ...extra });
const bank = (extra = {}) => ({ id: 'bank', accountKey: 'production:checking', merchant: 'Example store', amountCents: 100,
  currency: 'USD', date: '2026-11-01', pending: false, isTransfer: false, ...extra });
const fixture = (expenses, transactions) => ({
  accounts: [{ id: 'account', bankAccountKey: 'production:checking' }], expenses,
  bankActivity: [{ transactions }],
});
const entries = ledger => spendingEntries(ledger, 'UTC', date => `${date}T00:00:00Z`);

test('large matching histories format dates in proportion to records, preserving one spending fact', () => {
  const count = 50;
  const ledger = fixture(Array.from({length:count},(_,i) => manual({id:`manual-${i}`,merchant:`Store ${i}`})),
    Array.from({length:count},(_,i) => bank({id:`bank-${i}`,merchant:`Store ${i}`})));
  const Original = Intl.DateTimeFormat;
  let constructions = 0, formats = 0;
  Intl.DateTimeFormat = function (...args) {
    constructions++;
    const formatter = new Original(...args);
    return { format: value => { formats++; return formatter.format(value); } };
  };
  try {
    const result = entries(ledger);
    assert.equal(result.length,count);
    assert.equal(result.reduce((sum,row) => sum + row.amount,0),count * 100);
    assert(constructions <= 2, `created ${constructions} date formatters for ${count} records`);
    assert(formats <= count * 2, `formatted ${formats} dates for ${count} records`);
  } finally { Intl.DateTimeFormat = Original; }
});

test('ambiguous same-day manual or bank matches stay separate spending facts', () => {
  assert.equal(entries(fixture([manual(),manual({id:'manual-2'})],[bank()])).length,3);
  assert.equal(entries(fixture([manual()],[bank(),bank({id:'bank-2'})])).length,3);
});

test('matching respects account, amount, local day and normalized merchant together', () => {
  assert.equal(entries(fixture([manual({merchant:'EXAMPLE-store!'})],[bank()])).length,1);
  for (const change of [{amountCents:101},{merchant:'Another store'},{date:'2026-11-02'}]) {
    assert.equal(entries(fixture([manual()],[bank(change)])).length,2);
  }
  const ledger = fixture([manual()],[bank({accountKey:'production:other'})]);
  ledger.accounts.push({id:'other',bankAccountKey:'production:other'});
  assert.equal(entries(ledger).length,2);
});

test('explicit links, archived bank expenses and ineligible bank activity remain excluded from inferred matching', () => {
  const ledger = fixture([manual({bankTransactionID:'bank'})],[bank(),bank({id:'archived'}),bank({id:'pending',pending:true}),
    bank({id:'credit',amountCents:-100}),bank({id:'transfer',isTransfer:true}),bank({id:'foreign',currency:'EUR'})]);
  ledger.archivedItems = {expenses:[{expense:{bankTransactionID:'archived'}}]};
  assert.equal(entries(ledger).length,1);
});

test('matching uses the caller time zone across a local day boundary', () => {
  const ledger = fixture([manual({date:'2026-11-02T03:00:00Z'})],[bank()]);
  assert.equal(spendingEntries(ledger,'America/Los_Angeles',date => `${date}T08:00:00Z`).length,1);
  assert.equal(spendingEntries(ledger,'UTC',date => `${date}T00:00:00Z`).length,2);
});
