import { screens } from './assistant-screens.mjs';

// The step pictures for connecting Claude and ChatGPT. Groo Money's own screens are real pictures (assistant-screens.mjs).
// The rest are drawn here. The web pages draw them directly; the app uses
// copies made by scripts/draw-connection-pictures.mjs. The drawings are simple,
// so a small change to Claude or ChatGPT doesn't make them wrong.
const app = 'Groo Money';
const box = (x, y, w, h, r, fill, extra = '') => `<rect x="${x}" y="${y}" width="${w}" height="${h}" rx="${r}" fill="${fill}" ${extra}/>`;
const words = (x, y, text, { size = 11, weight = 400, fill = 'var(--ink)', at = 'start' } = {}) => `<text x="${x}" y="${y}" font-size="${size}" font-weight="${weight}" fill="${fill}" text-anchor="${at}">${text}</text>`;
const line = (x, y, w) => box(x, y, w, 6, 3, 'var(--rule)');
const ring = (x, y, w, h, r) => `<rect x="${x - 4}" y="${y - 4}" width="${w + 8}" height="${h + 8}" rx="${r + 4}" fill="none" stroke="var(--action)" stroke-width="2.5"/>`;
const button = (x, y, w, text, h = 26) => box(x, y, w, h, 9, 'var(--action)') + words(x + w / 2, y + h / 2 + 4, text, { weight: 600, fill: 'var(--on)', at: 'middle' }) + ring(x, y, w, h, 9);
const pointer = (x, y) => `<path transform="translate(${x} ${y})" d="M0 0v19l4.6-4.2 3.2 7.2 3.6-1.6-3.2-7h6.3z" fill="var(--ink)" stroke="var(--card)" stroke-width="1.6" stroke-linejoin="round"/>`;
const touch = (x, y) => `<circle cx="${x}" cy="${y}" r="12" fill="var(--ink)" opacity=".2"/><circle cx="${x}" cy="${y}" r="6.5" fill="var(--ink)" opacity=".45"/>`;
const arrow = (x, y, w = 24) => `<path d="M${x} ${y}h${w}m-8-7 8 7-8 7" fill="none" stroke="var(--action)" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"/>`;
const tick = (x, y, s = 1) => `<path transform="translate(${x} ${y}) scale(${s})" d="M0 5l4 4 7-9" fill="none" stroke="var(--on)" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"/>`;
const browser = (x, y, w, h, address) => box(x, y, w, h, 12, 'var(--card)', 'stroke="var(--rule)"') + [0, 1, 2].map(i => `<circle cx="${x + 13 + i * 10}" cy="${y + 13}" r="3" fill="var(--rule)"/>`).join('') + box(x + 48, y + 6, w - 60, 15, 7, 'var(--quiet)') + words(x + 56, y + 17, address, { size: 9, fill: 'var(--muted)' });
const phone = (x, y, w, h) => box(x, y, w, h, 18, 'var(--ink)') + box(x + 4, y + 4, w - 8, h - 8, 14, 'var(--card)') + box(x + w / 2 - 13, y + 9, 26, 6, 3, 'var(--ink)');
const field = (x, y, w, name, value) => words(x, y, name, { size: 9, fill: 'var(--muted)' }) + box(x, y + 4, w, 20, 6, 'var(--quiet)') + words(x + 8, y + 18, value, { size: 10 });
const laptop = (x, y, w, h, inside) => box(x, y, w, h, 10, 'var(--ink)') + box(x + 5, y + 5, w - 10, h - 10, 6, 'var(--card)') + `<path d="M${x - 14} ${y + h}h${w + 28}l-7 9h${-(w + 14)}z" fill="var(--muted)"/>` + inside;

