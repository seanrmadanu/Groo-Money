import qrcode from 'qrcode-generator';

export const appName = 'Groo Money';
const testPrompt = `Add eggs to my ${appName} grocery list for today.`;
const headers = nonce => ({ 'Content-Type': 'text/html; charset=utf-8', 'Referrer-Policy': 'no-referrer', 'Cache-Control': 'no-store', 'X-Content-Type-Options': 'nosniff',
  'Content-Security-Policy': `default-src 'none'; style-src 'nonce-${nonce}'; script-src 'nonce-${nonce}'; connect-src 'self'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'` });
export const pageHeaders = headers;
const escape = value => String(value).replace(/[&<>"']/g, c => `&#${c.charCodeAt(0)};`);

// Letters and numbers that are hard to mix up when read off a screen.
export const codeLetters = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
export const shortCodePattern = new RegExp(`^[${codeLetters}]{8}$`);
export function newShortCode(random) {
  let code = '';
  while (code.length < 8) for (const byte of random(16)) if (byte < 248 && code.length < 8) code += codeLetters[byte % 31];
  return code;
}

function square(text) {
  const qr = qrcode(0, 'M'); qr.addData(text); qr.make();
  const size = qr.getModuleCount(); let path = '';
  for (let y = 0; y < size; y++) for (let x = 0; x < size; x++) if (qr.isDark(y, x)) path += `M${x} ${y}h1v1h-1z`;
  return `<svg class="qr" role="img" aria-label="QR code to scan with your iPhone" viewBox="-3 -3 ${size + 6} ${size + 6}"><rect x="-3" y="-3" width="${size + 6}" height="${size + 6}" fill="#fff"/><path d="${path}" fill="#12241b"/></svg>`;
}
const style = `:root{color-scheme:light dark;--paper:#e9eee5;--card:#f8faf5;--ink:#12241b;--muted:#4f6156;--rule:#dbe3d7;--action:#24523c;--on:#f4f8f1;--quiet:#dfe7db}
@media(prefers-color-scheme:dark){:root{--paper:#0b120f;--card:#142019;--ink:#eef4ea;--muted:#a3b5a5;--rule:#26382e;--action:#a9c9a4;--on:#0f1d16;--quiet:#1f2f26}}
*{box-sizing:border-box}body{font:17px/1.45 -apple-system,system-ui,sans-serif;background:var(--paper);color:var(--ink);margin:0;padding:max(24px,6vh) 16px 40px}main{max-width:460px;margin:auto;background:var(--card);border-radius:26px;padding:28px}
h1{font-size:26px;line-height:1.2;margin:0 0 10px}h2{font-size:19px;margin:28px 0 6px}p{margin:0 0 14px}.muted,small,summary{color:var(--muted);font-size:15px}
.main,.copy,.quiet{display:block;width:100%;border:0;border-radius:18px;padding:15px 18px;font:600 17px/1.3 -apple-system,system-ui,sans-serif;text-align:center;text-decoration:none;cursor:pointer}.main{background:var(--action);color:var(--on)}.quiet{background:none;color:var(--muted);font-weight:400;padding:10px}
.qr{display:block;width:260px;max-width:100%;margin:18px auto;border-radius:16px}.code{display:block;text-align:center;font:600 28px/1.3 ui-monospace,Menlo,monospace;letter-spacing:.08em;background:var(--quiet);border-radius:16px;padding:12px;margin:0 0 14px}
.status{border-top:1px solid var(--rule);margin:22px 0 0;padding:16px 0 0;text-align:center}.warn{background:var(--quiet);border-radius:16px;padding:14px}details{margin:14px 0 0}
ol{list-style:none;counter-reset:step;margin:18px 0;padding:0}li{counter-increment:step;position:relative;padding:0 0 20px 44px}li:before{content:counter(step);position:absolute;left:0;top:-2px;width:30px;height:30px;border-radius:50%;background:var(--quiet);font-weight:600;text-align:center;line-height:30px}
.row{display:flex;gap:10px;align-items:center;background:var(--quiet);border-radius:14px;padding:10px 10px 10px 14px;margin:8px 0 0}.row span{flex:1;min-width:0;overflow-wrap:anywhere;font-size:15px}.copy{width:auto;background:var(--card);color:var(--ink);padding:9px 14px;font-size:15px;border-radius:12px}
.phone{display:none}@media(pointer:coarse){.phone{display:block}.computer{display:none}}`;
const shell = (title, nonce, content) => `<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${escape(title)}</title><style nonce="${nonce}">${style}</style><main>${content}</main></html>`;

/** The page Claude or ChatGPT opens. The person says yes in the app, never here. */
export function consentPage({ details, provider, id, code, proof, handle, nonce }) {
  const native = 'tender://ai-connect?request=' + id, shown = code.slice(0, 4) + '-' + code.slice(4);
  const known = provider !== 'assistant', name = known ? { chatgpt: 'ChatGPT', claude: 'Claude' }[provider] : details.clientName;
  const args = JSON.stringify({ id, proof, handle }).replace(/</g, '\\u003c');
  return shell('Connect ' + appName, nonce, `<h1>Connect ${escape(name)} to ${appName}</h1>
  ${known ? '' : `<p class="warn">We can’t confirm who made this app. It calls itself <strong>${escape(name)}</strong> and will return you to <strong>${escape(details.redirectHost)}</strong>. Continue only if you just started this yourself.</p>`}
  <div class="phone"><p>One more step. Open ${appName} and tap <strong>Allow</strong>, then come back here.</p>
  <a class="main" href="${native}">Open ${appName}</a>
  <details><summary>${appName} is on a different phone</summary><p class="muted">On that phone, open Settings, then AI Connections, then Enter a Code Instead.</p><span class="code">${shown}</span></details></div>
  <div class="computer"><p><strong>Scan this QR code with your iPhone.</strong></p>${square(native)}
  <ol><li>Open ${appName} on your iPhone. Go to <strong>Settings</strong>, then <strong>AI Connections</strong>, then <strong>Scan QR Code</strong>.<br><small>Your iPhone’s Camera app works too. Tap the link it shows.</small></li>
  <li>Point your iPhone at the code above.</li><li>Check the details and tap <strong>Allow</strong>. This page finishes by itself.</li></ol>
  <details><summary>Can’t scan? Use a code instead</summary><p class="muted">In ${appName}, open Settings, then AI Connections, then Enter a Code Instead. Type this:</p><span class="code">${shown}</span></details></div>
  <p class="status" id="status" role="status">Waiting for you to tap Allow in ${appName}…</p>
  <button class="quiet" id="continue">I tapped Allow and nothing happened</button>
  <form action="/oauth/deny" method="post"><input type="hidden" name="handle" value="${escape(handle)}"><button class="quiet">Cancel</button></form>
  <details><summary>Details</summary><p class="muted">Asking to ${details.scope.includes('ledger.write') ? 'see and update' : 'see'} your budget. Returns to ${escape(details.redirectHost)}.${details.clientDomain ? ` Verified as ${escape(details.clientDomain)}.` : ''} This page works for 10 minutes.</p></details>
  <script nonce="${nonce}">const args=${args};let busy=false;const say=text=>document.getElementById('status').textContent=text;
  async function poll(asked){if(busy)return;busy=true;try{const r=await fetch('/oauth/poll',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(args)});const d=await r.json();if(d.redirectTo){say('Allowed. Finishing…');clearInterval(timer);location.replace(d.redirectTo);return}if(!r.ok){say(d.error||'Please start again from the AI app.');clearInterval(timer)}else if(asked===true)say('Not allowed yet. Open ${appName} and tap Allow.')}catch{say('No connection. Trying again…')}finally{busy=false}}
  document.getElementById('continue').onclick=()=>poll(true);document.addEventListener('visibilitychange',()=>{if(!document.hidden)poll()});const timer=setInterval(poll,2500);</script>`);
}

export const claudeLink = base => 'https://claude.ai/customize/connectors?' + new URLSearchParams({ modal: 'add-custom-connector', connectorName: appName, connectorUrl: base + '/mcp' }).toString().replace(/\+/g, '%20');
/** Public help page. It holds no account information and needs no sign-in. */
export function setupPage(base, provider, nonce) {
  const copy = (label, value) => `<div class="row"><span>${escape(value)}</span><button class="copy" data-copy="${escape(value)}" aria-label="Copy ${label}">Copy</button></div>`;
  const chatgpt = `<h1>Add ${appName} to ChatGPT</h1><p>You do this once, on a computer. Keep your iPhone nearby, with ${appName} signed in.</p><ol>
  <li><a class="main" href="https://chatgpt.com/plugins" target="_blank" rel="noopener">Open ChatGPT Plugins</a><small>It opens in a new tab. Sign in to ChatGPT if it asks, and keep this page open.</small></li>
  <li>Click the <strong>+</strong> button, then <strong>Add custom MCP server</strong>.<br><small>If you don’t see it, your ChatGPT plan or workspace doesn’t allow it.</small></li>
  <li>Copy these two into the form.${copy('name', appName)}${copy('server address', base + '/mcp')}</li>
  <li>Leave sign-in on <strong>OAuth</strong>. Tick the box to continue, then click <strong>Create as a plugin</strong>. ChatGPT warns you because it hasn’t reviewed ${appName}.</li>
  <li>ChatGPT opens a ${appName} page with a QR code. On your iPhone, open ${appName}, go to <strong>Settings</strong>, then <strong>AI Connections</strong>, and tap <strong>Scan QR Code</strong>.<br><small>If ChatGPT shows Continue, keep clicking it until you see the QR code. If the page doesn’t open, choose Connect or Sign in next to ${appName} in ChatGPT.</small></li>
  <li>Scan the code, check the details and tap <strong>Allow</strong>. The page finishes by itself.</li>
  <li>Back in ChatGPT, install ${appName}. In a new chat, type <strong>@</strong> and choose it.</li>
  <li>Paste this to test it. Eggs should show up in Groceries on your phone.${copy('test message', testPrompt)}</li></ol>`;
  const claude = `<h1>Add ${appName} to Claude</h1><p>The name and address are filled in for you.</p><ol>
  <li><a class="main" href="${escape(claudeLink(base))}" target="_blank" rel="noopener">Open Claude</a></li>
  <li>Click <strong>Add</strong>, then <strong>Connect</strong>.<br><small>Claude may show Continue more than once. Keep clicking it until you see a ${appName} page.</small></li>
  <li>A ${appName} page opens with a QR code. On your iPhone, open ${appName}, go to <strong>Settings</strong>, then <strong>AI Connections</strong>, and tap <strong>Scan QR Code</strong>.</li>
  <li>Scan the code, check the details and tap <strong>Allow</strong>. The page finishes by itself.</li>
  <li>Start a chat and paste this to test it. Eggs should show up in Groceries on your phone.${copy('test message', testPrompt)}<small>If Claude can’t see your budget, click <strong>+</strong>, then <strong>Connectors</strong>, and turn on ${appName}.</small></li></ol>
  <details><summary>The form was empty</summary>${copy('name', appName)}${copy('server address', base + '/mcp')}</details>`;
  const other = provider === 'chatgpt' ? '<a href="/connect/claude" class="quiet">Using Claude instead?</a>' : '<a href="/connect/chatgpt" class="quiet">Using ChatGPT instead?</a>';
  return shell(`Add ${appName}`, nonce, (provider === 'chatgpt' ? chatgpt : claude) + other + `<script nonce="${nonce}">for(const b of document.querySelectorAll('[data-copy]'))b.onclick=async()=>{try{await navigator.clipboard.writeText(b.dataset.copy);b.textContent='Copied'}catch{getSelection().selectAllChildren(b.previousElementSibling)}}</script>`);
}
