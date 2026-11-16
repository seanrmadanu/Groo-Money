import test from 'node:test';
import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { encryptedLedgerStorage } from './assistant-storage.mjs';
import { vaultStorage } from './vault-storage.mjs';
import { encrypt, decrypt } from './bridge.mjs';
import { configFromEnv } from './config.mjs';

function storage(initial = new Map()) {
  let data = new Map(initial); const readBatches = [];
  const methods = map => ({
    async get(key) { if (Array.isArray(key)) { readBatches.push(key.length); return new Map(key.filter(k => map.has(k)).map(k => [k, map.get(k)])); } return map.get(key); },
    async put(key, value) { map.set(key, value); }, async delete(key) { map.delete(key); },
  });
  return { ...methods(data), readBatches, read: () => data,
    async transaction(fn) { const next = new Map(data); await fn(methods(next)); data = next; Object.assign(this, methods(data)); },
  };
}
const key = () => randomBytes(32);

test('empty encrypted ledger and vault storage return null', async () => {
  assert.equal(await encryptedLedgerStorage(storage(), key().toString('base64'), 'owner').load(), null);
  assert.equal(await vaultStorage(storage(), key()).load(), null);
});

for (const badKey of [undefined, '', Buffer.alloc(31).toString('base64'), Buffer.alloc(33).toString('base64')])
  test(`encrypted ledger rejects a ${badKey === undefined ? 'missing' : String(badKey.length) + '-character'} key before reading storage`, () => {
    assert.throws(() => encryptedLedgerStorage({ get() { assert.fail('must not read'); } }, badKey, 'owner'), /storage key/);
  });

test('encrypted ledger authenticates owner and key and never stores readable ledger text', async () => {
  const s = storage(), secret = key(), value = { owner: 'one', ledger: { merchant: 'synthetic-private-merchant' } };
  const encrypted = encryptedLedgerStorage(s, secret.toString('base64'), 'one');
  await encrypted.save(value); assert.deepEqual(await encrypted.load(), value);
  assert.equal(JSON.stringify([...s.read()]).includes(value.ledger.merchant), false);
  await assert.rejects(encryptedLedgerStorage(s, secret.toString('base64'), 'other-owner').load());
  await assert.rejects(encryptedLedgerStorage(s, key().toString('base64'), 'one').load());
});

test('encrypted ledger uses fresh ciphertext for repeated saves and removes obsolete chunks', async () => {
  const s = storage(), encrypted = encryptedLedgerStorage(s, key().toString('base64'), 'owner');
  await encrypted.save({ value: 'private '.repeat(20000) }); assert.ok(s.read().get('ledger-count') > 1);
  await encrypted.save({ value: 'small' }); const first = s.read().get('ledger-0');
  assert.equal(s.read().size, 2); assert.deepEqual(await encrypted.load(), { value: 'small' });
  await encrypted.save({ value: 'small' }); assert.notEqual(s.read().get('ledger-0'), first);
});

for (const count of [null, 0, -1, 1.5, '1', 301]) test(`encrypted ledger rejects invalid chunk count ${JSON.stringify(count)}`, async () => {
  await assert.rejects(encryptedLedgerStorage(storage(new Map([['ledger-count', count]])), key().toString('base64'), 'owner').load(), /Invalid ledger chunks/);
});

test('encrypted ledger rejects missing, non-string, truncated and tampered ciphertext chunks', async () => {
  for (const value of [undefined, 123, 'broken']) {
    const s = storage(new Map([['ledger-count', 1], ...(value === undefined ? [] : [['ledger-0', value]])]));
    await assert.rejects(encryptedLedgerStorage(s, key().toString('base64'), 'owner').load());
  }
  const s = storage(), encrypted = encryptedLedgerStorage(s, key().toString('base64'), 'owner');
  await encrypted.save({ private: 'retain' });
  const raw = Buffer.from(s.read().get('ledger-0'), 'base64'); raw[raw.length - 1] ^= 1;
  s.read().set('ledger-0', raw.toString('base64')); await assert.rejects(encrypted.load());
});

test('encrypted ledger reads more than 100 chunks in bounded batches', async () => {
  const s = storage(), encrypted = encryptedLedgerStorage(s, key().toString('base64'), 'owner');
  const value = { padding: 'x'.repeat(4_600_000) };
  await encrypted.save(value); assert.ok(s.read().get('ledger-count') > 100);
  assert.deepEqual(await encrypted.load(), value);
  assert.ok(s.readBatches.every(n => n <= 100)); assert.equal(s.readBatches.length, 2);
});

