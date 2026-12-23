import OAuthProvider, { AuthorizationError } from '@cloudflare/workers-oauth-provider';
import { randomBytes, createHash } from 'node:crypto';
import { createFirebaseVerifier, AuthError } from './firebase-auth.mjs';
import { encryptedLedgerStorage } from './assistant-storage.mjs';
import { newCloudState, publishLedger, applyAssistantChange, assistantContext, findPurchases, readAppSection, wipeCloudBankRecords, LedgerFault } from './assistant-ledger.mjs';
import { handleMcp } from './assistant-mcp.mjs';
import { publicPage } from './assistant-public-pages.mjs';
import { appName, consentPage, setupPage, pageHeaders, newConnectionCode, readConnectionCode } from './assistant-pages.mjs';

const verifyFirebase = createFirebaseVerifier();
const scopes = ['ledger.read', 'ledger.write'];
const authorizationScopes = [...scopes, 'offline_access'];
const json = (body, status = 200) => Response.json(body, { status, headers: { 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff' } });
const ticketPattern = /^[a-f0-9]{64}$/;
const ownerPattern = /^[a-f0-9]{64}$/;
const names = { chatgpt: 'ChatGPT', claude: 'Claude' };
const codeLife = 600000;
const digest = value => createHash('sha256').update(value).digest('hex');
async function boundedRequest(request, limit) {
  if (!request.body) return request;
  if (Number(request.headers.get('content-length')) > limit) throw new LedgerFault('Request is too large.', 413);
  const reader = request.body.getReader(), chunks = []; let count = 0;
  while (true) { const part = await reader.read(); if (part.done) break; count += part.value.length; if (count > limit) { await reader.cancel(); throw new LedgerFault('Request is too large.', 413); } chunks.push(part.value); }
  return new Request(request, { body: Buffer.concat(chunks) });
}
async function body(request, limit = 9_000_000) {
  if (Number(request.headers.get('content-length')) > limit) throw new LedgerFault('Request is too large.', 413);
  if (!request.body) return {};
  const reader = request.body.getReader(), chunks = []; let count = 0;
  while (true) { const part = await reader.read(); if (part.done) break; count += part.value.length; if (count > limit) { await reader.cancel(); throw new LedgerFault('Request is too large.', 413); } chunks.push(part.value); }
  try { return JSON.parse(Buffer.concat(chunks).toString()); } catch { throw new LedgerFault('Invalid JSON.'); }
}
async function ledgerCall(env, owner, operation, value = {}) {
  return env.AI_LEDGER.get(env.AI_LEDGER.idFromName(owner)).fetch('https://ledger.internal/' + operation, { method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Tender-Verified-Owner': owner }, body: JSON.stringify(value) });
}
async function ticketCall(env, id, operation, value = {}) {
  return env.AI_AUTH.get(env.AI_AUTH.idFromName(id)).fetch('https://approval.internal/' + operation, { method: 'POST', body: JSON.stringify(value) });
}
export class AssistantLedgerVault {
  constructor(ctx, env) { this.ctx = ctx; this.env = env; }
  async fetch(request) {
    return this.ctx.blockConcurrencyWhile(async () => {
      const owner = request.headers.get('X-Tender-Verified-Owner');
      if (!ownerPattern.test(owner ?? '')) return json({ error: 'Authentication required.' }, 401);
      try {
        const storage = encryptedLedgerStorage(this.ctx.storage, this.env.AI_ENCRYPTION_KEY, owner);
        const state = await storage.load() ?? newCloudState(owner);
        if (state.owner !== owner) return json({ error: 'Account mismatch.' }, 403);
        const data = await body(request), route = new URL(request.url).pathname;
        const result = () => ({ revision: state.revision, epoch: state.epoch, connected: state.connected, ledger: state.ledger, events: state.events });
        if (route === '/snapshot') return json(result());
        if (route === '/connections') return json({ connections: state.connected ? Object.entries(state.connections ?? {}).filter(([, c]) => !c.revoked && c.expires > Date.now()).map(([id, c]) => ({ id, provider: c.provider, expires: c.expires, finished: c.finished ?? null })) : [] });
        if (route === '/grant') {
          if (!state.connected || !ticketPattern.test(data.connectionID ?? '') || !['chatgpt', 'claude', 'assistant'].includes(data.provider)) return json({ error: 'Cloud connection is unavailable.' }, 403);
          state.connections ??= {}; state.connections[data.connectionID] ??= { provider: data.provider, expires: Date.now() + 30 * 86400000, revoked: false };
          await storage.save(state); return json({ epoch: state.epoch });
        }
        if (route === '/finish') {
          const connection = state.connections?.[data.connectionID];
          if (connection) { connection.finished = Date.now(); await storage.save(state); }
          return json({ finished: Boolean(connection) });
        }
        if (route === '/revoke') {
          if (state.connections?.[data.connectionID]) state.connections[data.connectionID].revoked = true;
          await storage.save(state); return json({ disconnected: true });
        }
        if (route === '/publish') { publishLedger(state, data); await storage.save(state); return json(result()); }
        if (route === '/wipe-bank') { wipeCloudBankRecords(state); await storage.save(state); return json(result()); }
        if (route === '/disconnect' || route === '/erase') {
          state.connected = false; state.epoch++; state.revision++;
          state.connections = {};
          if (route === '/erase') { state.ledger = null; state.events = []; state.requests = {}; }
          await storage.save(state); return json(result());
        }
        const connection = state.connections?.[data.connectionID];
        if (!state.connected || data.epoch !== state.epoch || !connection || connection.revoked || connection.provider !== data.source || connection.expires <= Date.now()) return json({ error: 'This connection was disconnected or expired. Reconnect in Groo Money.' }, 403);
        if (route === '/context') return json(assistantContext(state, new Date(), data.query?.month));
        if (route === '/find') return json(findPurchases(state, data.query));
        if (route === '/app') return json(readAppSection(state, data.query));
        if (route === '/change') { const response = applyAssistantChange(state, data.command, data.source); await storage.save(state); return json(response); }
        return json({ error: 'Unknown ledger operation.' }, 404);
      } catch (error) {
        if (this.env.AI_TEST_DIAGNOSTICS === 'synthetic-only' && !(error instanceof LedgerFault)) throw error;
        return json({ error: error instanceof LedgerFault ? error.message : 'Cloud ledger is unavailable. Saved information is preserved.' }, error instanceof LedgerFault ? error.status : 503);
      }
    });
  }
}
export class AssistantAuthorization {
  constructor(ctx) { this.ctx = ctx; }
  async fetch(request) {
    return this.ctx.blockConcurrencyWhile(async () => {
      const data = await body(request, 32000), route = new URL(request.url).pathname;
      if (route === '/limit') {
        const hour = Math.floor(Date.now() / 3600000), current = await this.ctx.storage.get('limit');
        const count = current?.hour === hour ? current.count : 0;
        if (count >= (data.max ?? 100)) return json({ error: 'Try connecting later.' }, 429);
        await this.ctx.storage.put('limit', { hour, count: count + 1 }); await this.ctx.storage.setAlarm(Date.now() + 3600000); return json({ ok: true });
      }
      // A code from someone's iPhone. It stands for that account until it is used once, replaced or expired.
      if (route === '/offer') {
        const current = await this.ctx.storage.get('offer');
        if (current && current.expires > Date.now()) return json({ error: 'Code is in use.' }, 409);
        await this.ctx.storage.put('offer', { ...data, status: 'waiting' }); await this.ctx.storage.setAlarm(data.expires); return json({ ok: true });
      }
      if (['/check', '/redeem', '/withdraw'].includes(route)) {
        const offer = await this.ctx.storage.get('offer'), alive = offer && offer.expires > Date.now();
        if (route === '/redeem') {
          if (!alive || offer.status !== 'waiting') return json({ error: 'That code isn’t right, or it has run out. Check it, or get a new one on your iPhone.' }, 404);
          if (data.provider !== 'assistant' && data.provider !== offer.provider) return json({ error: `That code is for ${names[offer.provider]}. On your iPhone, get a code for ${names[data.provider]}.` }, 409);
          // Nobody has confirmed who made an 'assistant', so its request goes back to the iPhone for a yes.
          Object.assign(offer, data.provider === 'assistant' ? { status: 'approve', requestID: data.id } : { status: 'used' });
          await this.ctx.storage.put('offer', offer); return json({ owner: offer.owner, status: offer.status });
        }
        if (!alive || offer.owner !== data.owner) return json({ error: 'This code has run out.' }, 404);
        if (route === '/withdraw') { if (offer.status === 'waiting') await this.ctx.storage.deleteAll(); return json({ ok: true }); }
        return json({ status: offer.status, requestID: offer.requestID ?? null });
      }
      if (route === '/latest') {
        const previous = await this.ctx.storage.get('latest');
        await this.ctx.storage.put('latest', data.code); await this.ctx.storage.setAlarm(Date.now() + codeLife); return json({ previous: previous ?? null });
      }
      if (route === '/create') {
        if (await this.ctx.storage.get('request')) return json({ error: 'Request already exists.' }, 409);
        await this.ctx.storage.put('request', data); await this.ctx.storage.setAlarm(data.expires); return json({ ok: true });
      }
      const saved = await this.ctx.storage.get('request');
      if (!saved || saved.expires < Date.now()) return json({ error: 'Connection request expired. Start again in the AI app.' }, 410);
      if (route === '/describe') return json({ id: saved.id, provider: saved.provider, clientName: saved.details.clientName, clientDomain: saved.details.clientDomain ?? null, redirectHost: saved.details.redirectHost, scopes: saved.scope, expiresAt: new Date(saved.expires).toISOString(), approved: Boolean(saved.owner) });
      if (route === '/approve') {
        if (saved.owner && saved.owner !== data.owner) return json({ error: 'Request was already approved.' }, 409);
        saved.owner = data.owner; saved.epoch = data.epoch; saved.connectionID = data.connectionID;
        await this.ctx.storage.put('request', saved); return json({ approved: true });
      }
      if (route === '/poll' || route === '/take') {
        if (digest(String(data.proof ?? '')) !== saved.proofHash || digest(String(data.handle ?? '')) !== saved.consentHash) return json({ error: 'Invalid browser session.' }, 403);
        if (!saved.owner) return json({ status: 'pending' }, 202);
        if (saved.used) return json({ error: 'Connection request was already used.' }, 410);
        if (route === '/take') { saved.used = true; await this.ctx.storage.put('request', saved); }
        return json({ status: 'approved', owner: saved.owner, epoch: saved.epoch, provider: saved.provider, connectionID: saved.connectionID, scope: saved.scope });
      }
      return json({ error: 'Unknown authorization operation.' }, 404);
    });
  }
  async alarm() { await this.ctx.storage.deleteAll(); }
}
function providerFor(request) {
  // Never trust a registered client's self-asserted name or a tool argument.
  // DCR clients can claim somebody else's redirect address. Brand attribution
  // requires a provider-hosted Client ID Metadata Document validated by OAuth.
  let identity;
  try { identity = new URL(request.clientId); } catch { return 'assistant'; }
  if (identity.protocol !== 'https:') return 'assistant';
  const host = identity.hostname;
  if (['chatgpt.com', 'chat.openai.com'].includes(host)) return 'chatgpt';
  if (host === 'claude.ai') return 'claude';
  return 'assistant';
}
/** Says yes to a waiting request for this account. */
async function approveRequest(env, owner, id) {
  const snapshot = await (await ledgerCall(env, owner, 'snapshot')).json();
  if (!snapshot.connected) return json({ error: 'Turn on sharing in Groo Money first.' }, 409);
  const info = await ticketCall(env, id, 'describe');
  if (!info.ok) return info;
  const details = await info.json();
  const granted = await ledgerCall(env, owner, 'grant', { connectionID: id, provider: details.provider });
  if (!granted.ok) return granted;
  return ticketCall(env, id, 'approve', { owner, epoch: snapshot.epoch, connectionID: id });
}
/** Makes the code a signed-in person reads off their iPhone. Asking for one is their yes to this AI. */
async function offerCode(env, owner, provider) {
  if (!names[provider]) return json({ error: 'Choose Claude or ChatGPT.' }, 400);
  const snapshot = await (await ledgerCall(env, owner, 'snapshot')).json();
  if (!snapshot.connected) return json({ error: 'Turn on sharing in Groo Money first.' }, 409);
  const limited = await ticketCall(env, 'code-offers-' + owner, 'limit', { max: 20 });
  if (!limited.ok) return json({ error: 'That’s a lot of codes. Wait an hour, then try again.' }, 429);
  const expires = Date.now() + codeLife;
  for (let attempt = 0; attempt < 4; attempt++) {
    const code = newConnectionCode(randomBytes);
    if (!(await ticketCall(env, 'code-' + code, 'offer', { owner, provider, expires })).ok) continue;
    // Only the newest code works, so getting a new one also ends a code somebody else saw.
    const { previous } = await (await ticketCall(env, 'code-latest-' + owner, 'latest', { code })).json();
    if (previous) await ticketCall(env, 'code-' + previous, 'withdraw', { owner });
    return json({ code, expiresAt: new Date(expires).toISOString() });
  }
  return json({ error: 'Try again.' }, 503);
}
/** The person typed their iPhone's code on the page Claude or ChatGPT opened. */
async function useCode(request, env) {
  const limited = await ticketCall(env, 'code-tries-' + digest(request.headers.get('CF-Connecting-IP') ?? 'unavailable'), 'limit', { max: 60 });
  if (!limited.ok) return json({ error: 'Too many tries. Wait an hour.' }, 429);
  const input = await body(request, 16000), code = readConnectionCode(input.code);
  if (!ticketPattern.test(input.id ?? '')) return json({ error: 'Start again in the AI app.' }, 400);
  if (!code) return json({ error: 'The code has 6 letters and numbers, like ABC-234.' }, 400);
  // The browser has to be the one that started this request.
  const pending = await ticketCall(env, input.id, 'poll', { proof: input.proof, handle: input.handle });
  if (pending.status !== 202) return pending.ok ? json({ status: 'used' }) : pending;
  const tries = await ticketCall(env, 'code-tries-' + input.id, 'limit', { max: 10 });
  if (!tries.ok) return json({ error: 'Too many tries. Start again in the AI app.' }, 429);
  const details = await (await ticketCall(env, input.id, 'describe')).json();
  const redeemed = await ticketCall(env, 'code-' + code, 'redeem', { id: input.id, provider: details.provider });
  if (!redeemed.ok) return redeemed;
  const { owner, status } = await redeemed.json();
  if (status === 'used') { const approved = await approveRequest(env, owner, input.id); if (!approved.ok) return approved; }
  return json({ status });
}
// Claude's and OpenAI's reviewers have no iPhone build, so their made-up accounts can say yes on the web page.
// Everyone else says yes in the app. With REVIEW_OWNERS unset, this doesn't exist.
const reviewOwners = env => String(env.REVIEW_OWNERS ?? '').split(',').map(value => value.trim()).filter(value => ownerPattern.test(value));
async function reviewSignIn(request, env) {
  const limited = await ticketCall(env, 'review-tries-' + digest(request.headers.get('CF-Connecting-IP') ?? 'unavailable'), 'limit', { max: 20 });
  if (!limited.ok) return json({ error: 'Too many tries. Wait an hour.' }, 429);
  const input = await body(request, 16000), refused = () => json({ error: 'That isn’t a reviewer sign-in.' }, 403);
  if (!ticketPattern.test(input.id ?? '') || typeof input.email !== 'string' || typeof input.password !== 'string' || input.email.length > 254 || input.password.length > 200) return refused();
  // The browser has to be the one that started this request.
  const pending = await ticketCall(env, input.id, 'poll', { proof: input.proof, handle: input.handle });
  if (pending.status !== 202) return pending.ok ? json({ error: 'This request was already approved.' }, 409) : pending;
  const reply = await fetch(`https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=${encodeURIComponent(env.FIREBASE_API_KEY)}`, {
    method: 'POST', redirect: 'manual', signal: AbortSignal.timeout(10000),
    headers: { 'Content-Type': 'application/json', 'X-Ios-Bundle-Identifier': env.APPLE_BUNDLE_ID ?? 'com.sean.tender' },
    body: JSON.stringify({ email: input.email, password: input.password, returnSecureToken: true }),
  });
  if (!reply.ok) return refused();
  const owner = await verifyFirebase((await reply.json()).idToken, env).catch(() => null);
  if (!reviewOwners(env).includes(owner)) return refused();
  return approveRequest(env, owner, input.id);
}
async function firebaseOwner(request, env) {
  const value = request.headers.get('Authorization') ?? '';
  if (!value.startsWith('Bearer ')) throw new AuthError();
  return verifyFirebase(value.slice(7), env);
}
function makeProvider(base) {
  return new OAuthProvider({
    apiRoute: '/mcp', apiHandler: { fetch: handleMcp }, authorizeEndpoint: '/authorize', tokenEndpoint: '/oauth/token', clientRegistrationEndpoint: '/oauth/register',
    accessTokenTTL: 900, refreshTokenTTL: 86400 * 30, clientRegistrationTTL: 86400 * 30,
    clientIdMetadataDocumentEnabled: true, scopesSupported: authorizationScopes, requiredScopes: scopes,
    resourceMetadata: { resource: base + '/mcp', authorization_servers: [base], resource_name: appName },
    defaultHandler: {
      async fetch(request, env) {
        const url = new URL(request.url), path = url.pathname;
        if (path === '/authorize' && request.method === 'GET') {
          try {
            const parsed = await env.OAUTH_PROVIDER.parseAuthRequest(request);
            if (!parsed.scope.includes('ledger.read') || parsed.scope.some(s => !authorizationScopes.includes(s))) return json({ error: 'Choose ledger.read and optionally ledger.write.' }, 400);
            const details = await env.OAUTH_PROVIDER.describeConsent(parsed), consent = await env.OAUTH_PROVIDER.beginConsent(parsed);
            const id = randomBytes(32).toString('hex'), proof = randomBytes(32).toString('hex'), nonce = randomBytes(24).toString('base64');
            const provider = providerFor(parsed), expires = Date.now() + codeLife;
            await ticketCall(env, id, 'create', { id, proofHash: digest(proof), consentHash: digest(consent.handle), details, provider, scope: parsed.scope, expires });
            const headers = consent.headers;
            for (const [name, value] of Object.entries(pageHeaders(nonce))) headers.set(name, value);
            return new Response(consentPage({ details, provider, id, proof, handle: consent.handle, nonce, review: reviewOwners(env).length > 0 }), { headers });
          } catch (error) { return json({ error: error instanceof AuthorizationError ? error.description : 'Could not verify this connection request. Start again from your AI app.' }, 400); }
        }
        if (request.method === 'GET' && /^\/connect\/(claude|chatgpt)$/.test(path)) {
          const nonce = randomBytes(24).toString('base64');
          return new Response(setupPage(base, path.slice('/connect/'.length), nonce), { headers: pageHeaders(nonce) });
        }
        // OpenAI checks that we own this address by reading back the token it gave us.
        if (request.method === 'GET' && path === '/.well-known/openai-apps-challenge' && env.OPENAI_CHALLENGE) return new Response(env.OPENAI_CHALLENGE, { headers: { 'Content-Type': 'text/plain' } });
        if (request.method === 'GET' && ['/privacy', '/terms', '/support'].includes(path)) {
          const nonce = randomBytes(24).toString('base64'), page = publicPage(path.slice(1), { publisher: env.PUBLISHER_NAME, contact: env.SUPPORT_EMAIL, base, nonce });
          return page ? new Response(page, { headers: pageHeaders(nonce) }) : json({ error: 'This page is not ready yet.' }, 404);
        }
        if (path === '/oauth/code' && request.method === 'POST') {
          if (request.headers.get('Origin') !== base) return json({ error: 'Open the original sign-in page.' }, 403);
          return useCode(request, env);
        }
        if (path === '/oauth/review' && request.method === 'POST' && reviewOwners(env).length) {
          if (request.headers.get('Origin') !== base) return json({ error: 'Open the original sign-in page.' }, 403);
          return reviewSignIn(request, env);
        }
        if (path === '/oauth/poll' && request.method === 'POST') {
          if (request.headers.get('Origin') !== base) return json({ error: 'Open the original sign-in page.' }, 403);
          const input = await body(request, 16000);
          if (!ticketPattern.test(input.id ?? '')) return json({ error: 'Invalid connection code.' }, 400);
          const pending = await ticketCall(env, input.id, 'poll', { proof: input.proof, handle: input.handle });
          if (pending.status !== 200) return pending;
          const value = await pending.json();
          try {
            const consent = await env.OAUTH_PROVIDER.approveConsent(request, input.handle, { scope: value.scope });
            const taken = await ticketCall(env, input.id, 'take', { proof: input.proof, handle: input.handle });
            if (!taken.ok) return taken;
            const { redirectTo } = await env.OAUTH_PROVIDER.completeAuthorization({ request: consent.request, userId: value.owner, scope: value.scope, metadata: { provider: value.provider, epoch: value.epoch, connectionID: value.connectionID }, props: { owner: value.owner, epoch: value.epoch, provider: value.provider, connectionID: value.connectionID } });
            // Only speeds up the phone's "Connected". The connection works without it.
            await ledgerCall(env, value.owner, 'finish', { connectionID: value.connectionID }).catch(() => {});
            consent.headers.set('Content-Type', 'application/json'); consent.headers.set('Cache-Control', 'no-store');
            return new Response(JSON.stringify({ redirectTo }), { headers: consent.headers });
          } catch { return json({ error: 'This sign-in window expired or was already used. Start again.' }, 400); }
        }
        if (path === '/oauth/deny' && request.method === 'POST') {
          if (request.headers.get('Origin') !== base) return json({ error: 'Open the original sign-in page.' }, 403);
          try { const form = await request.formData(); const denied = await env.OAUTH_PROVIDER.denyConsent(request, String(form.get('handle'))); return new Response(null, { status: 302, headers: denied.headers }); }
          catch { return json({ error: 'Connection request expired.' }, 400); }
        }
        if (path.startsWith('/v3/')) {
          let owner;
          try { owner = await firebaseOwner(request, env); } catch (error) { return json({ error: error instanceof AuthError ? 'Sign in again to connect Groo Money.' : 'Account verification is unavailable.' }, error instanceof AuthError ? 401 : 503); }
          if (path === '/v3/ledger' && request.method === 'GET') return ledgerCall(env, owner, 'snapshot');
          if (path === '/v3/ledger' && request.method === 'PUT') return ledgerCall(env, owner, 'publish', await body(request));
          if (path === '/v3/disconnect' && request.method === 'POST') return ledgerCall(env, owner, 'disconnect');
          if (path === '/v3/wipe-bank' && request.method === 'POST') return ledgerCall(env, owner, 'wipe-bank');
          if (path === '/v3/ledger' && request.method === 'DELETE') return ledgerCall(env, owner, 'erase');
          if (path === '/v3/connections' && request.method === 'GET') {
            const grants = await env.OAUTH_PROVIDER.listUserGrants(owner);
            const active = (await (await ledgerCall(env, owner, 'connections')).json()).connections;
            // The grant list can lag a minute or more behind a new connection, so a just-finished one counts without it.
            return json({ connections: active.flatMap(c => {
              const grant = grants.items.find(g => g.metadata?.connectionID === c.id);
              if (!grant && !(c.finished > Date.now() - 300000)) return [];
              return [{ id: grant?.id ?? c.id, provider: c.provider, scopes: grant?.scope ?? scopes, expiresAt: new Date(c.expires).toISOString() }];
            }) });
          }
          if (path.startsWith('/v3/connections/') && request.method === 'DELETE') {
            const id = decodeURIComponent(path.slice('/v3/connections/'.length));
            const grants = await env.OAUTH_PROVIDER.listUserGrants(owner);
            const grant = grants.items.find(g => g.id === id || g.metadata?.connectionID === id);
            const connectionID = grant?.metadata?.connectionID ?? id;
            const active = (await (await ledgerCall(env, owner, 'connections')).json()).connections;
            if (!grant && !active.some(c => c.id === connectionID)) return json({ error: 'Connection not found.' }, 404);
            // The ledger refuses a revoked connection at once, even while its grant is still being listed.
            await ledgerCall(env, owner, 'revoke', { connectionID });
            if (grant) await env.OAUTH_PROVIDER.revokeGrant(grant.id, owner);
            return json({ disconnected: true });
          }
          if (path === '/v3/codes' && request.method === 'POST') return offerCode(env, owner, (await body(request, 16000)).provider);
          if (path.startsWith('/v3/codes/') && request.method === 'GET') {
            const code = readConnectionCode(path.slice('/v3/codes/'.length));
            return code ? ticketCall(env, 'code-' + code, 'check', { owner }) : json({ error: 'This code has run out.' }, 404);
          }
          if (path.startsWith('/v3/authorize/')) {
            const id = path.slice('/v3/authorize/'.length);
            if (!ticketPattern.test(id)) return json({ error: 'Invalid connection code.' }, 400);
            if (request.method === 'GET') return ticketCall(env, id, 'describe');
            if (request.method === 'POST') return approveRequest(env, owner, id);
          }
          return json({ error: 'Unknown account operation.' }, 404);
        }
        return json({ error: 'Authentication required.' }, 401);
      },
    },
  });
}
const providers = new Map();
export default {
  async fetch(request, env, ctx) {
    const configured = Boolean(env.AI_ENCRYPTION_KEY && env.AI_LEDGER && env.AI_AUTH && env.OAUTH_KV && env.FIREBASE_PROJECT_ID && env.FIREBASE_API_KEY && env.TENDER_AI_PUBLIC_URL);
    const path = new URL(request.url).pathname;
    if (path === '/health') return json({ service: 'Tender AI Connections', configured, version: 1 });
    if (!configured) return json({ error: 'AI Connections setup is not complete yet.' }, 503);
    const base = env.TENDER_AI_PUBLIC_URL;
    if (new URL(request.url).origin !== base) return json({ error: 'Use the configured Groo Money connection address.' }, 400);
    if (['/authorize', '/oauth/register', '/oauth/token'].includes(path)) {
      const ip = request.headers.get('CF-Connecting-IP') ?? 'unavailable';
      const limited = await ticketCall(env, 'rate-' + digest(ip), 'limit');
      if (!limited.ok) return limited;
    }
    try {
      if (request.method === 'POST' && !path.startsWith('/v3/')) request = await boundedRequest(request, 64000);
      if (!providers.has(base)) providers.set(base, makeProvider(base));
      return await providers.get(base).fetch(request, env, ctx);
    } catch (error) {
      if (env.AI_TEST_DIAGNOSTICS === 'synthetic-only' && !(error instanceof LedgerFault)) throw error;
      return json({ error: error instanceof LedgerFault ? error.message : 'Groo Money connection is temporarily unavailable. Try again.' }, error instanceof LedgerFault ? error.status : 503);
    }
  },
};
