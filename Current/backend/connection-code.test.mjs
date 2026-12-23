import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import path from 'node:path';
import { randomBytes, createHash } from 'node:crypto';
import { build } from 'esbuild';
import { Miniflare, convertV4MiniflareOptions, Response as WorkerResponse, Log, LogLevel } from 'miniflare';
import { authEnv, jwt, authReply } from './test-auth-helper.mjs';
import { newConnectionCode, readConnectionCode } from './assistant-pages.mjs';

const base = 'https://tender-ai.example', callbacks = { chatgpt: 'https://chatgpt.com/callback', claude: 'https://claude.ai/callback' };
const clientID = provider => callbacks[provider].replace('callback', 'client.json');
const bundle = extra => build({ entryPoints: [path.resolve(import.meta.dirname, 'assistant-worker.mjs')], bundle: true, write: false, format: 'esm', platform: 'browser', target: 'es2022', conditions: ['workerd', 'worker', 'browser'], logLevel: 'silent', ...extra });

test('codes are easy to read and forgiving to type', () => {
  for (let i = 0; i < 200; i++) assert.match(newConnectionCode(randomBytes), /^[ABCDEFGHJKMNPQRSTUVWXYZ2-9]{6}$/);
  for (const typed of ['ABC234', 'abc-234', ' abc 234 ', 'ABC–234']) assert.equal(readConnectionCode(typed), 'ABC234');
  for (const typed of ['', 'ABC23', 'ABC2345', 'ABC-23O', 'ABC231', null, {}]) assert.equal(readConnectionCode(typed), null);
});

test('a code stops working after 10 minutes', async t => {
  const stub = { name: 'cloudflare', setup(b) { b.onResolve({ filter: /^cloudflare:/ }, args => ({ path: args.path, namespace: 'stub' })); b.onLoad({ filter: /.*/, namespace: 'stub' }, () => ({ contents: 'export class WorkerEntrypoint {}; export const env = {}, waitUntil = () => {};' })); } };
  const code = (await bundle({ external: ['node:*'], plugins: [stub] })).outputFiles[0].text;
  const { AssistantAuthorization } = await import('data:text/javascript;base64,' + Buffer.from(code).toString('base64'));
  const saved = new Map(), storage = { get: async key => saved.get(key), put: async (key, value) => { saved.set(key, value); }, setAlarm: async () => {}, deleteAll: async () => saved.clear() };
  const object = new AssistantAuthorization({ storage, blockConcurrencyWhile: work => work() });
  const call = (route, body) => object.fetch(new Request('https://approval.internal/' + route, { method: 'POST', body: JSON.stringify(body) }));
  t.mock.timers.enable({ apis: ['Date'], now: 1_000_000 });
  const offer = () => call('offer', { owner: 'a', provider: 'claude', expires: Date.now() + 600000 });
  assert.equal((await offer()).status, 200);
  t.mock.timers.setTime(1_599_999);
  assert.equal((await call('check', { owner: 'a' })).status, 200);
  assert.equal((await offer()).status, 409, 'A live code is never given to someone else');
  t.mock.timers.setTime(1_600_000);
  assert.equal((await call('check', { owner: 'a' })).status, 404);
  assert.equal((await call('redeem', { id: 'x', provider: 'claude' })).status, 404);
});

