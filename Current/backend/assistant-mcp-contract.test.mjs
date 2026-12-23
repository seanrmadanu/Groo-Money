import test from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import { tools, handleMcp } from './assistant-mcp.mjs';
import { applyAssistantChange, assistantContext, findPurchases, newCloudState, publishLedger, readAppSection } from './assistant-ledger.mjs';

const id = 'AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA';
const common = { requestID: randomUUID(), issuedAt: '2026-11-01T19:00:00Z', expectedRevision: 1 };
const samples = {
  tender_context: { month: '2026-12' }, tender_find_purchases: { merchant: 'Coffee', accountID: id, from: '2026-11-01', to: '2026-11-02' },
  tender_record_purchase: { ...common, accountID: id, categoryID: id, amountCents: 100, merchant: 'Lunch', date: common.issuedAt, deductFromBalance: false },
  tender_categorize_transaction: { ...common, transactionID: 'txn_opaque', categoryID: id, fixedExpenseID: null },
  tender_transaction_note: { ...common, transactionID: 'txn_opaque', note: 'Work purchase' },
  tender_fixed_expense: { ...common, name: 'Rent', amountCents: 100 },
  tender_monthly_allocations: { ...common, month: '2026-12', totalCents: 100, allocations: { [id]: 100 } },
  tender_app_data: { section: 'groceries', offset: 0, limit: 100 },
  tender_report: { from: '2026-11-01', to: '2026-11-02' },
  tender_shopping_check: { categoryID: id, amountCents: 100 },
  tender_open_screen: { ...common, screen: 'profile' },
  tender_save_envelope: { ...common, month: '2026-12', name: 'Food', symbol: 'carrot.fill', allocationCents: 100 },
  tender_edit_purchase: { ...common, expenseID: id, merchant: 'Lunch', amountCents: 100, date: common.issuedAt, categoryID: id, note: '' },
  tender_save_receipt_line: { ...common, expenseID: id, name: 'Lunch', quantity: 1, totalCents: 100 },
  tender_save_grocery: { ...common, name: 'Milk', quantity: 1, unit: 'bottle', checked: false, remind: true, plannedAt: null },
  tender_grocery_price: { ...common, groceryID: id, priceCents: 100, storeName: 'Market', date: common.issuedAt },
  tender_grocery_purchase: { ...common, groceryID: id, action: 'link_bank', transactionID: 'txn_' + 'a'.repeat(32) },
  tender_save_recurring: { ...common, name: 'Music', amountCents: 100, categoryID: id, nextDue: common.issuedAt, cycle: 'Monthly', remind: false },
  tender_mark_recurring_paid: { ...common, recurringID: id, accountID: id },
  tender_set_recurring_tracking: { ...common, recurringID: id, action: 'cancel' },
  tender_review_subscription_suggestion: { ...common, action: 'ignore', suggestionID: 'suggestion_' + 'a'.repeat(32) },
  tender_confirm_subscription_suggestion: { ...common, suggestionID: 'suggestion_' + 'a'.repeat(32), name: 'Music', amountCents: 100, categoryID: id, nextDue: common.issuedAt, cycle: 'Monthly', remind: false },
  tender_ignore_subscription_notice: { ...common, noticeID: 'notice_' + 'a'.repeat(32) },
  tender_confirm_subscription_notice: { ...common, noticeID: 'notice_' + 'a'.repeat(32), recurringID: null, name: 'Music', amountCents: null, categoryID: id, nextDue: common.issuedAt, dateConfirmed: true, cycle: 'Monthly', remind: false },
  tender_confirm_subscription_cancellation: { ...common, noticeID: 'notice_' + 'a'.repeat(32), recurringID: id },
  tender_save_offline_account: { ...common, name: 'Cash', balanceCents: -100, isCash: true },
  tender_archive_item: { ...common, itemKind: 'grocery', itemID: id, action: 'restore' },
};
function harness({ scopes = ['ledger.read', 'ledger.write'], status = 200, body = { status: 'saved' } } = {}) {
  const calls = [], context = { auth: { scope: scopes }, props: { owner: 'synthetic-owner', epoch: 3, connectionID: 'synthetic-grant', provider: 'chatgpt' } };
  const environment = { TENDER_AI_PUBLIC_URL: 'https://tender-ai.example', AI_LEDGER: {
    idFromName(owner) { assert.equal(owner, context.props.owner); return owner; },
    get(owner) { assert.equal(owner, context.props.owner); return { async fetch(url, options) {
      const call = { url, options, body: JSON.parse(options.body) };
      calls.push(call);
      return Response.json(typeof body === 'function' ? body(call) : body, { status });
    } }; },
  } };
  return { calls, context, environment, async call(name, args = {}, method = 'tools/call') {
    const request = new Request('https://tender-ai.example/mcp', { method: 'POST', headers: { 'Content-Type': 'application/json', Accept: 'application/json, text/event-stream' }, body: JSON.stringify({ jsonrpc: '2.0', id: 1, method, params: method === 'tools/list' ? {} : { name, arguments: args } }) });
    const response = await handleMcp(request, environment, context);
    return { response, value: response.status === 403 ? null : await response.json() };
  } };
}

