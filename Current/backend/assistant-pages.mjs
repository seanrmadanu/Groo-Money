import { picture } from './assistant-pictures.mjs';

export const appName = 'Groo Money';
const testPrompt = `Add eggs to my ${appName} grocery list for today.`;
const headers = nonce => ({ 'Content-Type': 'text/html; charset=utf-8', 'Referrer-Policy': 'no-referrer', 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff',
  'Content-Security-Policy': `default-src 'none'; img-src data:; style-src 'nonce-${nonce}'; script-src 'nonce-${nonce}'; connect-src 'self'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'` });
export const pageHeaders = headers;
const escape = value => String(value).replace(/[&<>"']/g, c => `&#${c.charCodeAt(0)};`);

// Letters and numbers that are hard to mix up when read off a screen.
export const codeLetters = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
/** The 6 characters someone reads off their iPhone and types on the page below. */
export function newConnectionCode(random) {
  let code = '';
  while (code.length < 6) for (const byte of random(12)) if (byte < 248 && code.length < 6) code += codeLetters[byte % 31];
  return code;
}
/** What was typed, without the dash or spaces. Null when it can't be a code. */
export function readConnectionCode(text) {
  const code = String(text ?? '').toUpperCase().replace(/[\s–-]/g, '');
  return new RegExp(`^[${codeLetters}]{6}$`).test(code) ? code : null;
}

const style = `:root{color-scheme:light dark;--paper:#e9eee5;--card:#f8faf5;--ink:#12241b;--muted:#4f6156;--rule:#dbe3d7;--action:#24523c;--on:#f4f8f1;--quiet:#dfe7db;--alert:#9a3b1f}
@media(prefers-color-scheme:dark){:root{--paper:#0b120f;--card:#142019;--ink:#eef4ea;--muted:#a3b5a5;--rule:#26382e;--action:#a9c9a4;--on:#0f1d16;--quiet:#1f2f26;--alert:#f0a98c}}
*{box-sizing:border-box}body{font:17px/1.45 -apple-system,system-ui,sans-serif;background:var(--paper);color:var(--ink);margin:0;padding:max(24px,6vh) 16px 40px}main{max-width:460px;margin:auto;background:var(--card);border-radius:26px;padding:28px}
h1{font-size:26px;line-height:1.2;margin:0 0 10px}h2{font-size:19px;margin:28px 0 6px}p{margin:0 0 14px}.muted,small,summary{color:var(--muted);font-size:15px}
.main,.copy,.quiet{display:block;width:100%;border:0;border-radius:18px;padding:15px 18px;font:600 17px/1.3 -apple-system,system-ui,sans-serif;text-align:center;text-decoration:none;cursor:pointer}.main{background:var(--action);color:var(--on)}.quiet{background:none;color:var(--muted);font-weight:400;padding:10px}
form.code input{text-align:center;font:600 30px/1.2 ui-monospace,Menlo,monospace;letter-spacing:.12em;text-transform:uppercase;padding:14px;border-radius:16px}form.code label{font-weight:600;font-size:17px}.problem{min-height:22px;margin:6px 0;color:var(--alert);font-size:15px;text-align:center}.code small{display:block;margin:10px 0 0;text-align:center}
.status{border-top:1px solid var(--rule);margin:22px 0 0;padding:16px 0 0;text-align:center}.warn{background:var(--quiet);border-radius:16px;padding:14px}details{margin:14px 0 0}
ol{list-style:none;counter-reset:step;margin:18px 0;padding:0}li{counter-increment:step;position:relative;padding:0 0 20px 44px}li:before{content:counter(step);position:absolute;left:0;top:-2px;width:30px;height:30px;border-radius:50%;background:var(--quiet);font-weight:600;text-align:center;line-height:30px}
.row{display:flex;gap:10px;align-items:center;background:var(--quiet);border-radius:14px;padding:10px 10px 10px 14px;margin:8px 0 0}.row span{flex:1;min-width:0;overflow-wrap:anywhere;font-size:15px}.copy{width:auto;background:var(--card);color:var(--ink);padding:9px 14px;font-size:15px;border-radius:12px}
.picture{display:block;width:100%;height:auto;margin:10px 0 0;font-family:-apple-system,system-ui,sans-serif}
label{display:block;margin:0 0 12px;font-size:15px}input:not([type=hidden]){display:block;width:100%;margin-top:4px;padding:12px;border:1px solid var(--rule);border-radius:12px;background:var(--paper);color:var(--ink);font:inherit}h1+h2{margin-top:18px}a{color:var(--action)}
.phone{display:none}@media(pointer:coarse){.phone{display:block}.computer{display:none}}`;
export const shell = (title, nonce, content) => `<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${escape(title)}</title><style nonce="${nonce}">${style}</style><main>${content}</main></html>`;

/** The page Claude or ChatGPT opens. On a computer, the person types the code their own app shows. On the iPhone, they say yes in the app. */
export function consentPage({ details, provider, id, proof, handle, nonce, review = false }) {
  const native = 'tender://ai-connect?request=' + id;
  const known = provider !== 'assistant', name = known ? { chatgpt: 'ChatGPT', claude: 'Claude' }[provider] : details.clientName;
  const typed = place => `<form class="code"><label for="code-${place}">Type the code from your iPhone</label><input id="code-${place}" name="code" placeholder="ABC-234" maxlength="12" autocomplete="off" autocapitalize="characters" autocorrect="off" spellcheck="false" required${place === 'computer' ? ' autofocus' : ''}><p class="problem" role="alert"></p><button class="main">Connect</button><small>Use only a code from your own ${appName}.</small></form>`;
  const args = JSON.stringify({ id, proof, handle }).replace(/</g, '\\u003c');
  return shell('Connect ' + appName, nonce, `<h1>Connect ${escape(name)} to ${appName}</h1>
  ${known ? '' : `<p class="warn">We can’t confirm who made this app. It calls itself <strong>${escape(name)}</strong> and will return you to <strong>${escape(details.redirectHost)}</strong>. Continue only if you just started this yourself.</p>`}
  <div class="phone"><p>One more step. Open ${appName} and tap <strong>Allow</strong>, then come back here.</p>
  <a class="main" href="${native}">Open ${appName}</a>
  <details><summary>${appName} is on a different phone</summary><p class="muted">On that phone, open Settings, then AI Connections, then Get My Code.</p>${typed('phone')}</details></div>
  <div class="computer">${typed('computer')}
  <ol><li><strong>On your iPhone, find Get My Code.</strong>${picture('find')}</li>
  <li><strong>Type that code above.</strong>${picture('code')}</li></ol></div>
  <p class="status" id="status" role="status">Waiting for you…</p>
  <button class="quiet phone" id="continue">I tapped Allow and nothing happened</button>
  <form action="/oauth/deny" method="post"><input type="hidden" name="handle" value="${escape(handle)}"><button class="quiet">Cancel</button></form>
  ${review ? `<details><summary>App reviewer? Sign in here</summary><p class="muted">Only for the reviewer account that came with our submission. Everyone else uses the iPhone app.</p><form id="review"><label>Email<input name="email" type="email" autocomplete="off" required></label><label>Password<input name="password" type="password" autocomplete="off" required></label><button class="main">Allow as reviewer</button></form></details>` : ''}
  <details><summary>Details</summary><p class="muted">Asking to ${details.scope.includes('ledger.write') ? 'see and update' : 'see'} your budget. Returns to ${escape(details.redirectHost)}.${details.clientDomain ? ` Verified as ${escape(details.clientDomain)}.` : ''} This page works for 10 minutes.</p></details>
  <script nonce="${nonce}">const args=${args};let busy=false;const say=text=>document.getElementById('status').textContent=text;
  async function poll(asked){if(busy)return;busy=true;try{const r=await fetch('/oauth/poll',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(args)});const d=await r.json();if(d.redirectTo){say('Allowed. Finishing…');clearInterval(timer);location.replace(d.redirectTo);return}if(!r.ok){say(d.error||'Please start again from the AI app.');clearInterval(timer)}else if(asked===true)say('Not allowed yet. Open ${appName} and tap Allow.')}catch{say('No connection. Trying again…')}finally{busy=false}}
for(const form of document.querySelectorAll('.code')){const button=form.querySelector('button'),problem=text=>form.querySelector('.problem').textContent=text;form.onsubmit=async event=>{event.preventDefault();button.disabled=true;problem('');say('Checking…');try{const r=await fetch('/oauth/code',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({...args,code:form.elements.code.value})});const d=await r.json();if(!r.ok){say('Waiting for you…');problem(d.error||'Try again.');form.elements.code.select();return}say(d.status==='approve'?'Now tap Allow on your iPhone.':'Allowed. Finishing…');poll()}catch{say('Waiting for you…');problem('No connection. Try again.')}finally{button.disabled=false}}}
  document.getElementById('continue').onclick=()=>poll(true);document.addEventListener('visibilitychange',()=>{if(!document.hidden)poll()});const timer=setInterval(poll,2500);${review ? `document.getElementById('review').onsubmit=async event=>{event.preventDefault();const form=new FormData(event.target);say('Checking…');try{const r=await fetch('/oauth/review',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({...args,email:form.get('email'),password:form.get('password')})});const d=await r.json();if(!r.ok){say(d.error||'Try again.');return}poll()}catch{say('No connection. Try again.')}}` : ''}</script>`);
}

export const claudeLink = base => 'https://claude.ai/customize/connectors?' + new URLSearchParams({ modal: 'add-custom-connector', connectorName: appName, connectorUrl: base + '/mcp' }).toString().replace(/\+/g, '%20');
/** Public help page. It holds no account information and needs no sign-in. */
export function setupPage(base, provider, nonce) {
  const copy = (label, value) => `<div class="row"><span>${escape(value)}</span><button class="copy" data-copy="${escape(value)}" aria-label="Copy ${label}">Copy</button></div>`;
  const stuck = lines => `<details><summary>Stuck?</summary>${lines.map(text => `<p class="muted">${text}</p>`).join('')}</details>`;
  const test = `<li><strong>Test it.</strong> Paste this in a new chat.${copy('test message', testPrompt)}${picture('test-' + (provider === 'chatgpt' ? 'chatgpt' : 'claude'))}</li></ol>`;
  const chatgpt = `<h1>Add ${appName} to ChatGPT</h1><p>Once, on a computer, with your iPhone nearby.</p><ol>
  <li><a class="main" href="https://chatgpt.com/plugins" target="_blank" rel="noopener">Open ChatGPT Plugins</a></li>
  <li><strong>Click Add, then Add custom MCP server.</strong> Add may show as +.${picture('chatgpt-add')}</li>
  <li><strong>Fill in the form.</strong> Copy these two.${copy('name', appName)}${copy('server address', base + '/mcp')}${picture('chatgpt-form')}</li>
  <li><strong>Tick the box and click Create as a plugin.</strong>${picture('create')}</li>
  <li><strong>Click Continue</strong> each time you see it.${picture('continue')}</li>
  <li><strong>On your iPhone, get your code.</strong>${picture('find')}</li>
  <li><strong>Type it on the page</strong> and click Connect.${picture('code')}</li>
  <li><strong>Install it, then type @</strong> in a new chat.${picture('install')}</li>
  ${test}${stuck(['No Add custom MCP server? Your ChatGPT plan or workspace doesn’t allow it.', `ChatGPT warns you about the form because it hasn’t reviewed ${appName}.`, `No page asking for a code? Choose Connect or Sign in next to ${appName} in ChatGPT.`, `Your code is in ${appName} under Settings, then AI Connections, then Get My Code. It works once, for 10 minutes.`])}`;
  const claude = `<h1>Add ${appName} to Claude</h1><p>The form is already filled in for you.</p><ol>
  <li><a class="main" href="${escape(claudeLink(base))}" target="_blank" rel="noopener">Open Claude</a></li>
  <li><strong>Click Add, then Connect.</strong>${picture('claude')}</li>
  <li><strong>Click Continue</strong> each time you see it.${picture('continue')}</li>
  <li><strong>On your iPhone, get your code.</strong>${picture('find')}</li>
  <li><strong>Type it on the page</strong> and click Connect.${picture('code')}</li>
  ${test}${stuck([`Claude can’t see your budget? In a chat, click +, then Connectors, and turn on ${appName}.`, `Your code is in ${appName} under Settings, then AI Connections, then Get My Code. It works once, for 10 minutes.`])}
  <details><summary>The form was empty</summary>${copy('name', appName)}${copy('server address', base + '/mcp')}</details>`;
  const other = provider === 'chatgpt' ? '<a href="/connect/claude" class="quiet">Using Claude instead?</a>' : '<a href="/connect/chatgpt" class="quiet">Using ChatGPT instead?</a>';
  return shell(`Add ${appName}`, nonce, (provider === 'chatgpt' ? chatgpt : claude) + other + `<script nonce="${nonce}">for(const b of document.querySelectorAll('[data-copy]'))b.onclick=async()=>{try{await navigator.clipboard.writeText(b.dataset.copy);b.textContent='Copied'}catch{getSelection().selectAllChildren(b.previousElementSibling)}}</script>`);
}
