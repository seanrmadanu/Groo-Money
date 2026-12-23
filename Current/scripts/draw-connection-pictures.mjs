// Redraws the app's copies of the connection step pictures from backend/assistant-pictures.mjs.
// Run after changing a drawing: node scripts/draw-connection-pictures.mjs (needs Playwright with Chromium).
import { createRequire } from 'node:module';
import { mkdir, writeFile } from 'node:fs/promises';
import { picture } from '../backend/assistant-pictures.mjs';
import { screens } from '../backend/assistant-screens.mjs';
const { chromium } = createRequire(import.meta.url)('playwright');
// The pictures AIConnectionsView shows; the rest are only on the web pages.
const used = ['chatgpt-add', 'chatgpt-form', 'create', 'allow-chatgpt', 'install', 'claude', 'continue', 'open', 'allow-claude', 'test-claude'];
const looks = {
  light: '--paper:#e9eee5;--card:#f8faf5;--ink:#12241b;--muted:#4f6156;--rule:#dbe3d7;--action:#24523c;--on:#f4f8f1;--quiet:#dfe7db',
  dark: '--paper:#0b120f;--card:#142019;--ink:#eef4ea;--muted:#a3b5a5;--rule:#26382e;--action:#a9c9a4;--on:#0f1d16;--quiet:#1f2f26',
};
const browser = await chromium.launch(), page = await browser.newPage({ viewport: { width: 360, height: 480 }, deviceScaleFactor: 3 });
for (const name of used) {
  const folder = new URL(`../Tender/Assets.xcassets/Connect-${name}.imageset/`, import.meta.url);
  await mkdir(folder, { recursive: true });
  for (const [look, colors] of Object.entries(looks)) {
    if (screens[name] && look === 'dark') continue; // Pictures of the app look the same in both.
    await page.setContent(`<style>body{margin:0;${colors};font-family:-apple-system,system-ui,sans-serif}svg,img{display:block}</style>${picture(name)}`);
    await writeFile(new URL(look + '.png', folder), await page.locator('.picture').screenshot({ omitBackground: true }));
  }
  await writeFile(new URL('Contents.json', folder), JSON.stringify({ images: [
    { filename: 'light.png', idiom: 'universal', scale: '3x' },
    ...(screens[name] ? [] : [{ appearances: [{ appearance: 'luminosity', value: 'dark' }], filename: 'dark.png', idiom: 'universal', scale: '3x' }]),
  ], info: { author: 'xcode', version: 1 } }, null, 2) + '\n');
}
await browser.close();