async function ledgerHarness(scopes, seed) {
  const fixture = JSON.parse(await readFile(new URL('../shared/assistant-funding.json', import.meta.url)));
  const now = new Date(fixture.now);
  const state = newCloudState('synthetic-owner');
  seed?.(fixture.ledger);
  publishLedger(state, { expectedRevision: 0, timeZone: fixture.timeZone, ledger: fixture.ledger }, now);
  const h = harness({ scopes, body: ({ url, body }) => {
    switch (new URL(url).pathname) {
      case '/context': return assistantContext(state, now, body.query.month);
      case '/find': return findPurchases(state, body.query);
      case '/app': return readAppSection(state, body.query, now);
      case '/change': return applyAssistantChange(state, body.command, body.source, now);
      default: assert.fail('Unexpected ledger operation ' + url);
    }
  } });
  return { ...h, state, now };
}

test('read-only connections receive Settings instructions and the old write tool cannot reach the ledger', async () => {
  const h = await ledgerHarness(['ledger.read']);
  const before = structuredClone(h.state);
  const read = (await h.call('tender_app_data', { section: 'settings' })).value.result;
  const guidance = read.structuredContent.guidance;
  assert.deepEqual(guidance.profileName.path, ['Settings', 'Profile', 'Edit Name']);
  assert.deepEqual(guidance.reminders.path, ['Settings', 'Bank Updates & Reminders', 'Shopping & recurring reminders']);
  assert.ok(guidance.aiConnections.steps.some(step => step.includes('Disconnect')));
  for (const topic of ['profilePhoto', 'bankAccounts', 'cardDesign', 'subscriptionEmails', 'syncConflict', 'archive', 'backups', 'privacy', 'reset', 'signOut', 'shoppingShortcut']) {
    assert.ok(guidance[topic].path.length >= 2 && guidance[topic].steps.length >= 1, topic);
  }
  assert.deepEqual(h.state, before);
  assert.equal(h.calls.length, 1);

  const writer = await ledgerHarness();
  const list = (await writer.call('', {}, 'tools/list')).value.result.tools;
  assert.equal(list.some(tool => tool.name === 'tender_save_settings'), false);
  const result = (await writer.call('tender_save_settings', { ...common, profileName: 'Taylor' })).value.result;
  assert.equal(result.isError, true);
  assert.equal(writer.calls.length, 0);
});

