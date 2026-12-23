// A made-up AI server and a pretend AI app, for trying AI Connections on this Mac.
// Nothing here reaches Firebase, Cloudflare, Claude or ChatGPT, and nothing is kept
// after it stops. See docs/test-accounts.md.
//
//   node local-ai-server.mjs /path/to/new/folder/for/the/certificate
import https from 'node:https';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { createHash, randomBytes } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync } from 'node:fs';
import { build } from 'esbuild';
import { Miniflare, convertV4MiniflareOptions, Response as WorkerResponse, Log, LogLevel } from 'miniflare';
import { authEnv, jwt, authReply } from './test-auth-helper.mjs';

const folder = process.argv[2];
if (!folder) throw new Error('Name a folder for the local certificate.');
mkdirSync(folder, { recursive: true });
const certFile = path.join(folder, 'localhost.pem'), keyFile = path.join(folder, 'localhost-key.pem');
if (!existsSync(certFile)) execFileSync('openssl', ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '30', '-subj', '/CN=localhost', '-addext', 'subjectAltName=DNS:localhost', '-keyout', keyFile, '-out', certFile], { stdio: 'ignore' });
const tls = { cert: readFileSync(certFile), key: readFileSync(keyFile) };
const base = 'https://localhost:8799', assistant = 'https://localhost:8798';
const clients = { claude: 'https://claude.ai/oauth/local-test-client', chatgpt: 'https://chatgpt.com/oauth/local-test-client' };

const bundled = await build({ entryPoints: [path.resolve(import.meta.dirname, 'assistant-worker.mjs')], bundle: true, write: false, format: 'esm', platform: 'browser', target: 'es2022', conditions: ['workerd', 'worker', 'browser'], external: ['node:*', 'cloudflare:*'], logLevel: 'silent' });
const mf = new Miniflare(convertV4MiniflareOptions({
  name: 'local-ai', modules: [{ type: 'ESModule', path: path.resolve(import.meta.dirname, 'local-ai-bundle.mjs'), contents: bundled.outputFiles[0].text }],
  compatibilityDate: '2026-10-01', compatibilityFlags: ['nodejs_compat', 'global_fetch_strictly_public'], cf: false, telemetry: { enabled: false }, log: new Log(LogLevel.ERROR),
  bindings: { ...authEnv, TENDER_AI_PUBLIC_URL: base, AI_ENCRYPTION_KEY: randomBytes(32).toString('base64') }, kvNamespaces: ['OAUTH_KV'],
  durableObjects: { AI_LEDGER: { className: 'AssistantLedgerVault', useSQLite: true }, AI_AUTH: { className: 'AssistantAuthorization', useSQLite: true } },
  outboundService: async request => {
    const provider = Object.keys(clients).find(name => clients[name] === request.url);
    if (provider) return WorkerResponse.json({ client_id: request.url, client_name: provider === 'claude' ? 'Claude' : 'ChatGPT', redirect_uris: [assistant + '/callback'], token_endpoint_auth_method: 'none', grant_types: ['authorization_code', 'refresh_token'], response_types: ['code'] });
    let reply = authReply(request);
    if (new URL(request.url).hostname === 'identitytoolkit.googleapis.com') {
      const input = await request.clone().json();
      reply = authReply(request, { localId: JSON.parse(Buffer.from(input.idToken.split('.')[1], 'base64url')).sub });
    }
    if (!reply) return new WorkerResponse('Blocked: local tests never use the internet.', { status: 502 });
    return new WorkerResponse(JSON.stringify(reply.body), { status: reply.status ?? 200, headers: reply.headers });
  },
}));

async function readBody(req) { const parts = []; for await (const part of req) parts.push(part); return Buffer.concat(parts); }
async function worker(route, init = {}) { return mf.dispatchFetch(base + route, { redirect: 'manual', ...init }); }

