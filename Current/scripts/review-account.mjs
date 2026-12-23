#!/usr/bin/env node
// Makes the made-up account that Claude's and OpenAI's reviewers use, and fills it with a sample budget.
//   REVIEW_LOGIN_FILE=/private/place/review-login.json node scripts/review-account.mjs
// Run it again to put the sample budget back after a review. The file must be outside this repository.
// Put the printed value in REVIEW_OWNERS for the AI connection server, so this account can say yes on the web page.
import { createHash, randomBytes, randomUUID } from 'node:crypto';
import { readFile, writeFile } from 'node:fs/promises';
import path from 'node:path';

const root = path.resolve(import.meta.dirname, '..');

/** A lived-in month with nobody's real information in it. Amounts are in cents. */
export function reviewLedger(now = new Date()) {
  const ago = (days, hour = 0) => new Date(+now - days * 86400000 - (hour + 1) * 3600000).toISOString();
  const ahead = days => new Date(+now + days * 86400000).toISOString();
  const account = (name, available, extra = {}) => ({ id: randomUUID().toUpperCase(), name, available, updated: ago(0), source: 'Manual', ...extra });
  const envelope = (name, symbol, limit) => ({ id: randomUUID().toUpperCase(), name, symbol, limit });
  const checking = account('Everyday Checking', 284012), savings = account('Rainy Day Savings', 520000), cash = account('Cash wallet', 4600, { isCash: true });
  const groceries = envelope('Groceries', 'carrot', 45000), food = envelope('Eating out', 'cup.and.saucer', 18000), travel = envelope('Getting around', 'car', 12000), fun = envelope('Fun', 'sparkles', 10000);
  const purchase = (days, merchant, amount, category, from = checking, note = '') => ({ id: randomUUID().toUpperCase(), merchant, amount, accountID: from.id, categoryID: category.id, date: ago(days), note });
  const bill = (name, amount, days, cycle = 'Monthly') => ({ id: randomUUID().toUpperCase(), name, amount, categoryID: fun.id, nextDue: ahead(days), cycle, remind: true });
  const item = (name, quantity, unit, store) => ({ id: randomUUID().toUpperCase(), name, quantity, unit, store, checked: false, observations: [], plannedAt: now.toISOString() });
  const limits = [groceries, food, travel, fun];
  return {
    schemaVersion: 1, isDemo: false, freshStartVersion: 1, profileName: 'Sample Person',
    monthlyAllocation: limits.reduce((sum, entry) => sum + entry.limit, 0),
    accounts: [checking, savings, cash], categories: limits,
    fixedExpenses: [{ id: randomUUID().toUpperCase(), name: 'Rent', amount: 95000 }, { id: randomUUID().toUpperCase(), name: 'Phone', amount: 4500 }],
    expenses: [purchase(1, 'Corner Market', 3825, groceries), purchase(2, 'Noodle House', 1640, food), purchase(3, 'City Transit', 550, travel), purchase(5, 'Corner Market', 5210, groceries, checking, 'Weekly shop'),
      purchase(6, 'Coffee Cart', 475, food, cash), purchase(8, 'Movie Night', 1400, fun), purchase(12, 'Gas Station', 3890, travel), purchase(34, 'Corner Market', 6105, groceries)],
    recurring: [bill('Music streaming', 1199, 6), bill('Cloud storage', 299, 13), bill('Gym', 3500, 20)],
    groceries: [item('Oat milk', 1, 'carton', 'Corner Market'), item('Bananas', 6, 'each', 'Corner Market')],
    bankActivity: [],
  };
}

async function main() {
  const file = process.env.REVIEW_LOGIN_FILE && path.resolve(process.env.REVIEW_LOGIN_FILE);
  if (!file || !path.relative(path.dirname(root), file).startsWith('..')) throw new Error('Set REVIEW_LOGIN_FILE to a private file outside this repository. The repository is public.');
  const settings = JSON.parse((await readFile(path.join(root, 'backend/wrangler.ai.jsonc'), 'utf8')).split('\n').filter(line => !line.trim().startsWith('//')).join('\n')).vars;
  let login = await readFile(file, 'utf8').then(JSON.parse, error => { if (error.code === 'ENOENT') return null; throw error; });
  if (!login) {
    // Saved before the sign-up, so the login can never exist without its password.
    login = { email: 'reviewer@friends.groomoney.example', password: randomBytes(15).toString('base64url') };
    await writeFile(file, JSON.stringify(login, null, 2) + '\n', { mode: 0o600 });
  }
  const send = async (url, method, value, headers = {}) => {
    const response = await fetch(url, { method, headers: { 'Content-Type': 'application/json', ...headers }, ...(value ? { body: JSON.stringify(value) } : {}), signal: AbortSignal.timeout(30000) });
    const result = await response.json().catch(() => ({}));
    if (!response.ok) throw Object.assign(new Error(`${new URL(url).pathname} answered ${response.status}`), { code: result.error?.message });
    return result;
  };
  const firebase = method => send(`https://identitytoolkit.googleapis.com/v1/accounts:${method}?key=${settings.FIREBASE_API_KEY}`, 'POST', { ...login, returnSecureToken: true }, { 'X-Ios-Bundle-Identifier': settings.APPLE_BUNDLE_ID });
  await firebase('signUp').catch(error => { if (error.code !== 'EMAIL_EXISTS') throw error; });
  const { idToken, localId } = await firebase('signInWithPassword');
  const server = settings.TENDER_AI_PUBLIC_URL + '/v3/ledger', headers = { Authorization: 'Bearer ' + idToken };
  const { revision } = await send(server, 'GET', null, headers);
  await send(server, 'PUT', { expectedRevision: revision, timeZone: 'America/Los_Angeles', ledger: reviewLedger() }, headers);
  console.log(`${login.email} is ready with a sample budget.\nREVIEW_OWNERS=${createHash('sha256').update(`${settings.FIREBASE_PROJECT_ID}:${localId}`).digest('hex')}`);
}
if (process.argv[1] === import.meta.filename) await main().catch(error => { console.error('Stopped: ' + error.message); process.exit(1); });