test('encrypted ledger rejects its chunk capacity before opening a write transaction', async () => {
  const s = storage(); let transactions = 0; const original = s.transaction.bind(s);
  s.transaction = fn => { transactions++; return original(fn); };
  const encrypted = encryptedLedgerStorage(s, key().toString('base64'), 'owner');
  await assert.rejects(encrypted.save({ padding: 'x'.repeat(13_500_001) }), /Ledger storage limit/);
  assert.equal(transactions, 0); assert.equal(s.read().size, 0);
});

test('failed encrypted ledger write transaction preserves the previous decryptable state', async () => {
  const s = storage(), encrypted = encryptedLedgerStorage(s, key().toString('base64'), 'owner');
  await encrypted.save({ version: 'previous' }); const original = s.transaction.bind(s); let writes = 0;
  s.transaction = fn => original(txn => fn({ ...txn, put: async (k, v) => { if (++writes === 2) throw new Error('synthetic disk full'); await txn.put(k, v); } }));
  await assert.rejects(encrypted.save({ padding: 'x'.repeat(100000) }), /disk full/);
  assert.deepEqual(await encrypted.load(), { version: 'previous' });
});

for (const count of [null, 0, -1, 1.5, '1', 2001]) test(`vault rejects invalid chunk count ${JSON.stringify(count)}`, async () => {
  const s = storage(new Map([['vault-chunk-count', count], ['vault', encrypt({ legacy: true }, key())]]));
  await assert.rejects(vaultStorage(s, key()).load(), /Invalid vault chunks/);
});

test('vault authentication rejects changed versions, keys, tags, IVs and ciphertext', () => {
  const secret = key(), original = encrypt({ items: [{ token: 'synthetic-private' }] }, secret);
  assert.throws(() => decrypt(original, key()));
  for (const field of ['version', 'iv', 'tag', 'data']) {
    const corrupted = JSON.parse(original);
    if (field === 'version') corrupted.version = 2;
    else { const bytes = Buffer.from(corrupted[field], 'base64'); bytes[0] ^= 1; corrupted[field] = bytes.toString('base64'); }
    assert.throws(() => decrypt(JSON.stringify(corrupted), secret), field);
  }
});

test('chunked vault takes precedence over legacy storage and rejects corrupt active chunks', async () => {
  const secret = key(), s = storage(new Map([['vault', encrypt({ legacy: true }, secret)], ['vault-chunk-count', 1], ['vault-chunk-0', 'corrupted']]));
  await assert.rejects(vaultStorage(s, secret).load());
});

function environment(extra = {}) {
  return { PLAID_ENV: 'production', PLAID_CLIENT_ID: 'synthetic-id', PLAID_SECRET: 'synthetic-secret', TENDER_API_TOKEN: 'a'.repeat(32), TENDER_ENCRYPTION_KEY: Buffer.alloc(32).toString('base64'), PLAID_REDIRECT_URI: 'https://tender.example/plaid/oauth', ...extra };
}
for (const [label, extra] of [
  ['unknown environment', { PLAID_ENV: 'development' }], ['missing client', { PLAID_CLIENT_ID: '' }],
  ['missing secret', { PLAID_SECRET: '' }], ['short token', { TENDER_API_TOKEN: 'a'.repeat(31) }],
  ['short encryption key', { TENDER_ENCRYPTION_KEY: Buffer.alloc(31).toString('base64') }],
  ['unsupported country', { PLAID_COUNTRY_CODES: 'US,GB' }], ['empty country', { PLAID_COUNTRY_CODES: '' }],
  ['unknown link mode', { TENDER_LINK_MODE: 'embedded' }], ['insecure redirect', { PLAID_REDIRECT_URI: 'http://tender.example/plaid' }],
  ['credentialed redirect', { PLAID_REDIRECT_URI: 'https://user:password@tender.example/plaid' }],
  ['query redirect', { PLAID_REDIRECT_URI: 'https://tender.example/plaid?secret=x' }],
  ['fragment redirect', { PLAID_REDIRECT_URI: 'https://tender.example/plaid#secret' }],
  ['missing browser URL', { TENDER_LINK_MODE: 'browser', TENDER_PUBLIC_URL: undefined }],
  ['invalid browser URL', { TENDER_LINK_MODE: 'browser', TENDER_PUBLIC_URL: 'invalid' }],
]) test(`configuration rejects ${label}`, () => assert.throws(() => configFromEnv(environment(extra)), /Configure Plaid/));

test('configuration accepts the exact token/key boundaries and trims supported country codes', () => {
  const c = configFromEnv(environment({ PLAID_COUNTRY_CODES: 'US, CA', TENDER_USER_ID: 'synthetic-user' }));
  assert.deepEqual(c.countries, ['US', 'CA']); assert.equal(c.key.length, 32); assert.equal(c.user, 'synthetic-user');
  assert.equal(c.bundle, 'com.sean.tender'); assert.equal(c.dataFile, './data/bank-links-production.enc');
});