const drawings = {
  send: ['Send the link from your iPhone to your computer.', phone(48, 22, 86, 166) + words(91, 62, 'Connect', { weight: 600, at: 'middle' }) + words(91, 76, 'ChatGPT', { weight: 600, at: 'middle' }) + line(66, 92, 50) + line(66, 104, 38) + button(62, 128, 58, 'Send') + touch(108, 150) + arrow(150, 105, 30) + laptop(204, 48, 124, 90, box(218, 66, 96, 24, 7, 'var(--quiet)') + words(266, 82, `${app} link`, { size: 10, weight: 600, at: 'middle' }) + line(226, 102, 80) + line(226, 114, 54))],
  plus: ['In ChatGPT Plugins, click the plus button, then Add custom MCP server.', browser(34, 20, 292, 170, 'chatgpt.com/plugins') + words(54, 68, 'Plugins', { size: 17, weight: 600 }) + box(280, 50, 26, 26, 9, 'var(--action)') + `<path d="M293 57v12m-6-6h12" stroke="var(--on)" stroke-width="2.4" stroke-linecap="round"/>` + ring(280, 50, 26, 26, 9) + line(54, 92, 70) + line(54, 106, 90) + line(54, 120, 60) + box(156, 90, 152, 76, 12, 'var(--paper)', 'stroke="var(--rule)"') + line(172, 106, 84) + box(164, 124, 136, 30, 8, 'var(--action)') + words(232, 143, 'Add custom MCP server', { weight: 600, fill: 'var(--on)', at: 'middle' }) + pointer(286, 146)],
  form: ['Paste the name and address, leave sign-in on OAuth, tick the box and click Create as a plugin.', browser(54, 12, 252, 188, 'chatgpt.com') + field(74, 48, 212, 'Name', app) + field(74, 84, 212, 'Connection', 'https://…/mcp') + field(74, 120, 212, 'Authentication', 'OAuth') + box(74, 158, 16, 16, 5, 'var(--action)') + tick(76.5, 161.5) + line(97, 163, 44) + button(162, 154, 124, 'Create as a plugin') + pointer(280, 172)],
  claude: ['In Claude, the form is already filled in. Click Add, then Connect.', box(24, 24, 142, 162, 14, 'var(--card)', 'stroke="var(--rule)"') + words(40, 48, 'Add connector', { size: 12, weight: 600 }) + field(40, 68, 110, 'Name', app) + field(40, 106, 110, 'Address', 'https://…/mcp') + button(90, 146, 60, 'Add') + pointer(134, 162) + arrow(173, 105, 16) + box(196, 48, 142, 114, 14, 'var(--card)', 'stroke="var(--rule)"') + words(212, 76, app, { size: 13, weight: 600 }) + line(212, 88, 84) + button(238, 116, 84, 'Connect') + pointer(312, 134)],
  continue: ['If you see Continue, press it each time until the Groo Money page opens.', [0, 1, 2].map(i => box(28 + i * 22, 24 + i * 14, 134, 110, 14, 'var(--card)', 'stroke="var(--rule)"')).join('') + line(90, 72, 88) + line(90, 86, 64) + button(92, 114, 94, 'Continue') + pointer(166, 130) + arrow(220, 105, 24) + box(260, 48, 76, 114, 14, 'var(--card)', 'stroke="var(--rule)"') + words(298, 84, 'Groo', { size: 14, weight: 600, at: 'middle' }) + words(298, 102, 'Money', { size: 14, weight: 600, at: 'middle' }) + line(276, 118, 44)],
  install: ['Install Groo Money, then type @ in a new chat and choose it.', box(24, 48, 136, 114, 14, 'var(--card)', 'stroke="var(--rule)"') + words(40, 76, app, { size: 13, weight: 600 }) + line(40, 88, 84) + button(74, 116, 70, 'Install') + pointer(126, 132) + arrow(168, 105, 18) + box(202, 34, 134, 142, 14, 'var(--card)', 'stroke="var(--rule)"') + box(212, 92, 114, 30, 9, 'var(--action)') + words(269, 111, app, { weight: 600, fill: 'var(--on)', at: 'middle' }) + pointer(306, 112) + box(212, 140, 114, 26, 13, 'var(--quiet)') + words(224, 158, '@', { size: 14, weight: 600 }) + line(216, 54, 70) + line(216, 68, 50)],
};
const labels = {
  find: 'On your iPhone, open Groo Money Settings, then AI Connections, then tap Scan QR Code.',
  scan: 'Point your iPhone at the QR code on the computer screen.',
  open: 'Tap Open Groo Money on the page Claude opens.',
  'allow-chatgpt': 'Tap Allow under Let ChatGPT use your budget.', 'allow-claude': 'Tap Allow under Let Claude use your budget.',
  'test-chatgpt': 'Ask ChatGPT to add eggs. They show up in Groceries.', 'test-claude': 'Ask Claude to add eggs. They show up in Groceries.',
};
export const pictureNames = [...Object.keys(drawings), ...Object.keys(screens)];
export function picture(name) {
  if (screens[name]) { const [width, height, data] = screens[name]; return `<img class="picture" alt="${labels[name]}" width="${width}" height="${height}" src="${data}">`; }
  return `<svg class="picture" role="img" aria-label="${drawings[name][0]}" viewBox="0 0 360 210" xmlns="http://www.w3.org/2000/svg"><rect width="360" height="210" rx="18" fill="var(--paper)"/>${drawings[name][1]}</svg>`;
}
