import test from 'node:test';
import assert from 'node:assert/strict';
import { createBridge } from './bridge.mjs';

async function harness({ failAfterProvider = false, failReservation = false } = {}) {
  let saved = { environment: 'sandbox', items: [{ id: 'item', token: 'synthetic' }], sessions: [] };
  let calls = [], handler;
  const storage = { load: async () => structuredClone(saved), save: async value => {
    if (failReservation || (failAfterProvider && calls.length)) throw new Error('synthetic disk failure');
    saved = structuredClone(value);
  } };
  const provider = async url => {
    const endpoint = new URL(url).pathname; calls.push(endpoint);
    return Response.json(endpoint === '/transactions/sync'
      ? { added: [], modified: [], removed: [], next_cursor: 'next', has_more: false }
      : { accounts: [] });
  };
  const restart = async () => { handler = await createBridge({ env: 'sandbox', apiToken: 'a'.repeat(32) }, storage, provider); };
  await restart();
  return { calls, restart, api: route => handler(new Request('https://test.example/v1/' + route, { method: 'POST', headers: { Authorization: 'Bearer ' + 'a'.repeat(32) } })) };
}

for (const [first, second, endpoint] of [
  ['sync', 'balances/refresh', '/accounts/balance/get'],
  ['balances/refresh', 'sync', '/accounts/balance/get'],
  ['sync', 'transactions/sync', '/transactions/sync'],
  ['transactions/sync', 'sync', '/transactions/sync'],
]) test(`${first} and ${second} share the same provider attempt cooldown across restarts`, async () => {
  const h = await harness();
  assert.equal((await h.api(first)).status, 200);
  await h.restart();
  const response = await h.api(second);
  assert.equal(h.calls.filter(p => p === endpoint).length, 1);
  if (second === 'balances/refresh') {
    assert.equal(response.status, 429);
    assert.ok(Number(response.headers.get('Retry-After')) > 0);
  } else assert.equal(response.status, 200);
});

test('manual balance attempts are reserved before provider calls even when result persistence fails', async () => {
  const h = await harness({ failAfterProvider: true });
  await h.api('balances/refresh');
  await h.restart();
  assert.equal((await h.api('balances/refresh')).status, 429);
  assert.equal(h.calls.length, 1);
});

test('failed budget persistence prevents any manual balance provider call', async () => {
  const h = await harness({ failReservation: true });
  assert.equal((await h.api('balances/refresh')).status, 502);
  assert.equal(h.calls.length, 0);
});
