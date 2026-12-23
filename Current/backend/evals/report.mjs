const quantile = (values, q) => {
  const sorted = values.toSorted((a, b) => a - b);
  const position = (sorted.length - 1) * q, low = Math.floor(position);
  return sorted[low] + (sorted[Math.ceil(position)] - sorted[low]) * (position - low);
};
const sum = values => values.reduce((total, value) => total + value, 0);
const percent = (part, whole) => `${Math.round(100 * part / whole)}%`;
const groups = { read: 'Reading', write: 'Writing', judgment: 'Judgment', recovery: 'Failure recovery' };

export function summarize({ model, trials, rows, errors }) {
  if (!rows.length) return `# Agent eval: ${model}\n\nNo run finished. ${errors.length} ended in an error.\n`;
  const passed = rows.filter(row => row.passed).length, cost = sum(rows.map(row => row.costUSD));
  const byTask = Map.groupBy(rows, row => row.task);
  const consistent = [...byTask.values()].filter(list => list.every(row => row.passed)).length;
  const line = (name, list) => `| ${name} | ${list.filter(row => row.passed).length} of ${list.length} | ${quantile(list.map(row => row.seconds), 0.5).toFixed(1)} s |`;
  const failures = rows.filter(row => !row.passed);
  return [
    `# Agent eval: ${model}`, '',
    `- Passed: ${passed} of ${rows.length} runs (${percent(passed, rows.length)})`,
    `- Tasks that passed every time: ${consistent} of ${byTask.size}, with ${trials} ${trials === 1 ? 'trial' : 'trials'} each`,
    `- Time per run: ${quantile(rows.map(row => row.seconds), 0.5).toFixed(1)} s median, ${quantile(rows.map(row => row.seconds), 0.9).toFixed(1)} s at the 90th percentile`,
    `- Cost at API list prices: $${cost.toFixed(2)} in total${passed ? `, $${(cost / passed).toFixed(4)} per passed run` : ''}`,
    `- Runs that ended in an error, left out above: ${errors.length}`, '',
    '| Group | Passed | Median time |', '| --- | --- | --- |',
    ...Object.entries(groups).map(([id, name]) => [name, rows.filter(row => row.group === id)]).filter(([, list]) => list.length).map(([name, list]) => line(name, list)), '',
    '| Task | Passed | Median time |', '| --- | --- | --- |',
    ...[...byTask].toSorted(([a], [b]) => a.localeCompare(b)).map(([name, list]) => line(name, list)), '',
    ...(failures.length ? ['## Failures', '', ...failures.map(row => `- ${row.task} #${row.trial}: ${row.problems.join('; ')}`), ''] : []),
  ].join('\n');
}
