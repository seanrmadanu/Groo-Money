import { createHash } from 'node:crypto';
import { createFirebaseVerifier, AuthError } from './firebase-auth.mjs';
import { limitsFromEnv } from './nova-budget.mjs';
import { ask, mostNanos } from './nova-model.mjs';
import { LIMITS, requestSchema, checkedPlan, needsCare, carePlan } from './nova-plan.mjs';
export { NovaBudget } from './nova-budget.mjs';

const verifyFirebase = createFirebaseVerifier();
const json = (body, status = 200) => Response.json(body, { status, headers: { 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff' } });
// The app treats every one of these as "use the free Nova".
const unavailable = (reason, status) => json({ unavailable: reason }, status);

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
      if (needsCare(shared.question)) return json({ plan: carePlan() });
      const content = JSON.stringify(shared);
      const network = createHash('sha256').update(request.headers.get('CF-Connecting-IP') ?? 'unknown').digest('hex');
      const hold = await budget(env, 'reserve', { owner, network, limits, now, nanos: mostNanos(content) });
      if (!hold.allowed) return unavailable(hold.reason, 429);
      const result = await ask(env.ANTHROPIC_API_KEY, content);
      if (result.nanos !== null) await budget(env, 'settle', { id: hold.id, nanos: result.nanos });
      let plan = null;
      try { plan = result.text ? checkedPlan(JSON.parse(result.text), shared) : null; } catch { /* Not JSON: no plan. */ }
      return plan ? json({ plan, remainingToday: hold.remainingToday }) : unavailable('no_answer', 502);
    } catch (error) {
      return error instanceof AuthError ? unavailable('sign_in', 401) : unavailable('error', 503);
    }
  },
};