test('a code from the iPhone connects only its own account, once', async t => {
  const bundled = await bundle({ external: ['node:*', 'cloudflare:*'] });
  const mf = new Miniflare(convertV4MiniflareOptions({
    name: 'connection-code', modules: [{ type: 'ESModule', path: path.resolve(import.meta.dirname, 'connection-code-bundle.mjs'), contents: bundled.outputFiles[0].text }],
    compatibilityDate: '2026-10-01', compatibilityFlags: ['nodejs_compat', 'global_fetch_strictly_public'], cf: false, telemetry: { enabled: false }, log: new Log(LogLevel.ERROR),
    bindings: { ...authEnv, TENDER_AI_PUBLIC_URL: base, AI_ENCRYPTION_KEY: randomBytes(32).toString('base64'), AI_TEST_DIAGNOSTICS: 'synthetic-only' }, kvNamespaces: ['OAUTH_KV'],
    durableObjects: { AI_LEDGER: { className: 'AssistantLedgerVault', useSQLite: true }, AI_AUTH: { className: 'AssistantAuthorization', useSQLite: true } },
    outboundService: async request => {
      const provider = Object.keys(callbacks).find(name => clientID(name) === request.url);
      if (provider) return WorkerResponse.json({ client_id: request.url, client_name: provider, redirect_uris: [callbacks[provider]], token_endpoint_auth_method: 'none', grant_types: ['authorization_code', 'refresh_token'], response_types: ['code'] });
      const host = new URL(request.url).hostname;
      assert.ok(['www.googleapis.com', 'identitytoolkit.googleapis.com'].includes(host), 'No real AI/bank traffic');
      let reply = authReply(request);
      if (host === 'identitytoolkit.googleapis.com') reply = authReply(request, { localId: JSON.parse(Buffer.from((await request.clone().json()).idToken.split('.')[1], 'base64url')).sub });
      return new WorkerResponse(JSON.stringify(reply.body), { status: reply.status ?? 200, headers: reply.headers });
    },
  }));
  async function call(route, { uid, method = 'GET', body, headers = {} } = {}) {
    const response = await mf.dispatchFetch(base + route, { method, redirect: 'manual', headers: { ...(uid ? { Authorization: 'Bearer ' + jwt(uid) } : {}), ...(body && typeof body !== 'string' ? { 'Content-Type': 'application/json' } : {}), ...headers }, ...(body ? { body: typeof body === 'string' ? body : JSON.stringify(body) } : {}) });
    const text = await response.text(); let data = null; try { data = JSON.parse(text); } catch {}
    return { status: response.status, headers: response.headers, text, data };
  }
  let visitors = 0;
  /** Opens the page Claude or ChatGPT would open, in its own browser. */
  async function open(provider, client = clientID(provider)) {
    const verifier = randomBytes(32).toString('base64url'), ip = '10.0.0.' + ++visitors;
    const page = await call('/authorize?' + new URLSearchParams({ client_id: client, redirect_uri: callbacks[provider], response_type: 'code', scope: 'ledger.read ledger.write', resource: base + '/mcp', state: 's', code_challenge: createHash('sha256').update(verifier).digest('base64url'), code_challenge_method: 'S256' }), { headers: { 'CF-Connecting-IP': ip } });
    assert.equal(page.status, 200, page.text);
    return { provider, client, verifier, input: JSON.parse(/const args=(.*?);let busy/.exec(page.text)[1]), headers: { Origin: base, 'CF-Connecting-IP': ip, Cookie: page.headers.getSetCookie().map(c => c.split(';')[0]).join('; ') } };
  }
  const type = (page, code, changes = {}) => call('/oauth/code', { method: 'POST', body: { ...page.input, code, ...changes }, headers: page.headers });
  const poll = page => call('/oauth/poll', { method: 'POST', body: page.input, headers: page.headers });
  const getCode = async (uid, provider) => (await call('/v3/codes', { uid, method: 'POST', body: { provider } })).data;
  const check = async (uid, code) => call('/v3/codes/' + code, { uid });
  /** Finishes signing in, then reads the budget the way the AI does. */
  async function balance(page) {
    const code = new URL((await poll(page)).data.redirectTo).searchParams.get('code');
    const form = new URLSearchParams({ grant_type: 'authorization_code', code, client_id: page.client, redirect_uri: callbacks[page.provider], code_verifier: page.verifier, resource: base + '/mcp' });
    const token = (await call('/oauth/token', { method: 'POST', body: form.toString(), headers: { 'Content-Type': 'application/x-www-form-urlencoded' } })).data.access_token;
    const read = await call('/mcp', { method: 'POST', headers: { Authorization: 'Bearer ' + token, Accept: 'application/json, text/event-stream' }, body: { jsonrpc: '2.0', id: 1, method: 'tools/call', params: { name: 'tender_context', arguments: {} } } });
    return read.data.result.structuredContent.accounts[0].availableCents;
  }
  try {
    const fixture = JSON.parse(await readFile(new URL('../shared/assistant-funding.json', import.meta.url)));
    await t.test('nobody gets a code without signing in and sharing first', async () => {
      assert.equal((await call('/v3/codes', { method: 'POST', body: { provider: 'claude' } })).status, 401);
      assert.equal((await call('/v3/codes', { uid: 'alice', method: 'POST', body: { provider: 'claude' } })).status, 409);
    });
    for (const [uid, available] of [['alice', 51111], ['bob', 72222]]) {
      const ledger = structuredClone(fixture.ledger); ledger.accounts[0].available = available;
      assert.equal((await call('/v3/ledger', { uid, method: 'PUT', body: { expectedRevision: 0, timeZone: fixture.timeZone, ledger } })).status, 200);
    }
    assert.equal((await call('/v3/codes', { uid: 'alice', method: 'POST', body: { provider: 'assistant' } })).status, 400);
    for (const provider of ['claude', 'chatgpt']) await t.test(provider + ' connects to the account that made the code', async () => {
      const { code, expiresAt } = await getCode('alice', provider), page = await open(provider), left = Date.parse(expiresAt) - Date.now();
      assert.ok(left > 590000 && left <= 600000);
      assert.equal((await poll(page)).status, 202);
      assert.equal((await check('alice', code)).data.status, 'waiting');
      assert.equal((await check('bob', code)).status, 404, 'Someone else can’t look up the code');
      assert.equal((await type(page, code.toLowerCase().replace(/^(...)/, '$1-'))).data.status, 'used');
      assert.equal((await check('alice', code)).data.status, 'used');
      assert.equal(await balance(page), 51111);
      assert.ok((await call('/v3/connections', { uid: 'alice' })).data.connections.some(c => c.provider === provider));
      assert.deepEqual((await call('/v3/connections', { uid: 'bob' })).data.connections, []);
      assert.equal((await type(await open(provider), code)).status, 404, 'A code works once');
    });
    await t.test('a code for the other AI is refused, but not used up', async () => {
      const { code } = await getCode('bob', 'chatgpt'), refused = await type(await open('claude'), code);
      assert.equal(refused.status, 409); assert.match(refused.data.error, /for ChatGPT/);
      assert.equal((await type(await open('chatgpt'), code)).status, 200);
    });
    await t.test('a new code ends the old one', async () => {
      const first = await getCode('bob', 'claude'), second = await getCode('bob', 'claude');
      assert.equal((await type(await open('claude'), first.code)).status, 404);
      assert.equal((await type(await open('claude'), second.code)).status, 200);
    });
    await t.test('only one of two pages can use a code', async () => {
      const { code } = await getCode('bob', 'claude'), pages = [await open('claude'), await open('claude')];
      assert.deepEqual((await Promise.all(pages.map(page => type(page, code)))).map(r => r.status).sort(), [200, 404]);
    });
    await t.test('the page has to be the one that started, on our own site', async () => {
      const { code } = await getCode('bob', 'claude'), page = await open('claude');
      assert.equal((await type(page, code, { proof: 'other' })).status, 403);
      assert.equal((await type({ ...page, headers: { ...page.headers, Origin: 'https://evil.example' } }, code)).status, 403);
      assert.equal((await type(page, 'ABC')).status, 400);
      assert.equal((await type(page, code)).status, 200);
    });
    await t.test('a page stops taking guesses after 10', async () => {
      const page = await open('claude'); let wrong = 0;
      while ((await type(page, 'ZZZZZ' + 'ABCDEFGHJKMN'[wrong])).status === 404) wrong++;
      assert.equal(wrong, 10);
    });
    await t.test('an app nobody confirmed still needs Allow on the iPhone', async () => {
      const impostor = (await call('/oauth/register', { method: 'POST', body: { client_name: 'ChatGPT', redirect_uris: [callbacks.chatgpt], token_endpoint_auth_method: 'none', grant_types: ['authorization_code', 'refresh_token'], response_types: ['code'] } })).data;
      const page = await open('chatgpt', impostor.client_id), { code } = await getCode('alice', 'chatgpt');
      assert.equal((await type(page, code)).data.status, 'approve');
      assert.equal((await poll(page)).status, 202, 'The code alone doesn’t connect it');
      const asked = (await check('alice', code)).data;
      assert.deepEqual(asked, { status: 'approve', requestID: page.input.id });
      assert.equal((await call('/v3/authorize/' + asked.requestID, { uid: 'alice', method: 'POST' })).status, 200);
      assert.equal(await balance(page), 51111);
    });
    await t.test('turning sharing off ends a waiting code', async () => {
      const { code } = await getCode('bob', 'claude');
      await call('/v3/disconnect', { uid: 'bob', method: 'POST' });
      assert.equal((await type(await open('claude'), code)).status, 409);
    });
    await t.test('one account can’t ask for codes without end', async () => {
      let made = 0; while (made < 30 && (await call('/v3/codes', { uid: 'alice', method: 'POST', body: { provider: 'claude' } })).status === 200) made++;
      assert.equal(made, 17, '20 an hour, and 3 were made above');
    });
  } finally { await mf.dispose(); }
});
