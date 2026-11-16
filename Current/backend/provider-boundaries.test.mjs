import test from 'node:test';
import assert from 'node:assert/strict';
import { createFirebaseVerifier, AuthError, AuthUnavailable } from './firebase-auth.mjs';
import { authEnv, jwt, owner, authReply } from './test-auth-helper.mjs';
import { normalizeTransaction, syncItem, safeDiagnostic } from './transactions.mjs';
import { createBridge } from './bridge.mjs';

const transaction = (extra = {}) => ({ transaction_id: 'synthetic-tx', account_id: 'checking', amount: 1.23, date: '2026-11-01', iso_currency_code: 'USD', name: 'Market', pending: false, ...extra });
const page = (extra = {}) => ({ added: [], modified: [], removed: [], next_cursor: 'next', has_more: false, ...extra });

for (const [label, patch] of [
  ['nonstring transaction ID', { transaction_id: null }], ['nonstring account ID', { account_id: 1 }],
  ['nonfinite amount', { amount: Infinity }], ['NaN amount', { amount: NaN }],
  ['out-of-range amount', { amount: 1_000_000_000 }], ['invalid date format', { date: '11/01/2026' }],
]) test(`transaction normalization rejects ${label}`, () => assert.throws(() => normalizeTransaction(transaction(patch), 'item', 'production'), /Invalid transaction payload/));

test('transaction normalization bounds merchants and handles null currency, pending IDs and loan transfers', () => {
  const r = normalizeTransaction(transaction({ merchant_name: 'x'.repeat(300), pending_transaction_id: 'pending', amount: -2.5, iso_currency_code: null, pending: true, personal_finance_category: { primary: 'LOAN_PAYMENTS' } }), 'item', 'production');
  assert.equal(r.merchant.length, 200); assert.equal(r.amountCents, -250); assert.equal(r.currency, null);
  assert.equal(r.pendingID, 'production:item:pending'); assert.equal(r.isTransfer, true);
  assert.equal(normalizeTransaction(transaction({ merchant_name: '', name: '' }), 'item', 'production').merchant, 'Bank activity');
});

for (const date of ['2026-02-30', '2025-02-29', '1900-02-29', '2100-02-29', '2026-04-31', '1899-12-31', '0000-01-01', '10000-01-01', '2026-11-01T00:00:00-07:00'])
  test(`transaction normalization rejects invalid or native-unsupported calendar date ${date}`, () => {
    assert.throws(() => normalizeTransaction(transaction({ date }), 'item', 'production'), /Invalid transaction payload/);
  });

test('transaction normalization preserves supported Gregorian dates without a timezone shift', () => {
  for (const date of ['1900-01-01', '2000-02-29', '2024-02-29', '2026-11-01', '9999-12-31'])
    assert.equal(normalizeTransaction(transaction({ date }), 'item', 'production').date, date);
});

for (const patch of [{ added: null }, { modified: {} }, { removed: undefined }, { next_cursor: 123 }, { has_more: 'false' }])
  test(`transaction sync rejects malformed page field ${Object.keys(patch)[0]} without mutating input`, async () => {
    const item = { id: 'item', token: 'synthetic-token', transactionCursor: 'start', transactions: [] }, before = structuredClone(item);
    await assert.rejects(syncItem(item, 'production', async () => page(patch)), /Invalid sync response/);
    assert.deepEqual(item, before);
  });

test('transaction sync rejects a stalled cursor immediately', async () => {
  let calls = 0;
  await assert.rejects(syncItem({ id: 'item', token: 'token', transactionCursor: 'start' }, 'production', async () => { calls++; return page({ next_cursor: 'start', has_more: true }); }), /Cursor did not advance/);
  assert.equal(calls, 1);
});

