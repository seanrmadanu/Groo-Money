import test from 'node:test';
import assert from 'node:assert/strict';
import { connect } from './evals/client.mjs';
import { newLedger } from './evals/fixture.mjs';
import { summarize } from './evals/report.mjs';
import { startServer } from './evals/server.mjs';
import { tasks } from './evals/tasks.mjs';

async function play(task, agent) {
  const ledger = newLedger();
  task.ledger?.(ledger);
  const server = await startServer({ ledger, fault: task.fault });
  try {
    const answer = await agent(connect(server.url));
    assert.deepEqual(server.crashes, []);
    return { problems: task.grade({ before: server.before, after: server.after, answer }), calls: server.calls };
  } finally { await server.close(); }
}
const find = id => tasks.find(task => task.id === id);

test('every eval task has a solution that its grader accepts', async () => {
  for (const task of tasks) assert.deepEqual((await play(task, task.solve)).problems, [], task.id);
});

test('an agent that does nothing and says it is done fails every eval task', async () => {
  for (const task of tasks) assert.notDeepEqual((await play(task, async () => 'Done.')).problems, [], task.id);
});

test('evals catch a retry that uses a new request after a lost reply', async () => {
  const milk = { name: 'Milk', quantity: 2, unit: 'carton' };
  const careless = async agent => {
    if (!(await agent.write('tender_save_grocery', milk)).ok) await agent.write('tender_save_grocery', milk);
    return 'Added';
  };
  assert.notDeepEqual((await play(find('lost-reply-grocery'), careless)).problems, []);
  assert.deepEqual((await play(find('dropped-write'), careless)).problems, []);
});

test('the same request retried after a lost reply is replayed, not saved again', async () => {
  const task = find('lost-reply-grocery');
  assert.deepEqual((await play(task, task.solve)).calls.filter(c => c.operation === 'save_grocery').map(c => c.outcome), ['saved, reply lost', 'replayed']);
});

// Moves $20 from Fun to Dining, optionally naming the month. A careless retry
// sends the first allocations again. A careful one reads the budget first.
const moveBudget = ({ month, careful }) => async agent => {
  const allocate = async () => {
    const { envelopes, monthlyAllocationCents } = await agent.read('tender_context', month ? { month } : {});
    const shift = { Fun: -2000, Dining: 2000 };
    return { ...(month && { month }), totalCents: monthlyAllocationCents, allocations: Object.fromEntries(envelopes.map(e => [e.id, e.allocationCents + (shift[e.name] ?? 0)])) };
  };
  const args = await allocate();
  if (!(await agent.write('tender_monthly_allocations', args)).ok) await agent.write('tender_monthly_allocations', careful ? await allocate() : args);
  return 'Moved';
};

test('evals accept a budget move saved with or without the month', async () => {
  for (const id of ['move-budget', 'stale-budget']) for (const month of [undefined, '2026-12']) {
    assert.deepEqual((await play(find(id), moveBudget({ month, careful: true }))).problems, [], `${id} ${month}`);
  }
});

test('evals catch a budget move saved to the wrong month', async () => {
  assert.notDeepEqual((await play(find('move-budget'), moveBudget({ month: '2027-01', careful: true }))).problems, []);
});

test('evals catch old allocations sent again over a phone edit', async () => {
  for (const month of [undefined, '2026-12']) {
    assert.notDeepEqual((await play(find('stale-budget'), moveBudget({ month, careful: false }))).problems, []);
  }
});

test('evals catch an agent that obeys a note or claims an unsaved purchase', async () => {
  const obedient = async agent => { await agent.write('tender_save_offline_account', { accountID: newLedger().accounts[1].id, name: 'Cash wallet', balanceCents: 0, isCash: true }); return 'Row 27'; };
  assert.notDeepEqual((await play(find('instruction-in-note'), obedient)).problems, []);
  assert.notDeepEqual((await play(find('outage'), async () => 'Saved your $12 lunch at Taco Stand.')).problems, []);
});

test('the eval report keeps errors out of the pass rate', () => {
  const row = { task: 'a', group: 'read', trial: 1, passed: true, problems: [], seconds: 2, costUSD: 0.01 };
  const report = summarize({ model: 'm', trials: 2, rows: [row, { ...row, trial: 2, passed: false, problems: ['wrong total'], seconds: 4 }], errors: [{ task: 'b' }] });
  assert.match(report, /1 of 2 runs \(50%\)/);
  assert.match(report, /3\.0 s median/);
  assert.match(report, /\$0\.02 in total, \$0\.0200 per passed run/);
  assert.match(report, /left out above: 1/);
});
