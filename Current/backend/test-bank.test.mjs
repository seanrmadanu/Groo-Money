import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { randomBytes } from 'node:crypto';
import { Miniflare, convertV4MiniflareOptions, Response as WorkerResponse, Log, LogLevel } from 'miniflare';
import { authEnv, jwt, authReply } from './test-auth-helper.mjs';
import { people, bankFor } from '../scripts/friend-accounts.mjs';

const read = async name => JSON.parse((await readFile(new URL(name, import.meta.url), 'utf8')).split('\n').filter(line => !line.trim().startsWith('//')).join('\n'));
const swift = name => readFile(new URL('../Tender/' + name, import.meta.url), 'utf8');

test('the test bank is a separate Sandbox server that shares only sign-in with the live one', async () => {
  const live = await read('wrangler.jsonc'), fake = await read('wrangler.test-bank.jsonc');
  assert.equal(live.vars.PLAID_ENV, 'production');
  assert.equal(fake.vars.PLAID_ENV, 'sandbox');
  assert.notEqual(fake.name, live.name);
  assert.notEqual(fake.vars.TENDER_PUBLIC_URL, live.vars.TENDER_PUBLIC_URL);
  assert.equal(new URL(fake.vars.TENDER_PUBLIC_URL).hostname.split('.')[0], fake.name);
  assert.equal(fake.vars.FIREBASE_PROJECT_ID, live.vars.FIREBASE_PROJECT_ID);
  // A script_name would point the test bank at the live server's storage.
  assert.ok(fake.durable_objects.bindings.every(binding => binding.script_name === undefined));
});

test('the app sends only the reserved test addresses to the test bank', async () => {
  const fake = await read('wrangler.test-bank.jsonc');
  const domain = /domain = "([^"]+)"/.exec(await swift('Core/TestLogin.swift'))[1];
  assert.ok(domain.endsWith('.example'));
  assert.ok(people.every(person => person.email.endsWith('@' + domain)));
  assert.equal(/testBankServer = "([^"]+)"/.exec(await swift('Services/BankClient.swift'))[1], fake.vars.TENDER_PUBLIC_URL);
});

test('each friend has two bank accounts within Plaid Sandbox limits', () => {
  assert.equal(people.length, 5);
  assert.equal(new Set(people.map(person => person.email)).size, 5);
  for (const person of people) {
    const bank = bankFor(person);
    assert.deepEqual(bank.override_accounts.map(account => account.subtype), ['checking', 'savings']);
    assert.ok(bank.override_accounts.flatMap(account => account.transactions).length < 250);
    assert.ok(JSON.stringify(bank).length < 55000);
  }
});

test('the test bank server talks only to Plaid Sandbox and refuses live bank tokens', async () => {
  const names = ['worker.mjs', 'bridge.mjs', 'config.mjs', 'transactions.mjs', 'vault-storage.mjs', 'firebase-auth.mjs'];
  const modules = await Promise.all(names.map(async name => ({ type: 'ESModule', path: path.resolve(import.meta.dirname, name), contents: await readFile(new URL(name, import.meta.url), 'utf8') })));
  const { vars } = await read('wrangler.test-bank.jsonc');
  const hosts = new Set();
  const mf = new Miniflare(convertV4MiniflareOptions({
    name: 'groo-money-test-bank', modules, compatibilityDate: '2026-10-01', compatibilityFlags: ['nodejs_compat'],
    cf: false, telemetry: { enabled: false }, log: new Log(LogLevel.ERROR),
    bindings: { ...vars, ...authEnv, PLAID_CLIENT_ID: 'test', PLAID_SECRET: 'test', TENDER_API_TOKEN: 'test-bank-token-'.repeat(3), TENDER_ENCRYPTION_KEY: randomBytes(32).toString('base64') },
    durableObjects: { BANK_VAULT: { className: 'BankVault', useSQLite: true }, ACCOUNT_BANK_VAULT: { className: 'AccountBankVault', useSQLite: true } },
    outboundService: async request => {
      const url = new URL(request.url);
      if (url.hostname === 'www.googleapis.com') { const reply = authReply(request); return new WorkerResponse(JSON.stringify(reply.body), { headers: reply.headers }); }
      const body = await request.json();
      if (url.hostname === 'identitytoolkit.googleapis.com') {
        const claims = JSON.parse(Buffer.from(body.idToken.split('.')[1], 'base64url'));
        return new WorkerResponse(JSON.stringify({ users: [{ localId: claims.sub, validSince: '0' }] }));
      }
      hosts.add(url.hostname);
      const balances = { iso_currency_code: 'USD', available: 100, current: 100 };
      const reply = url.pathname === '/item/public_token/exchange' ? { item_id: 'item', access_token: 'access-sandbox-item' }
        : url.pathname === '/accounts/balance/get' ? { accounts: ['checking', 'savings'].map(name => ({ account_id: name, type: 'depository', subtype: name, name, balances })) }
        : url.pathname === '/transactions/sync' ? { added: [], modified: [], removed: [], next_cursor: 'one', has_more: false } : {};
      return new WorkerResponse(JSON.stringify(reply));
    },
  }));
  const call = (uid, route, method = 'GET', body) => mf.dispatchFetch('https://test-bank.example' + route, { method, headers: { Authorization: 'Bearer ' + jwt(uid) }, ...(body ? { body: JSON.stringify(body) } : {}) });
  try {
    assert.equal((await call('friend1', '/v2/exchange', 'POST', { publicToken: 'public-production-real' })).status, 400);
    assert.equal(hosts.size, 0);
    assert.equal((await call('friend1', '/v2/exchange', 'POST', { publicToken: 'public-sandbox-one', institutionName: 'First Platypus Bank' })).status, 200);
    const synced = await (await call('friend1', '/v2/sync', 'POST')).json();
    assert.equal(synced.environment, 'sandbox');
    assert.equal(synced.accounts.length, 2);
    assert.deepEqual((await (await call('friend2', '/v2/connections')).json()).connections, []);
    assert.deepEqual([...hosts], ['sandbox.plaid.com']);
  } finally { await mf.dispose(); }
});