test('transaction sync enforces 100-page and 10000-record limits without committing a cursor', async () => {
  const item = { id: 'item', token: 'synthetic-token', transactionCursor: 'start', transactions: [] }; let calls = 0;
  await assert.rejects(syncItem(item, 'production', async () => page({ next_cursor: 'cursor-' + ++calls, has_more: true })), /Too many transaction pages/);
  assert.equal(calls, 100); assert.equal(item.transactionCursor, 'start');
  const stored = Array.from({ length: 10000 }, (_, i) => ({ id: 'production:item:' + i }));
  await assert.rejects(syncItem({ ...item, transactions: stored }, 'production', async () => page({ added: [transaction()] })), /history exceeds/);
  assert.equal(stored.length, 10000);
});

test('transaction mutation retries stop after three attempts', async () => {
  let calls = 0; const failure = Object.assign(new Error('synthetic mutation'), { providerCode: 'TRANSACTIONS_SYNC_MUTATION_DURING_PAGINATION' });
  await assert.rejects(syncItem({ id: 'item', token: 'token' }, 'production', async () => { calls++; throw failure; }), error => error === failure);
  assert.equal(calls, 3);
});

test('diagnostic uses the last ERROR event and rejects oversized or unsafe identifiers', () => {
  const result = safeDiagnostic({ link_session_id: 'x'.repeat(129), events: [{ event_name: 'ERROR', event_metadata: { error_code: 'FIRST' } }, { event_name: 'OTHER', event_metadata: { error_code: 'IGNORE' } }, { event_name: 'ERROR', event_metadata: { error_code: 'LAST', request_id: 'unsafe?private', error_type: 'INSTITUTION_ERROR' } }] });
  assert.deepEqual(result, { code: 'LAST', type: 'INSTITUTION_ERROR', requestID: null, sessionID: null });
  assert.deepEqual(safeDiagnostic(), { code: null, type: null, requestID: null, sessionID: null });
});

for (const token of [null, '', 'one.two', 'one.two.three.four', 'a.b.=', 'x'.repeat(16385)])
  test(`Firebase rejects malformed token ${token === null ? 'null' : token.length + ' bytes'} before network access`, async () => {
    const verify = createFirebaseVerifier(async () => { assert.fail('must not contact auth provider'); });
    await assert.rejects(verify(token, authEnv), AuthError);
  });

for (const [label, overrides] of [
  ['overlong subject', { sub: 'x'.repeat(129) }], ['fractional expiry', { exp: Date.now() / 1000 + 3600.5 }],
  ['noninteger issue time', { iat: 0.5 }], ['negative auth time', { auth_time: -1 }],
  ['auth time after issue time', { iat: 1, auth_time: 2 }], ['expiry before issue time', { iat: 10, exp: 5, auth_time: 0 }],
]) test(`Firebase rejects ${label} before fetching certificates`, async () => {
  const verify = createFirebaseVerifier(async () => { assert.fail('must not contact auth provider'); });
  await assert.rejects(verify(jwt('alice', overrides), authEnv), AuthError);
});

test('Firebase classifies signing-certificate HTTP and shape failures as unavailable', async () => {
  for (const response of [() => Response.json({}, { status: 503 }), () => Response.json(null), () => Response.json([]), () => new Response('invalid json')]) {
    const verify = createFirebaseVerifier(async () => response());
    await assert.rejects(verify(jwt(), authEnv), AuthUnavailable);
  }
});

test('Firebase certificate failures do not poison subsequent retries', async () => {
  let attempts = 0;
  const verify = createFirebaseVerifier(async url => {
    if (new URL(url).hostname === 'www.googleapis.com' && ++attempts === 1) throw new Error('synthetic offline');
    const reply = authReply(url); return Response.json(reply.body, { headers: reply.headers });
  });
  await assert.rejects(verify(jwt(), authEnv), AuthUnavailable);
  assert.equal(await verify(jwt(), authEnv), owner('alice')); assert.equal(attempts, 2);
});

