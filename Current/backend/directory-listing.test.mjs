import test from 'node:test';
import assert from 'node:assert/strict';
import { publicPage } from './assistant-public-pages.mjs';
import { consentPage } from './assistant-pages.mjs';
import { newCloudState, publishLedger, assistantContext } from './assistant-ledger.mjs';
import { reviewLedger } from '../scripts/review-account.mjs';

const details = { clientName: 'Claude', clientDomain: 'claude.ai', redirectHost: 'claude.ai', scope: ['ledger.read'] };
test('public pages stay hidden until there is a real publisher and contact', () => {
  for (const missing of [{}, { publisher: 'A' }, { contact: 'a@b.example' }, { publisher: 'A', contact: 'not an address' }]) assert.equal(publicPage('privacy', { ...missing, base: 'https://x.example', nonce: 'n' }), null);
  for (const name of ['privacy', 'terms', 'support']) {
    const html = publicPage(name, { publisher: 'Someone <b>', contact: 'help@x.example', base: 'https://x.example', nonce: 'n' });
    assert.match(html, /help@x\.example/); assert.doesNotMatch(html, /<b>|Tender|undefined/);
  }
});
test('the reviewer sign-in is offered only when a reviewer account is set', () => {
  const page = review => consentPage({ details, provider: 'claude', id: 'a'.repeat(64), code: 'ABCD2345', proof: 'p', handle: 'h', nonce: 'n', review });
  assert.doesNotMatch(page(false), /reviewer|password/i);
  assert.match(page(true), /App reviewer\?/);
});
test('the sample budget is one the server accepts and an AI can read', () => {
  const now = new Date(), state = newCloudState('f'.repeat(64));
  publishLedger(state, { expectedRevision: 0, timeZone: 'America/Los_Angeles', ledger: reviewLedger(now) }, now);
  const context = assistantContext(state, now);
  assert.equal(context.accounts.length, 3); assert.equal(context.envelopes.length, 4);
});
