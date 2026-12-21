// Read only trial JSONL on stdin. Warmups and pilots count toward usage but never enter the pairs.
import { readFileSync } from 'node:fs';

const rows = readFileSync(0, 'utf8').split('\n').filter(line => line.startsWith('{')).map(line => JSON.parse(line));
const measured = rows.filter(row => row.block > 0);
const count = (rows, field) => rows.reduce((tally, row) => {
  const key = row[field] ?? 'unknown';
  tally[key] = (tally[key] ?? 0) + 1;
  return tally;
}, Object.create(null));
const known = (rows, field) => rows.map(row => row[field]).filter(Number.isFinite);
const sum = (rows, field) => {
  const values = known(rows, field);
  return values.length ? values.reduce((a, b) => a + b, 0) : null;
};
function rank(values, fraction = 0.5) {
  return values.slice().sort((a, b) => a - b)[Math.ceil(values.length * fraction) - 1] ?? null;
}
const times = values => [rank(values), rank(values, 0.9)];
function usage(tasks) {
  const attempts = tasks.flatMap(row => row.attempts);
  const writer = attempts.filter(a => a.route === 'gpt');
  const picker = attempts.filter(a => a.route !== 'gpt');
  const shadow = picker.filter(a => a.disagreed != null);
  return {
    tasks: count(tasks, 'outcome'), attempts: count(attempts, 'terminal'),
    plan: writer.length, planReported: known(writer, 'input').length, planInput: sum(writer, 'input'), planOutput: sum(writer, 'output'),
    cached: sum(writer, 'cached'), cacheReports: known(writer, 'cached').length, writes: sum(writer, 'written'),
    decisions: picker.length, pickerInput: sum(picker, 'input'), pickerOutput: sum(picker, 'output'),
    charges: known(picker, 'cost').length, usd: sum(picker, 'cost')?.toFixed(9),
    blocked: times(known(picker, 'blockedMs')), late: shadow.length, disagreed: shadow.filter(a => a.disagreed).length,
  };
}
const projection = measured.some(row => row.variant === 'projection');
if (projection) console.log('HISTORICAL PROJECTION ONLY — not new runs or charges');
else {
  console.log('all', JSON.stringify(usage(rows)));
  console.log('measured', JSON.stringify(usage(measured)));
}
for (const path of ['jev', 'clef-flash', 'gpt']) {
  const tasks = measured.filter(row => row.path === path);
  if (!tasks.length) continue;
  const groups = new Map();
  for (const row of tasks) {
    const id = `${row.block}:${row.index}:${row.job}`;
    const pair = groups.get(id) ?? [];
    const side = row.variant === 'base' ? 0 : 1;
    if (pair[side]) throw Error('Repeated measurement: use one paired run at a time');
    pair[side] = row;
    groups.set(id, pair);
  }
  const pairs = [...groups.values()].filter(([a, b]) => a?.outcome === 'correct' && b?.outcome === 'correct');
  console.log(path, projection ? 'projected pairs' : 'correct pairs', pairs.length, '/', groups.size);
  if (tasks.some(row => ['route', 'projection'].includes(row.variant))) {
    for (const [a, b] of pairs) {
      const calls = row => row.attempts.map(t => t.route + ':' + (t.terminal ?? 'unknown')).join(',');
      console.log(a.index, a.job, 'first/goal ms', `${a.firstMs}/${a.goalMs}`, '→', `${b.firstMs}/${b.goalMs}`, calls(a), '→', calls(b));
    }
    if (pairs.length !== groups.size) console.log('Unpaired or unsuccessful tasks count toward usage, not timing.');
  }
  for (const field of ['firstMs', 'goalMs']) {
    const changes = pairs.map(([a, b]) => b[field] - a[field]);
    if (!changes.every(Number.isFinite)) throw Error('Missing time on correct response');
    const blocks = [...new Set(tasks.map(row => row.block))].sort().map(block => rank(changes.filter((_, i) => pairs[i][0].block === block)));
    console.log(field, ...[0, 1].map(side => times(pairs.map(pair => pair[side][field]))), 'paired', rank(changes), 'blocks', blocks,
      'faster', changes.filter(x => x < 0).length);
  }
  for (const name of new Set(tasks.map(t => t.variant))) {
    console.log(name, JSON.stringify(usage(tasks.filter(t => t.variant === name))));
  }
}