test('concurrent Firebase requests share certificate fetches but check each live account separately', async () => {
  let certificateCalls = 0, accountCalls = 0;
  const verify = createFirebaseVerifier(async url => {
    const reply = authReply(url);
    if (new URL(url).hostname === 'www.googleapis.com') { certificateCalls++; await Promise.resolve(); }
    else accountCalls++;
    return Response.json(reply.body, { headers: reply.headers });
  });
  assert.deepEqual(await Promise.all([verify(jwt(), authEnv), verify(jwt(), authEnv), verify(jwt(), authEnv)]), [owner('alice'), owner('alice'), owner('alice')]);
  assert.equal(certificateCalls, 1); assert.equal(accountCalls, 3);
});

test('Firebase certificate cache expires according to provider max-age', async () => {
  let time = Date.now(), certificateCalls = 0;
  const verify = createFirebaseVerifier(async url => {
    const reply = authReply(url);
    if (new URL(url).hostname === 'www.googleapis.com') { certificateCalls++; reply.headers = { 'Cache-Control': 'max-age=60' }; }
    return Response.json(reply.body, { headers: reply.headers });
  }, () => time);
  await verify(jwt(), authEnv); time += 59000; await verify(jwt(), authEnv); assert.equal(certificateCalls, 1);
  time += 1000; await verify(jwt(), authEnv); assert.equal(certificateCalls, 2);
});

for (const [label, response, expected] of [
  ['throttled lookup', () => Response.json({}, { status: 429 }), AuthUnavailable],
  ['failed lookup', () => Response.json({}, { status: 503 }), AuthUnavailable],
  ['rejected lookup', () => Response.json({}, { status: 400 }), AuthError],
  ['missing account', () => Response.json({ users: [] }), AuthError],
  ['invalid revocation time', () => Response.json({ users: [{ localId: 'alice', validSince: 'invalid' }] }), AuthError],
  ['invalid lookup JSON', () => new Response('invalid json'), AuthUnavailable],
]) test(`Firebase fails closed for ${label}`, async () => {
  const verify = createFirebaseVerifier(async url => {
    if (new URL(url).hostname === 'identitytoolkit.googleapis.com') return response();
    const reply = authReply(url); return Response.json(reply.body, { headers: reply.headers });
  });
  await assert.rejects(verify(jwt(), authEnv), expected);
});

test('bank bridge refuses provider redirects without following them or exposing payloads', async () => {
  let calls = 0, saves = 0;
  const handler = await createBridge({ env: 'production', apiToken: 'a'.repeat(32), linkMode: 'native' }, { load: async () => null, save: async () => { saves++; } }, async () => { calls++; return new Response('private provider body', { status: 302, headers: { Location: 'https://evil.example' } }); });
  const r = await handler(new Request('https://tender.example/v1/link-token', { method: 'POST', headers: { Authorization: 'Bearer ' + 'a'.repeat(32) }, body: '{}' }));
  assert.equal(r.status, 502); assert.equal(calls, 1); assert.equal(saves, 0); assert.equal((await r.text()).includes('private provider body'), false);
});

test('concurrent bank bridge requests return busy while preserving one in-flight provider operation', async () => {
  let release, calls = 0;
  const pending = new Promise(resolve => { release = resolve; });
  const handler = await createBridge({ env: 'production', apiToken: 'a'.repeat(32), linkMode: 'native' }, { load: async () => null, save: async () => {} }, async () => { calls++; await pending; return Response.json({ link_token: 'synthetic-link-token' }); });
  const request = () => new Request('https://tender.example/v1/link-token', { method: 'POST', headers: { Authorization: 'Bearer ' + 'a'.repeat(32) }, body: '{}' });
  const first = handler(request()); await Promise.resolve();
  const second = await handler(request()); assert.equal(second.status, 409); release(); assert.equal((await first).status, 200); assert.equal(calls, 1);
  assert.equal((await handler(new Request('https://tender.example/v1/status', { headers: { Authorization: 'Bearer ' + 'a'.repeat(32) } }))).status, 200);
});
