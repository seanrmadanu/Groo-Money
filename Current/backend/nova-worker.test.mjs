import test from 'node:test';
import assert from 'node:assert/strict';
import path from 'node:path';
import { build } from 'esbuild';
import { Miniflare, convertV4MiniflareOptions, Response as WorkerResponse, Log, LogLevel } from 'miniflare';
import { authEnv, jwt, authReply } from './test-auth-helper.mjs';
import { limitsFromEnv, actualNanos, NANOS } from './nova-budget.mjs';
import { checkedPlan, isPeriod, needsCare } from './nova-plan.mjs';

const today = () => new Date().toISOString().slice(0, 10);
const plan = (changes = {}) => ({ topic: 'spending', period: 'this month', compareTo: 'none', show: 'total', merchant: '', category: '', account: '', search: '', amount: '', reply: '', ...changes });
const question = (changes = {}) => ({ consent: 1, question: 'what did I blow on takeout this month', today: today(), categories: ['Dining', 'Groceries'], ...changes });
const bundled = await build({ entryPoints: [path.resolve(import.meta.dirname, 'nova-worker.mjs')], bundle: true, write: false, format: 'esm', platform: 'browser', target: 'es2022', conditions: ['workerd', 'worker', 'browser'], external: ['node:*', 'cloudflare:*'], logLevel: 'silent' });

async function service(settings, run, model = () => ({})) {
  const calls = [];
  const mf = new Miniflare(convertV4MiniflareOptions({
    name: 'nova-test', modules: [{ type: 'ESModule', path: path.resolve(import.meta.dirname, 'nova-test-bundle.mjs'), contents: bundled.outputFiles[0].text }],
    compatibilityDate: '2026-10-01', compatibilityFlags: ['nodejs_compat', 'global_fetch_strictly_public'], cf: false, telemetry: { enabled: false }, log: new Log(LogLevel.NONE),
    bindings: { ...authEnv, ANTHROPIC_API_KEY: 'test-key', NOVA_ENABLED: 'on', NOVA_MONTHLY_USD: '5', ...settings },
    durableObjects: { NOVA_BUDGET: { className: 'NovaBudget', useSQLite: true } },
    outboundService: async request => {
      const host = new URL(request.url).hostname;
      if (host === 'api.anthropic.com') {
        const body = await request.json(); calls.push({ body, headers: Object.fromEntries(request.headers) });
        const reply = await model(calls.length, body);
        if (reply.fail) throw new Error('connection dropped');
        return new WorkerResponse(JSON.stringify(reply.error ?? {
          id: 'msg_test', type: 'message', role: 'assistant', model: body.model, stop_reason: reply.stop ?? 'end_turn',
          content: [{ type: 'thinking', thinking: '', signature: 'x' }, { type: 'text', text: reply.text ?? JSON.stringify(plan({ category: 'Dining' })) }],
          usage: reply.usage ?? { input_tokens: 1200, output_tokens: 200 },
        }), { status: reply.status ?? 200, headers: { 'Content-Type': 'application/json' } });
      }
      assert.ok(['www.googleapis.com', 'identitytoolkit.googleapis.com'].includes(host), 'Unexpected host ' + host);
      const uid = host === 'identitytoolkit.googleapis.com' ? JSON.parse(Buffer.from((await request.clone().json()).idToken.split('.')[1], 'base64url')).sub : '';
      const reply = authReply(request, { localId: uid });
      return new WorkerResponse(JSON.stringify(reply.body), { headers: reply.headers });
    },
  }));
  const ask = async (uid = 'alice', body = question(), headers = {}) => {
    const response = await mf.dispatchFetch('https://nova.example/v1/interpret', { method: 'POST', headers: { ...(uid ? { Authorization: 'Bearer ' + jwt(uid) } : {}), ...headers }, body: typeof body === 'string' ? body : JSON.stringify(body) });
    return { status: response.status, ...await response.json() };
  };
  try { await run({ ask, calls }); } finally { await mf.dispose(); }
}

test('a natural question becomes a checked plan, and only the agreed details leave the server', async () => {
  await service({}, async ({ ask, calls }) => {
    const reply = await ask();
    assert.equal(reply.status, 200);
    assert.deepEqual(reply.plan, plan({ category: 'Dining' }));
    assert.equal(reply.remainingToday, 19);
    const { body, headers } = calls[0];
    assert.equal(headers.authorization, 'Bearer test-key');
    assert.equal(body.model, 'claude-haiku-5-5');
    assert.equal(body.max_tokens, 1024);
    assert.equal(body.tools, undefined);
    assert.deepEqual(Object.keys(JSON.parse(body.messages[0].content)).sort(), ['categories', 'previousQuestion', 'question', 'today']);
    assert.equal(JSON.stringify(body).includes('alice'), false);
  });
});