test('each advertised MCP write performs its intended ledger change', async () => {
  const { call, state, now } = await ledgerHarness(undefined, ledger => {
    const [transaction] = ledger.bankActivity[0].transactions;
    for (const date of ['2026-09-15', '2026-10-15']) {
      ledger.bankActivity[0].transactions.push({ ...transaction, id: 'synthetic-music-' + date, merchant: 'Cloud Music', date, amountCents: 1600 });
    }
    ledger.subscriptionEmails = ['trial', 'renewal', 'cancellation'].map(kind => ({
      id: 'synthetic@example.test:' + kind, mailbox: 'synthetic@example.test', subject: 'Private subject',
      merchant: 'Trial Studio', kind, received: common.issuedAt, date: '2026-12-01T19:00:00Z', cycle: 'Monthly', reviewed: false,
    }));
  });
  const touched = new Set();
  const write = async (name, args) => {
    const revision = state.revision;
    const { value } = await call(name, { ...args, requestID: randomUUID(), issuedAt: now.toISOString(), expectedRevision: revision });
    assert.equal(value.result?.isError, undefined, JSON.stringify(value));
    const result = value.result.structuredContent;
    assert.equal(result.status, 'saved');
    assert.equal(state.revision, revision + 1);
    touched.add(name);
    return result.entityID;
  };
  const accountID = state.ledger.accounts[0].id;
  const categoryID = state.ledger.categories[0].id;
  const cash = await write('tender_save_offline_account', { name: 'Cash', balanceCents: 10000, isCash: true });
  await write('tender_save_offline_account', { accountID: cash, name: 'Cash', balanceCents: 12000, isCash: true });
  assert.equal(state.ledger.accounts.find(a => a.id === cash).available, 12000);
  const fixed = await write('tender_fixed_expense', { name: 'Utilities', amountCents: 3000 });
  await write('tender_fixed_expense', { fixedExpenseID: fixed, name: 'Utilities', amountCents: 3500 });
  assert.equal(state.ledger.monthlyFixedExpenses['2026-11'].find(f => f.id === fixed).amount, 3500);
  const allocations = Object.fromEntries(state.ledger.categories.map(c => [c.id, c.id === categoryID ? 10000 : 0]));
  await write('tender_monthly_allocations', { month: '2026-12', totalCents: 40000, allocations });
  const envelope = await write('tender_save_envelope', { month: '2026-12', name: 'Savings', symbol: 'banknote', allocationCents: 23000 });
  await write('tender_save_envelope', { envelopeID: envelope, month: '2026-12', name: 'Savings', symbol: 'lock', allocationCents: 22000 });
  assert.equal(state.ledger.monthlyBudgetPlans['2026-12'].envelopeAllocations[envelope], 22000);
  assert.equal(state.ledger.categories.find(c => c.id === envelope).symbol, 'lock');

  const purchase = await write('tender_record_purchase', { merchant: 'Market', amountCents: 2300, date: now.toISOString(), categoryID, accountID, deductFromBalance: false });
  await write('tender_edit_purchase', { expenseID: purchase, merchant: 'Corner Market', amountCents: 2500, date: now.toISOString(), categoryID, note: 'Corrected' });
  assert.equal(state.ledger.expenses.find(e => e.id === purchase).amount, 2500);
  await write('tender_edit_purchase', { expenseID: purchase, fixedExpenseID: fixed });
  assert.equal(state.ledger.expenses.find(e => e.id === purchase).fixedExpenseID, fixed);
  const line = await write('tender_save_receipt_line', { expenseID: purchase, name: 'Milk', quantity: 1, totalCents: 350 });
  await write('tender_save_receipt_line', { expenseID: purchase, lineID: line, name: 'Milk', quantity: 2, totalCents: 700 });
  const receipt = (await call('tender_app_data', { section: 'receipt', itemID: purchase })).value.result.structuredContent;
  assert.deepEqual(receipt.items, [{ id: line, name: 'Milk', quantity: 2, total: 700 }]);
  const found = (await call('tender_find_purchases', { merchant: 'Coffee' })).value.result.structuredContent;
  const transactionID = found.purchases.find(p => p.bankTransactionID)?.bankTransactionID;
  assert.ok(transactionID);
  const bankPurchase = await write('tender_categorize_transaction', { transactionID, categoryID, fixedExpenseID: fixed });
  assert.equal(state.ledger.expenses.find(e => e.id === bankPurchase).fixedExpenseID, fixed);
  await write('tender_transaction_note', { transactionID, note: 'Monthly utility charge' });
  assert.equal(Object.values(state.ledger.bankTransactionDetails)[0].note, 'Monthly utility charge');
  assert.equal(state.ledger.accounts.find(a => a.id === accountID).available, 50000);

  const grocery = await write('tender_save_grocery', { name: 'Milk', quantity: 1, unit: 'bottle' });
  await write('tender_save_grocery', { groceryID: grocery, name: 'Milk', quantity: 2, unit: 'bottle', plannedAt: '2026-11-15T19:00:00Z', checked: true });
  await write('tender_grocery_price', { groceryID: grocery, priceCents: 350, storeName: 'Market', date: now.toISOString() });
  assert.equal(state.ledger.groceries[0].checked, true);
  assert.equal(state.ledger.groceries[0].observations[0].price, 350);
  await write('tender_grocery_purchase', { groceryID: grocery, action: 'link_bank', transactionID });
  const groceryRead = (await call('tender_app_data', { section: 'groceries' })).value.result.structuredContent;
  assert.equal(groceryRead.items[0].bankTransactionID, transactionID);
  await write('tender_grocery_purchase', { groceryID: grocery, action: 'unlink_bank', transactionID });
  await write('tender_grocery_purchase', { groceryID: grocery, action: 'link_manual', expenseID: purchase });
  assert.equal(state.ledger.groceries[0].expenseID, purchase);
  const schedule = { name: 'Music', amountCents: 1000, categoryID, nextDue: '2026-12-01T19:00:00Z', cycle: 'Monthly', remind: false };
  const recurring = await write('tender_save_recurring', schedule);
  await write('tender_save_recurring', { ...schedule, recurringID: recurring, amountCents: 1200 });
  assert.equal(state.ledger.recurring[0].amount, 1200);
  await write('tender_set_recurring_tracking', { recurringID: recurring, action: 'cancel' });
  assert.ok(state.ledger.recurring[0].cancelledAt);
  await write('tender_set_recurring_tracking', { recurringID: recurring, action: 'resume' });
  await write('tender_mark_recurring_paid', { recurringID: recurring, accountID: cash });
  assert.equal(state.ledger.recurring[0].nextDue, '2027-01-01T19:00:00Z');
  assert.equal(state.ledger.accounts.find(a => a.id === cash).available, 10800);

  const suggestions = (await call('tender_app_data', { section: 'subscription_suggestions', accountID })).value.result.structuredContent;
  const suggestionID = suggestions.items.find(s => s.merchant === 'Cloud Music').id;
  await write('tender_review_subscription_suggestion', { action: 'ignore', suggestionID });
  await write('tender_review_subscription_suggestion', { action: 'revisit', suggestionID });
  const suggested = await write('tender_confirm_subscription_suggestion', { ...schedule, name: 'Cloud Music', amountCents: 1600, suggestionID });
  assert.equal(state.ledger.recurring.find(r => r.id === suggested).amount, 1600);
  const notices = (await call('tender_app_data', { section: 'subscription_notices' })).value.result.structuredContent;
  assert.doesNotMatch(JSON.stringify(notices), /synthetic@example\.test|Private subject/);
  const noticeID = kind => notices.items.find(n => n.kind === kind).id;
  await write('tender_ignore_subscription_notice', { noticeID: noticeID('renewal') });
  const trial = await write('tender_confirm_subscription_notice', { ...schedule, noticeID: noticeID('trial'), name: 'Trial Studio',
    recurringID: null, amountCents: null, dateConfirmed: true });
  assert.equal(state.ledger.recurring.find(r => r.id === trial).renewalAmountUnknown, true);
  await write('tender_confirm_subscription_cancellation', { noticeID: noticeID('cancellation'), recurringID: trial });
  assert.ok(state.ledger.recurring.find(r => r.id === trial).cancelledAt);
  assert.ok(state.ledger.subscriptionEmails.every(n => n.reviewed));

  for (const [itemKind, itemID, visible] of [
    ['envelope', envelope, () => state.ledger.categories.some(c => c.id === envelope)],
    ['fixed_expense', fixed, () => !state.ledger.monthlyFixedExpenses['2026-11'].find(f => f.id === fixed).archivedAt],
    ['purchase', purchase, () => state.ledger.expenses.some(e => e.id === purchase)],
    ['grocery', grocery, () => state.ledger.groceries.some(g => g.id === grocery)],
    ['recurring', recurring, () => state.ledger.recurring.some(r => r.id === recurring)],
    ['account', cash, () => !state.ledger.accounts.find(a => a.id === cash).isArchived],
    ['account', accountID, () => !state.ledger.accounts.find(a => a.id === accountID).isArchived],
  ]) {
    await write('tender_archive_item', { itemKind, itemID, action: 'archive' });
    assert.equal(visible(), false, itemKind);
    await write('tender_archive_item', { itemKind, itemID, action: 'restore' });
    assert.equal(visible(), true, itemKind);
  }
  const beforeHandoff = structuredClone(state.ledger);
  await write('tender_open_screen', { screen: 'profile' });
  assert.equal(state.ledger.assistantScreenRequest.screen, 'profile');
  const { assistantScreenRequest, ...ledgerAfterHandoff } = state.ledger;
  assert.deepEqual(ledgerAfterHandoff, beforeHandoff);
  assert.deepEqual([...touched].sort(), tools.filter(tool => !tool.read).map(tool => tool.name).sort());
});

