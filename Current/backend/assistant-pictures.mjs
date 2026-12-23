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
const arrow = (x, y, w = 24) => `<path d="M${x} ${y}h${w}m-8-7 8 7-8 7" fill="none" stroke="var(--action)" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"/>`;
const tick = (x, y, s = 1) => `<path transform="translate(${x} ${y}) scale(${s})" d="M0 5l4 4 7-9" fill="none" stroke="var(--on)" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"/>`;
const field = (x, y, w, name, value) => words(x, y, name, { size: 9, fill: 'var(--muted)' }) + box(x, y + 4, w, 20, 6, 'var(--quiet)') + words(x + 8, y + 18, value, { size: 10 });

const drawings = {
  create: ['Tick the box and tap Create as a plugin. If you see Continue, tap it each time.', box(54, 24, 252, 162, 14, 'var(--card)', 'stroke="var(--rule)"') + field(74, 48, 212, 'Authentication', 'OAuth') + box(74, 92, 18, 18, 5, 'var(--action)') + tick(77.5, 96.5) + ring(74, 92, 18, 18, 5) + line(106, 92, 150) + line(106, 104, 104) + button(74, 136, 212, 'Create as a plugin', 30) + pointer(250, 154)],
  claude: ['In Claude, the form is already filled in. Click Add, then Connect.', box(24, 24, 142, 162, 14, 'var(--card)', 'stroke="var(--rule)"') + words(40, 48, 'Add connector', { size: 12, weight: 600 }) + field(40, 68, 110, 'Name', app) + field(40, 106, 110, 'Address', 'https://…/mcp') + button(90, 146, 60, 'Add') + pointer(134, 162) + arrow(173, 105, 16) + box(196, 48, 142, 114, 14, 'var(--card)', 'stroke="var(--rule)"') + words(212, 76, app, { size: 13, weight: 600 }) + line(212, 88, 84) + button(238, 116, 84, 'Connect') + pointer(312, 134)],
  continue: ['If you see Continue, press it each time until the Groo Money page opens.', [0, 1, 2].map(i => box(28 + i * 22, 24 + i * 14, 134, 110, 14, 'var(--card)', 'stroke="var(--rule)"')).join('') + line(90, 72, 88) + line(90, 86, 64) + button(92, 114, 94, 'Continue') + pointer(166, 130) + arrow(220, 105, 24) + box(260, 48, 76, 114, 14, 'var(--card)', 'stroke="var(--rule)"') + words(298, 84, 'Groo', { size: 14, weight: 600, at: 'middle' }) + words(298, 102, 'Money', { size: 14, weight: 600, at: 'middle' }) + line(276, 118, 44)],
  install: ['Install Groo Money, then type @ in a new chat and choose it.', box(24, 48, 136, 114, 14, 'var(--card)', 'stroke="var(--rule)"') + words(40, 76, app, { size: 13, weight: 600 }) + line(40, 88, 84) + button(74, 116, 70, 'Install') + pointer(126, 132) + arrow(168, 105, 18) + box(202, 34, 134, 142, 14, 'var(--card)', 'stroke="var(--rule)"') + box(212, 92, 114, 30, 9, 'var(--action)') + words(269, 111, app, { weight: 600, fill: 'var(--on)', at: 'middle' }) + pointer(306, 112) + box(212, 140, 114, 26, 13, 'var(--quiet)') + words(224, 158, '@', { size: 14, weight: 600 }) + line(216, 54, 70) + line(216, 68, 50)],
};
const labels = {
  find: 'On your iPhone, open Groo Money Settings, then AI Connections, then tap Get My Code.',
  code: 'Read the code on your iPhone and type it on the web page.',
  'chatgpt-add': 'In ChatGPT Plugins, tap Add, then Add custom MCP server.',
  'chatgpt-form': 'Paste the name and address, and leave Authentication on OAuth.',
  open: 'Tap Open Groo Money on the page Claude opens.',
  'allow-chatgpt': 'Tap Allow under Let ChatGPT use your budget.', 'allow-claude': 'Tap Allow under Let Claude use your budget.',
  'test-chatgpt': 'Ask ChatGPT to add eggs. They show up in Groceries.', 'test-claude': 'Ask Claude to add eggs. They show up in Groceries.',
};
export const pictureNames = [...Object.keys(drawings), ...Object.keys(screens)];
export function picture(name) {
  if (screens[name]) { const [width, height, data] = screens[name]; return `<img class="picture" alt="${labels[name]}" width="${width}" height="${height}" src="${data}">`; }
  return `<svg class="picture" role="img" aria-label="${drawings[name][0]}" viewBox="0 0 360 210" xmlns="http://www.w3.org/2000/svg"><rect width="360" height="210" rx="18" fill="var(--paper)"/>${drawings[name][1]}</svg>`;
}