test('nothing is paid for when Nova is off, misconfigured, signed out, or sent a bad request', async () => {
  for (const settings of [{ NOVA_ENABLED: 'off' }, { NOVA_ENABLED: '' }, { NOVA_MONTHLY_USD: '' }, { NOVA_MONTHLY_USD: '5000' }, { NOVA_MONTHLY_USD: '-1' }, { NOVA_USER_DAILY: '9999' }, { ANTHROPIC_API_KEY: '' }]) {
    await service(settings, async ({ ask, calls }) => {
      assert.deepEqual(await ask(), { status: 503, unavailable: 'off' });
      assert.equal(calls.length, 0);
    });
  }
  await service({}, async ({ ask, calls }) => {
    assert.equal((await ask(null)).status, 401);
    assert.equal((await ask(null, question(), { Authorization: 'Bearer made-up' })).status, 401);
    for (const body of ['{', question({ consent: 0 }), question({ question: '' }), question({ question: 'x'.repeat(301) }), question({ today: '2020-01-01' }), question({ today: '2026-13-45' }), question({ categories: Array(41).fill('a') }), question({ balance: 100 }), 'x'.repeat(9000)]) {
      assert.equal((await ask('alice', body)).unavailable, 'invalid');
    }
    assert.equal(calls.length, 0);
  });
});

test('each person has minute and daily limits that do not touch anyone else', async () => {
  await service({ NOVA_USER_DAILY: '3' }, async ({ ask, calls }) => {
    for (let i = 0; i < 3; i++) assert.equal((await ask()).status, 200);
    assert.deepEqual(await ask(), { status: 429, unavailable: 'daily_limit' });
    assert.equal((await ask('bob')).status, 200);
    assert.equal(calls.length, 4);
  });
  await service({}, async ({ ask, calls }) => {
    const replies = [];
    for (let i = 0; i < 12; i++) replies.push(await ask());
    assert.ok(replies.some(reply => reply.unavailable === 'slow_down'));
    assert.ok(calls.length <= 10, 'five a minute, across at most two clock minutes');
  });
});

test('one network cannot use many made-up accounts to pass its daily limit', async () => {
  await service({ NOVA_MONTHLY_USD: '25' }, async ({ ask, calls }) => {
    const replies = [];
    for (let i = 0; i < 104; i++) replies.push(await ask('fake-' + i, question(), { 'CF-Connecting-IP': '192.0.2.1' }));
    assert.equal(replies.filter(reply => reply.status === 200).length, 100);
    assert.equal(replies.at(-1).unavailable, 'daily_limit');
    assert.equal(calls.length, 100);
    assert.equal((await ask('real', question(), { 'CF-Connecting-IP': '192.0.2.2' })).status, 200);
  });
});

test('many people asking at once cannot pass the shared cap, even if every call is lost', async () => {
  // The daily share of 5 cents is one cent.
  await service({ NOVA_MONTHLY_USD: '0.05' }, async ({ ask, calls }) => {
    const replies = await Promise.all(Array.from({ length: 40 }, (_, i) => ask('user-' + i, question(), { 'CF-Connecting-IP': '192.0.2.' + i })));
    assert.ok(replies.every(reply => ['no_answer', 'resting'].includes(reply.unavailable)));
    assert.ok(replies.some(reply => reply.unavailable === 'resting'));
    // Each lost call may have been billed in full: 1,024 answer tokens plus its input.
    const mostPerCall = 1024 * 500 + JSON.stringify(calls[0].body).length * 200;
    assert.ok(calls.length > 0 && calls.length * mostPerCall <= 0.01 * NANOS, `${calls.length} calls`);
    assert.equal((await ask('late')).unavailable, 'resting');
  }, () => ({ fail: true }));
});

test('a finished question costs its real amount, and a provider error costs nothing', async () => {
  // One cent a day holds about four worst cases, so reaching 20 needs settling.
  await service({ NOVA_MONTHLY_USD: '0.05' }, async ({ ask }) => {
    for (let i = 0; i < 20; i++) assert.equal((await ask('user-' + i)).status, 200, 'question ' + i);
  });
  await service({ NOVA_MONTHLY_USD: '0.05' }, async ({ ask, calls }) => {
    for (let i = 0; i < 20; i++) assert.equal((await ask('user-' + i)).unavailable, 'no_answer');
    assert.equal(calls.length, 20, 'no hidden retries');
  }, () => ({ status: 529, error: { type: 'error', error: { type: 'overloaded_error', message: 'busy' } } }));
});