test('MCP saves and reads a specified future month without modifying the current budget', async () => {
  const fixture = JSON.parse(await readFile(new URL('../shared/assistant-funding.json', import.meta.url)));
  const now = new Date(fixture.now);
  const state = newCloudState('synthetic-owner');
  publishLedger(state, { expectedRevision: 0, timeZone: fixture.timeZone, ledger: fixture.ledger }, now);
  const h = harness({ body: ({ url, body }) => {
    if (url.endsWith('/context')) return assistantContext(state, now, body.query.month);
    assert.equal(url, 'https://ledger.internal/change');
    return applyAssistantChange(state, body.command, body.source, now);
  } });
  const read = async args => (await h.call('tender_context', args)).value.result.structuredContent;
  const before = await read({});
  const month = '2026-12';
  const december = await read({ month });
  assert.equal(december.budgetMonth, month);
  const allocations = Object.fromEntries(december.envelopes.map(({ id }, i) => [id, i === 0 ? 23000 : 0]));
  const args = { month, totalCents: 40000, allocations, requestID: randomUUID(), expectedRevision: december.revision, issuedAt: december.now };
  const result = (await h.call('tender_monthly_allocations', args)).value.result.structuredContent;
  assert.equal(result.budgetMonth, month);
  assert.equal((await h.call('tender_monthly_allocations', args)).value.result.structuredContent.repeated, true);
  assert.equal((await read({ month })).monthlyAllocationCents, 40000);
  const after = await read({});
  assert.equal(after.monthlyAllocationCents, before.monthlyAllocationCents);
  assert.deepEqual(after.envelopes, before.envelopes);
  assert.deepEqual(after.fixedExpenses, before.fixedExpenses);
});

