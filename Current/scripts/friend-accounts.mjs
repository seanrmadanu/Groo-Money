#!/usr/bin/env node
// Makes the friends' test logins and gives each one two made-up bank accounts.
//   node scripts/friend-accounts.mjs logins   creates or checks the five email sign-ups
//   node scripts/friend-accounts.mjs banks    adds each person's Plaid Sandbox accounts
// FRIEND_LOGINS_FILE is a private JSON file outside this repository. "logins" creates it.
// "banks" also needs PLAID_CLIENT_ID and PLAID_SANDBOX_SECRET in the environment.
import { randomInt } from 'node:crypto';
import { readFile, writeFile } from 'node:fs/promises';
import path from 'node:path';

const root = path.resolve(import.meta.dirname, '..');
const domain = 'friends.groomoney.example';
const platypus = 'ins_109508'; // First Platypus Bank: a made-up bank that accepts custom test users.
const withoutComments = text => text.split('\n').filter(line => !line.trim().startsWith('//')).join('\n');
const worker = JSON.parse(withoutComments(await readFile(path.join(root, 'backend/wrangler.test-bank.jsonc'), 'utf8'))).vars;

export const people = [
  { name: 'Friend One', checking: 1840.25, savings: 5200, pay: 1450, shops: ['Trader Joes', 'Chipotle', 'Shell', 'Spotify'] },
  { name: 'Friend Two', checking: 620.4, savings: 1100, pay: 780, shops: ['Safeway', 'Starbucks', 'Uber', 'Netflix'] },
  { name: 'Friend Three', checking: 3275.9, savings: 12400, pay: 2300, shops: ['Whole Foods', 'Sweetgreen', 'Chevron', 'Hulu'] },
  { name: 'Friend Four', checking: 285.15, savings: 450, pay: 610, shops: ['Target', 'McDonalds', 'Lyft', 'Apple Music'] },
  { name: 'Friend Five', checking: 2110.7, savings: 8050, pay: 1900, shops: ['Costco', 'Panera Bread', 'Amazon', 'YouTube Premium'] },
].map((person, index) => ({ ...person, email: `friend${index + 1}@${domain}` }));

/** Plaid moves the dates forward so the newest purchase lands on the day the bank is added. */
export function bankFor(person) {
  const day = ago => new Date(Date.UTC(2026, 11, 22) - ago * 86400000).toISOString().slice(0, 10);
  const entry = (ago, amount, description) => ({ date_transacted: day(ago), date_posted: day(ago), amount: Math.round(amount * 100) / 100, description, currency: 'USD' });
  const [groceries, food, travel, monthly] = person.shops;
  const activity = [];
  for (let ago = 0; ago < 56; ago++) {
    if (ago % 14 === 5) activity.push(entry(ago, -person.pay, 'Payroll Direct Deposit'));
    if (ago % 7 === 2) activity.push(entry(ago, 38.2 + ago % 11, groceries));
    if (ago % 5 === 1) activity.push(entry(ago, 9.75 + ago % 6, food));
    if (ago % 9 === 4) activity.push(entry(ago, 21.4 + ago % 8, travel));
    if (ago % 28 === 10) activity.push(entry(ago, 11.99, monthly));
  }
  return {
    seed: person.email, roll_dates_forward: true,
    override_accounts: [
      { type: 'depository', subtype: 'checking', starting_balance: person.checking, meta: { name: 'Everyday Checking' }, transactions: activity },
      { type: 'depository', subtype: 'savings', starting_balance: person.savings, meta: { name: 'Rainy Day Savings' }, transactions: [entry(12, -50, 'Transfer From Checking')] },
    ],
  };
}

async function post(url, body, headers = {}) {
  const response = await fetch(url, { method: 'POST', headers: { 'Content-Type': 'application/json', ...headers }, body: JSON.stringify(body), signal: AbortSignal.timeout(60000) });
  const result = await response.json().catch(() => ({}));
  if (!response.ok) {
    // Only the service's short error code, never the request or its keys.
    const code = result.error_code ?? result.error?.message ?? result.error;
    throw Object.assign(new Error(`${new URL(url).pathname} answered ${response.status} ${typeof code === 'string' ? code : ''}`), { code });
  }
  return result;
}
const firebase = (method, body) => post(`https://identitytoolkit.googleapis.com/v1/accounts:${method}?key=${worker.FIREBASE_API_KEY}`,
  { ...body, returnSecureToken: true }, { 'X-Ios-Bundle-Identifier': 'com.sean.tender' });