https.createServer(tls, async (req, res) => {
  try {
    const headers = { ...req.headers }; delete headers.host; delete headers['content-length']; delete headers.connection;
    // The simulator's made-up sign-in stands for a verified one on this Mac only.
    const person = /^Bearer made-up-token-for-the-simulator-only\.(.+)$/.exec(headers.authorization ?? '')?.[1];
    if (person) headers.authorization = 'Bearer ' + jwt(person);
    const body = ['GET', 'HEAD'].includes(req.method) ? undefined : await readBody(req);
    const answer = await worker(req.url, { method: req.method, headers, body });
    console.log(req.method, req.url.split('?')[0].replace(/[a-f0-9]{64}/, '<code>'), answer.status);
    for (const [name, value] of answer.headers) if (name !== 'set-cookie') res.setHeader(name, value);
    const cookies = answer.headers.getSetCookie(); if (cookies.length) res.setHeader('set-cookie', cookies);
    res.writeHead(answer.status); res.end(Buffer.from(await answer.arrayBuffer()));
  } catch (error) { console.error(error); res.writeHead(500); res.end(); }
}).listen(8799, 'localhost');

// Plays the part of Claude or ChatGPT: starts the sign-in, finishes it, then reads the budget.
const started = new Map();
const page = text => `<!doctype html><meta name="viewport" content="width=device-width,initial-scale=1"><body style="font:20px system-ui;margin:15vh auto;max-width:420px;padding:24px">${text}`;
https.createServer(tls, async (req, res) => {
  const url = new URL(req.url, assistant);
  res.setHeader('Content-Type', 'text/html; charset=utf-8');
  try {
    if (url.pathname === '/callback') {
      const attempt = started.get(url.searchParams.get('state'));
      if (!attempt || !url.searchParams.get('code')) return res.end(page('<h1>Not connected</h1>'));
      const form = new URLSearchParams({ grant_type: 'authorization_code', code: url.searchParams.get('code'), client_id: attempt.client, redirect_uri: assistant + '/callback', code_verifier: attempt.verifier, resource: base + '/mcp' });
      const token = await (await worker('/oauth/token', { method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body: form.toString() })).json();
      const call = async (method, params) => (await (await worker('/mcp', { method: 'POST', headers: { Authorization: 'Bearer ' + token.access_token, 'Content-Type': 'application/json', Accept: 'application/json, text/event-stream' }, body: JSON.stringify({ jsonrpc: '2.0', id: 1, method, params }) })).json()).result;
      const tools = (await call('tools/list', {})).tools.length, budget = (await call('tools/call', { name: 'tender_context', arguments: {} })).structuredContent;
      console.log('CONNECTED', attempt.provider, tools, 'tools; accounts:', budget.accounts.map(a => a.name).join(', '));
      return res.end(page(`<h1>Pretend ${attempt.provider} is connected</h1><p>${tools} tools. It can see: ${budget.accounts.map(a => a.name).join(', ')}</p>`));
    }
    const provider = url.pathname.slice(1);
    if (!clients[provider]) return res.end(page('<h1>Pretend AI app</h1><p><a href="/claude">Connect as Claude</a></p><p><a href="/chatgpt">Connect as ChatGPT</a></p>'));
    const verifier = randomBytes(32).toString('base64url'), state = randomBytes(12).toString('hex');
    started.set(state, { provider, verifier, client: clients[provider] });
    const query = new URLSearchParams({ client_id: clients[provider], redirect_uri: assistant + '/callback', response_type: 'code', scope: 'ledger.read ledger.write', resource: base + '/mcp', state, code_challenge: createHash('sha256').update(verifier).digest('base64url'), code_challenge_method: 'S256' });
    res.writeHead(302, { Location: base + '/authorize?' + query }); res.end();
  } catch (error) { console.error(error); res.end(page('<h1>Something went wrong</h1>')); }
}).listen(8798, 'localhost', () => console.log('Ready. Pretend AI app: ' + assistant));