test('the MCP tool registry has exactly the reviewed public operations and no duplicate names', () => {
  assert.deepEqual(tools.map(t => t.name).sort(), Object.keys(samples).sort());
  assert.equal(new Set(tools.map(t => t.name)).size, tools.length);
});

for (const tool of tools) test(`${tool.name} accepts its contract and rejects extra authority fields`, () => {
  assert.equal(tool.schema.safeParse(samples[tool.name]).success, true);
  for (const authority of [{ source: 'claude' }, { owner: 'other-user' }, { epoch: 0 }, { bankDetails: { accessToken: 'forbidden' } }])
    assert.equal(tool.schema.safeParse({ ...samples[tool.name], ...authority }).success, false);
  if (!tool.read) for (const patch of [{ requestID: 'not-a-uuid' }, { expectedRevision: 0 }, { expectedRevision: 1.5 }, { issuedAt: 'invalid' }])
    assert.equal(tool.schema.safeParse({ ...samples[tool.name], ...patch }).success, false);
});

for (const [name, patches] of Object.entries({
  tender_record_purchase: [{ amountCents: 0 }, { amountCents: 0.5 }, { amountCents: 100_000_000_000 }, { deductFromBalance: 'false' }, { merchant: '' }, { note: 'x'.repeat(10001) }],
  tender_find_purchases: [{ from: '2026-02-30' }, { accountID: 'private-provider-id' }],
  tender_app_data: [{ section: 'raw_ledger' }, { offset: -1 }, { limit: 101 }],
  tender_report: [{ to: '2026-02-30' }], tender_shopping_check: [{ amountCents: 0 }],
  tender_open_screen: [{ screen: 'delete_all' }],
  tender_save_receipt_line: [{ quantity: 0 }, { totalCents: 0 }, { lineID: 'unknown' }],
  tender_save_envelope: [{ symbol: 'invalid icon' }, { allocationCents: -1 }, { month: 'December' }],
  tender_save_grocery: [{ quantity: 0 }, { quantity: 1000 }, { remind: 'true' }, { plannedAt: 'tomorrow' }],
  tender_grocery_purchase: [{ transactionID: 'production:bank:coffee' }, { action: 'delete' }],
  tender_grocery_price: [{ priceCents: 0 }], tender_save_recurring: [{ cycle: 'Daily' }, { remind: 1 }],
  tender_mark_recurring_paid: [{ date: 'tomorrow' }, { accountID: 'bank-provider-id' }],
  tender_confirm_subscription_notice: [{ noticeID: 'owner@example.test:raw-email-id' }, { dateConfirmed: false }],
  tender_save_offline_account: [{ balanceCents: -100_000_000_000 }, { isCash: 'true' }],
  tender_archive_item: [{ action: 'permanent_delete' }, { itemKind: 'bank_connection' }],
  tender_context: [{ month: '0000-12' }, { month: '2026-12-01' }],
  tender_monthly_allocations: [{ allocations: { unknown: 1 } }, { month: '2026-13' }, { month: '2026-12\n' }],
})) test(`${name} rejects invalid financial, date or action boundaries`, () => {
  const tool = tools.find(t => t.name === name);
  for (const patch of patches) assert.equal(tool.schema.safeParse({ ...samples[name], ...patch }).success, false, JSON.stringify(patch));
});