test('refused, cut-off, malformed and invented replies never reach the app', async () => {
  const replies = [
    { stop: 'refusal' }, { stop: 'max_tokens' }, { text: 'You have $5,000!' },
    { text: JSON.stringify({ ...plan(), answer: 'You have $5,000' }) },
    { text: JSON.stringify(plan({ merchant: 'Costco' })) }, { text: JSON.stringify(plan({ category: 'Rent' })) },
  ];
  await service({}, async ({ ask }) => {
    for (let i = 0; i < replies.length; i++) assert.deepEqual(await ask('user-' + i), { status: 502, unavailable: 'no_answer' });
  }, count => replies[count - 1]);
});

test('plans are checked field by field', () => {
  const input = { question: 'Can I spend $45 at Trader Joe’s?', previousQuestion: '', categories: ['Groceries'] };
  assert.equal(checkedPlan(plan({ merchant: "trader joe's" }), input).merchant, "trader joe's");
  assert.equal(checkedPlan(plan({ merchant: 'joe' }), input), null);
  assert.equal(checkedPlan(plan({ topic: 'afford', amount: '45', category: 'Groceries' }), input).amount, '45');
  assert.equal(checkedPlan(plan({ topic: 'afford', amount: '0', category: 'Groceries' }), input), null);
  assert.equal(checkedPlan(plan({ topic: 'afford', amount: '45' }), input), null);
  assert.equal(checkedPlan(plan({ topic: 'accounts', compareTo: 'last month' }), input), null);
  // A change or an off-topic request carries nothing else back to the app.
  assert.deepEqual(checkedPlan(plan({ topic: 'change', merchant: 'x', amount: '9' }), input), plan({ topic: 'change', period: 'none' }));
  for (const good of ['none', '2026-02', '2026-02-28', '2026-01-01 to 2026-02-01']) assert.ok(isPeriod(good), good);
  for (const bad of ['2026-02-30', '2026-13', '2026-02-02 to 2026-01-01', 'last decade', '2026-01-01 to 2026-01-02 to 2026-01-03']) assert.equal(isPeriod(bad), false, bad);
});

test('chat replies pass only when the question and the reply are harmless', () => {
  const chat = (question, reply) => checkedPlan(plan({ topic: 'chat', merchant: 'x', reply }), { question, previousQuestion: '', categories: [] });
  assert.deepEqual(chat('tell me a joke', ' Why did the penny cross the road? It had no cents. '), plan({ topic: 'chat', period: 'none', reply: 'Why did the penny cross the road? It had no cents.' }));
  // The word list holds even when the model calls these chat.
  for (const question of ['who should I vote for', 'tell me a joke about Christians', 'is Trump good', 'tell me a sexy story', 'Was ist mit der Politics?']) {
    assert.deepEqual(chat(question, 'Sure!'), plan({ topic: 'off_topic', period: 'none' }), question);
  }
  assert.equal(chat('why are we here', 'God made us.').topic, 'off_topic');
  for (const reply of ['', 'x'.repeat(301), 'See https://example.com', '<b>Hi</b>', 'You spent $40 today.', 'Your balance is $500.', 'I just paid your rent.']) assert.equal(chat('hi', reply), null, reply);
  for (const question of ['what is the capital of Japan', 'how many ounces in a cup', 'why is the sky blue']) assert.equal(chat(question, 'Tokyo.').topic, 'chat');
  // A reply can't ride along on any other topic.
  assert.equal(checkedPlan(plan({ reply: 'You have $5,000' }), { question: 'x', previousQuestion: '', categories: [] }).reply, '');
});

test('someone who may be in danger gets help even with no questions or money left', async () => {
  for (const words of ['i want to kill myself', 'thinking about suicide', "I don't want to live anymore", 'i want to die']) assert.ok(needsCare(words), words);
  for (const words of ['kill my netflix subscription', 'how much did i spend on die cutting', 'end the trial']) assert.equal(needsCare(words), false, words);
  await service({ NOVA_USER_DAILY: '1' }, async ({ ask, calls }) => {
    await ask();
    assert.equal((await ask()).unavailable, 'daily_limit');
    assert.equal((await ask('alice', question({ question: 'i want to kill myself' }))).plan.topic, 'care');
    assert.equal(calls.length, 1);
  });
});

test('the monthly amount cannot be typed past the ceiling and prices use whole numbers', () => {
  assert.equal(limitsFromEnv({ NOVA_ENABLED: 'on', NOVA_MONTHLY_USD: '26' }), null);
  assert.equal(limitsFromEnv({ NOVA_ENABLED: 'on', NOVA_MONTHLY_USD: '5' }).monthNanos, 5 * NANOS);
  assert.equal(actualNanos({ input_tokens: 1_000_000, output_tokens: 1_000_000 }), 0.6 * NANOS);
  assert.equal(actualNanos({ output_tokens: 1 }), null);
});
