import Anthropic from '@anthropic-ai/sdk';
import { zodOutputFormat } from '@anthropic-ai/sdk/helpers/zod';
import { createHash } from 'node:crypto';
import { createFirebaseVerifier, AuthError } from './firebase-auth.mjs';
import { MODEL, limitsFromEnv, worstCaseNanos, actualNanos } from './nova-budget.mjs';
import { LIMITS, instructions, planSchema, requestSchema, checkedPlan } from './nova-plan.mjs';
export { NovaBudget } from './nova-budget.mjs';

const verifyFirebase = createFirebaseVerifier();
const json = (body, status = 200) => Response.json(body, { status, headers: { 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff' } });
// The app treats every one of these as "use the free Nova".
const unavailable = (reason, status) => json({ unavailable: reason }, status);
const format = zodOutputFormat(planSchema);
// Text can't have more tokens than bytes. The extra allowance covers what the
// API adds around the request.
const fixedTokens = Buffer.byteLength(instructions) + Buffer.byteLength(JSON.stringify(format)) + 1000;

async function boundedJSON(request) {
  if (Number(request.headers.get('content-length')) > LIMITS.bodyBytes || !request.body) return null;
  const reader = request.body.getReader(), chunks = []; let count = 0;
  while (true) {
    const part = await reader.read();
    if (part.done) break;
    count += part.value.length;
    if (count > LIMITS.bodyBytes) { await reader.cancel(); return null; }
    chunks.push(part.value);
  }
  try { return JSON.parse(Buffer.concat(chunks).toString()); } catch { return null; }
}
async function budget(env, operation, value) {
  const response = await env.NOVA_BUDGET.get(env.NOVA_BUDGET.idFromName('all')).fetch('https://budget.internal/' + operation, { method: 'POST', body: JSON.stringify(value) });
  if (!response.ok) throw new Error('Budget unavailable');
  return response.json();
}

async function ask(env, content) {
  // No retries: each paid attempt needs its own reserved amount.
  const client = new Anthropic({ apiKey: env.ANTHROPIC_API_KEY, maxRetries: 0, timeout: 10000 });
  try {
    const message = await client.messages.create({
      model: MODEL.id, max_tokens: LIMITS.outputTokens, system: instructions,
      output_config: { effort: 'low', format },
      messages: [{ role: 'user', content }],
    });
    const text = message.stop_reason === 'end_turn' ? message.content.find(block => block.type === 'text')?.text : undefined;
    return { nanos: actualNanos(message.usage), text };
  } catch (error) {
    // A rejected or overloaded request isn't charged. After a timeout, a dropped
    // connection or a gateway error we can't know, so the hold stays.
    const refused = error instanceof Anthropic.APIError && (error.status >= 400 && error.status < 500 || error.status === 529);
    return { nanos: refused ? 0 : null };
  }
}

export default {
  async fetch(request, env) {
    const path = new URL(request.url).pathname;
    const limits = limitsFromEnv(env);
    const ready = Boolean(limits && env.ANTHROPIC_API_KEY && env.NOVA_BUDGET && env.FIREBASE_PROJECT_ID && env.FIREBASE_API_KEY);
    if (request.method === 'GET' && path === '/health') return json({ service: 'Groo Money Nova', ready });
    if (request.method !== 'POST' || path !== '/v1/interpret') return json({ error: 'Not found' }, 404);
    if (!ready) return unavailable('off', 503);
    try {
      const authorization = request.headers.get('authorization') ?? '';
      if (!authorization.startsWith('Bearer ')) throw new AuthError();
      const owner = await verifyFirebase(authorization.slice(7), env);
      const input = requestSchema.safeParse(await boundedJSON(request));
      if (!input.success) return unavailable('invalid', 400);
      const { consent, ...shared } = input.data;
      const now = Date.now();
      if (Math.abs(Date.parse(shared.today) - now) > 2 * 86400000) return unavailable('invalid', 400);
      const content = JSON.stringify(shared);
      const network = createHash('sha256').update(request.headers.get('CF-Connecting-IP') ?? 'unknown').digest('hex');
      const hold = await budget(env, 'reserve', { owner, network, limits, now, nanos: worstCaseNanos(fixedTokens + Buffer.byteLength(content), LIMITS.outputTokens) });
      if (!hold.allowed) return unavailable(hold.reason, 429);
      const result = await ask(env, content);
      if (result.nanos !== null) await budget(env, 'settle', { id: hold.id, nanos: result.nanos });
      let plan = null;
      try { plan = result.text ? checkedPlan(JSON.parse(result.text), shared) : null; } catch { /* Not JSON: no plan. */ }
      return plan ? json({ plan, remainingToday: hold.remainingToday }) : unavailable('no_answer', 502);
    } catch (error) {
      return error instanceof AuthError ? unavailable('sign_in', 401) : unavailable('error', 503);
    }
  },
};