for (const tool of tools) test(`${tool.name} routes only parsed fields with authenticated connection identity`, async () => {
  const h = harness(), { response, value } = await h.call(tool.name, samples[tool.name]);
  assert.equal(response.status, 200); assert.deepEqual(value.result.structuredContent, { status: 'saved' });
  assert.equal(h.calls.length, 1);
  const call = h.calls[0], parsed = tool.schema.parse(samples[tool.name]);
  assert.equal(call.options.headers['X-Tender-Verified-Owner'], h.context.props.owner);
  assert.equal(call.body.epoch, 3); assert.equal(call.body.connectionID, 'synthetic-grant'); assert.equal(call.body.source, 'chatgpt');
  if (tool.read) {
    assert.equal(call.url, 'https://ledger.internal/' + tool.operation);
    assert.deepEqual(call.body.query, { ...parsed, ...(tool.section ? { section: tool.section } : {}) });
  } else {
    const { requestID, issuedAt, expectedRevision, ...args } = parsed;
    assert.equal(call.url, 'https://ledger.internal/change');
    assert.deepEqual(call.body.command, { requestID, issuedAt, expectedRevision, kind: tool.operation, arguments: args });
  }
});

test('MCP tools/list advertises required scopes, strict schemas and read/write annotations', async () => {
  const h = harness(), { value } = await h.call('', {}, 'tools/list');
  assert.equal(value.result.tools.length, tools.length); assert.equal(h.calls.length, 0);
  for (const descriptor of value.result.tools) {
    const tool = tools.find(t => t.name === descriptor.name), scopes = tool.read ? ['ledger.read'] : ['ledger.read', 'ledger.write'];
    assert.deepEqual(descriptor.securitySchemes, [{ type: 'oauth2', scopes }]);
    assert.deepEqual(descriptor._meta.securitySchemes, descriptor.securitySchemes);
    assert.equal(descriptor.inputSchema.additionalProperties, false);
    assert.equal(descriptor.annotations.readOnlyHint, Boolean(tool.read));
    assert.equal(descriptor.annotations.destructiveHint, !tool.read);
  }
});

test('MCP rejects missing read scope before contacting the ledger', async () => {
  const h = harness({ scopes: ['ledger.write'] }), { response } = await h.call('tender_context');
  assert.equal(response.status, 403); assert.match(response.headers.get('WWW-Authenticate'), /ledger.read/); assert.equal(h.calls.length, 0);
});

test('every MCP write requires ledger.write while reads remain usable', async () => {
  const h = harness({ scopes: ['ledger.read'] });
  for (const tool of tools.filter(t => !t.read)) {
    const { value } = await h.call(tool.name, samples[tool.name]);
    assert.equal(value.result.isError, true); assert.match(value.result._meta['mcp/www_authenticate'][0], /insufficient_scope/);
  }
  assert.equal(h.calls.length, 0);
  assert.equal((await h.call('tender_context')).value.result.isError, undefined); assert.equal(h.calls.length, 1);
});

test('unknown MCP tools and invalid arguments return safe errors without reading or saving', async () => {
  const h = harness();
  assert.equal((await h.call('tender_delete_all')).value.result.isError, true);
  assert.equal((await h.call('tender_context', { accessToken: 'synthetic-private' })).value.result.isError, true);
  assert.equal(h.calls.length, 0);
});

test('ledger errors propagate as tool errors and revoked connections include reconnect metadata', async () => {
  for (const status of [409, 403]) {
    const h = harness({ status, body: { error: 'Synthetic ledger error' } }), { value } = await h.call('tender_context');
    assert.equal(value.result.isError, true); assert.deepEqual(value.result.structuredContent, { error: 'Synthetic ledger error' });
    assert.equal(value.result.content[0].text, JSON.stringify(value.result.structuredContent));
    if (status === 403) assert.match(value.result._meta['mcp/www_authenticate'][0], /Reconnect Groo Money/);
    else assert.equal(value.result._meta, undefined);
  }
});
