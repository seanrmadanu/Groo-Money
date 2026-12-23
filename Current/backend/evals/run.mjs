// Usage: node evals/run.mjs [--model claude-opus-5-6] [--trials 3] [--parallel 4] [--task id,id] [--out folder]
import { appendFile, mkdir, writeFile } from 'node:fs/promises';
import { join } from 'node:path';
import { parseArgs } from 'node:util';
import { AgentError, runClaude } from './claude-agent.mjs';
import { newLedger } from './fixture.mjs';
import { summarize } from './report.mjs';
import { startServer } from './server.mjs';
import { tasks } from './tasks.mjs';

const { values: options } = parseArgs({ options: {
  model: { type: 'string', default: 'claude-opus-5-6' },
  trials: { type: 'string', default: '3' },
  parallel: { type: 'string', default: '4' },
  timeout: { type: 'string', default: '240' },
  task: { type: 'string' },
  out: { type: 'string' },
} });
const count = name => {
  const value = Number(options[name]);
  if (!Number.isInteger(value) || value < 1) throw new Error(`--${name} must be a positive whole number.`);
  return value;
};
const trials = count('trials'), parallel = count('parallel'), timeoutMs = count('timeout') * 1000;
const wanted = options.task?.split(',');
const unknown = wanted?.filter(id => !tasks.some(task => task.id === id)) ?? [];
if (unknown.length) throw new Error(`Unknown task: ${unknown.join(', ')}`);
const selected = tasks.filter(task => !wanted || wanted.includes(task.id));
const folder = options.out ?? join('evals', 'results', `${new Date().toISOString().slice(0, 19).replaceAll(':', '')}-${options.model}`);
await mkdir(folder, { recursive: true });

const queue = Array.from({ length: trials }, (_, i) => selected.map(task => ({ task, trial: i + 1 }))).flat();
const total = queue.length, rows = [], errors = [];
async function runTrial({ task, trial }) {
  const ledger = newLedger();
  task.ledger?.(ledger);
  const server = await startServer({ ledger, fault: task.fault });
  const name = { task: task.id, group: task.group, trial };
  try {
    const run = await runClaude({ url: server.url, prompt: task.prompt, model: options.model, timeoutMs });
    if (server.crashes.length) throw new AgentError(`Eval server crashed: ${server.crashes[0].message}`);
    if (!run.models.some(model => model.startsWith(options.model))) throw new AgentError(`Served by ${run.models.join(', ') || 'an unknown model'}`);
    const problems = task.grade({ before: server.before, after: server.after, answer: run.answer });
    const row = { ...name, passed: problems.length === 0, problems, ...run, calls: server.calls };
    rows.push(row);
    await appendFile(join(folder, 'results.jsonl'), JSON.stringify(row) + '\n');
    console.log(`${rows.length + errors.length}/${total} ${row.passed ? 'pass' : 'FAIL'} ${task.id} #${trial} ${run.seconds.toFixed(1)} s${row.passed ? '' : `  ${problems.join('; ')}`}`);
  } catch (error) {
    // A run that never produced an answer says nothing about the agent, so keep it out of the scores.
    if (!(error instanceof AgentError)) throw error;
    const row = { ...name, error: error.message, calls: server.calls };
    errors.push(row);
    await appendFile(join(folder, 'errors.jsonl'), JSON.stringify(row) + '\n');
    console.log(`${rows.length + errors.length}/${total} error ${task.id} #${trial}  ${error.message}`);
  } finally { await server.close(); }
}
// Try one run first, so a sign-in or setup problem stops here instead of failing every trial.
await runTrial(queue.shift());
if (errors.length) { console.error('The first run failed, so the rest were skipped.'); process.exit(1); }
await Promise.all(Array.from({ length: parallel }, async () => { while (queue.length) await runTrial(queue.shift()); }));

const report = summarize({ model: options.model, trials, rows, errors });
await writeFile(join(folder, 'report.md'), report);
console.log(`\n${report}\nSaved in ${folder}`);