function loginsFile() {
  const file = process.env.FRIEND_LOGINS_FILE;
  if (!file) throw new Error('Set FRIEND_LOGINS_FILE to a private file outside this repository.');
  const full = path.resolve(file);
  if (!path.relative(path.dirname(root), full).startsWith('..')) throw new Error('Keep the logins file outside this repository. The repository is public.');
  return full;
}
async function savedLogins() {
  try { return JSON.parse(await readFile(loginsFile(), 'utf8')); }
  catch (error) { if (error.code === 'ENOENT') return []; throw error; }
}
// Easy to type on a phone: no capitals, and no letters or digits that look alike.
function newPassword() {
  const letters = 'abcdefghjkmnpqrstuvwxyz23456789';
  const part = () => Array.from({ length: 4 }, () => letters[randomInt(letters.length)]).join('');
  return [part(), part(), part()].join('-');
}

async function logins() {
  const saved = await savedLogins();
  for (const person of people) {
    let login = saved.find(entry => entry.email === person.email);
    if (!login) {
      login = { name: person.name, email: person.email, password: newPassword() };
      saved.push(login);
      // Saved before the sign-up, so a login can never exist without its password.
      await writeFile(loginsFile(), JSON.stringify(saved, null, 2) + '\n', { mode: 0o600 });
    }
    let state = 'created';
    try { await firebase('signUp', { email: login.email, password: login.password, displayName: login.name }); }
    catch (error) { if (error.code !== 'EMAIL_EXISTS') throw error; state = 'already there'; }
    await firebase('signInWithPassword', { email: login.email, password: login.password });
    console.log(`${login.email}: ${state}, sign-in works`);
  }
}

async function banks() {
  const { PLAID_CLIENT_ID: client_id, PLAID_SANDBOX_SECRET: secret } = process.env;
  if (!client_id || !secret) throw new Error('PLAID_CLIENT_ID and PLAID_SANDBOX_SECRET are needed.');
  const server = process.env.TEST_BANK_URL ?? worker.TENDER_PUBLIC_URL;
  if (server !== worker.TENDER_PUBLIC_URL && new URL(server).hostname !== '127.0.0.1') throw new Error('TEST_BANK_URL can only be this computer.');
  const health = await (await fetch(server + '/health')).json();
  if (health.environment !== 'sandbox' || !health.configured) throw new Error('The test bank server is not ready, or is not using Plaid Sandbox.');
  const saved = await savedLogins();
  if (!saved.length) throw new Error('No logins yet. Run "logins" first.');
  for (const login of saved) {
    const person = people.find(entry => entry.email === login.email);
    if (!person) continue;
    const { idToken } = await firebase('signInWithPassword', { email: login.email, password: login.password });
    const headers = { Authorization: 'Bearer ' + idToken };
    const linked = await (await fetch(server + '/v2/connections', { headers })).json();
    if (!Array.isArray(linked.connections)) throw new Error('The test bank server refused ' + login.email);
    if (!linked.connections.length) {
      const bank = await post('https://sandbox.plaid.com/sandbox/public_token/create', {
        client_id, secret, institution_id: platypus, initial_products: ['transactions'],
        options: { override_username: 'user_custom', override_password: JSON.stringify(bankFor(person)) },
      });
      await post(server + '/v2/exchange', { publicToken: bank.public_token, institutionName: 'First Platypus Bank' }, headers);
    }
    const accounts = await (await fetch(server + '/v2/accounts', { headers })).json();
    const usable = (accounts.accounts ?? []).filter(account => account.availableCents !== null && account.currency === 'USD');
    console.log(`${login.email}: ${usable.map(account => `${account.name} $${(account.availableCents / 100).toFixed(2)}`).join(', ')}`);
    if (!linked.connections.length && usable.length !== 2) throw new Error(`${login.email} should have 2 usable accounts, but has ${usable.length}.`);
  }
}

if (process.argv[1] === import.meta.filename) {
  const command = { logins, banks }[process.argv[2]];
  if (!command) { console.error('Use "logins" or "banks".'); process.exit(1); }
  await command().catch(error => { console.error('Stopped: ' + error.message); process.exit(1); });
}
