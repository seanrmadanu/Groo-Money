// Local, synthetic baselines. No provider requests, private configuration or deployment.
import assert from 'node:assert/strict';
import { performance } from 'node:perf_hooks';
import { readFile } from 'node:fs/promises';
import { cpus, totalmem, release, platform } from 'node:os';
import { randomUUID } from 'node:crypto';
import { newCloudState, publishLedger, validateLedger, readAppSection, assistantContext, applyAssistantChange, findPurchases } from '../assistant-ledger.mjs';
import { syncItem } from '../transactions.mjs';
import { vaultStorage } from '../vault-storage.mjs';

const template = JSON.parse(await readFile(new URL('../../shared/assistant-funding.json', import.meta.url)));
const now = new Date('2026-11-09T12:00:00Z');
const sampleCount = Math.max(5, Number(process.env.TENDER_BENCHMARK_SAMPLES ?? 7));
assert(Number.isInteger(sampleCount));
const sizes = process.env.TENDER_BENCHMARK_SIZES?.split(',').map(Number) ?? [100, 1000, 10000];
assert(sizes.length && sizes.every(size => Number.isInteger(size) && size >= 2 && size <= 10000));
const uuid = i => `00000000-0000-4000-8000-${i.toString(16).padStart(12, '0')}`;
const output = row => process.stdout.write(JSON.stringify(row) + '\n');
async function measure(operation, records, fixtureBytes, work, verify, prepare = () => undefined) {
  await verify(await work(await prepare()));
  const timings = [];
  for (let sample = 0; sample < sampleCount; sample++) {
    global.gc?.();
    const input = await prepare(); // Copy/setup is excluded unless the operation explicitly includes it.
    const started = performance.now();
    const result = await work(input);
    timings.push(performance.now() - started);
    await verify(result);
  }
  const sorted = [...timings].sort((a,b) => a-b);
  output({ runtime: 'node', operation, records, fixture_bytes: fixtureBytes, samples_ms: timings,
    median_ms: sorted[Math.floor(sorted.length / 2)], p95_ms: sorted[Math.ceil(sorted.length * .95) - 1],
    min_ms: sorted[0], max_ms: sorted.at(-1) });
}
function ledgerFixture(count) {
  const ledger = structuredClone(template.ledger);
  ledger.accounts[0].available = 10_000_000;
  const accountID = ledger.accounts[0].id, categoryID = ledger.categories[0].id;
  ledger.expenses = Array.from({ length: count }, (_,i) => ({ id: uuid(i + 100), merchant: `Benchmark merchant ${i}`,
    amount: 100, categoryID, accountID, date: '2026-11-01T12:00:00Z', note: '' }));
  ledger.bankActivity = [{ id: 'production:benchmark-item', checkedAt: now.toISOString(), transactions: Array.from({length:count}, (_,i) => ({
    id: `production:benchmark-item:${i}`, accountKey: ledger.accounts[0].bankAccountKey, merchant: `Benchmark merchant ${i}`,
    amountCents: 100, currency: 'USD', date: '2026-11-01', pending: false, category: 'GENERAL', isTransfer: false,
  })) }];
  validateLedger(ledger, null, now, template.timeZone);
  return ledger;
}
function memoryStorage() {
  let values = new Map();
  const api = data => ({ get: async key => Array.isArray(key) ? new Map(key.filter(k => data.has(k)).map(k => [k, data.get(k)])) : data.get(key),
    put: async (key,value) => { data.set(key,value); }, delete: async key => { data.delete(key); } });
  return { get: key => api(values).get(key), transaction: async action => {
    const staged = new Map(values); await action(api(staged)); values = staged;
  } };
}

output({ type: 'environment', runtime: 'node', node: process.version, platform: platform(), os: release(),
  cpu: cpus()[0]?.model, processor_count: cpus().length, physical_memory_bytes: totalmem(), samples: sampleCount,
  warmups: 1, sizes, gc_between_samples: Boolean(global.gc), note: 'Host local functions/mock storage and provider pagination; excludes WAN and Cloudflare production latency.' });
for (const count of sizes) {
  const ledger = ledgerFixture(count), bytes = Buffer.byteLength(JSON.stringify(ledger));
  const state = newCloudState('benchmark');
  publishLedger(state, { expectedRevision: 0, timeZone: template.timeZone, ledger }, now);
  await measure('validate_ledger', count, bytes, () => { validateLedger(ledger, null, now, template.timeZone); return ledger; }, l => assert.equal(l.expenses.length, count));
  await measure('publish_phone_ledger', count, bytes, s => publishLedger(s, { expectedRevision:0, timeZone:template.timeZone, ledger }, now), s => assert.equal(s.ledger.expenses.length,count), () => newCloudState('benchmark'));
  await measure('monthly_spending_report', count, bytes, () => readAppSection(state, {section:'report', from:'2026-11-01',to:'2026-11-09'},now), report => {
    assert.equal(report.purchaseCount,count); assert.equal(report.totalCents,count * 100);
  });
  await measure('redacted_context', count, bytes, () => assistantContext(state,now), result => {
    assert.equal(result.accounts.length,1); assert(!JSON.stringify(result).includes('production:checking'));
  });
  await measure('redacted_purchase_page', count, bytes, () => findPurchases(state,{from:'2026-11-01',to:'2026-11-09'}), result => assert.equal(result.purchases.length,Math.min(count,100)));
  await measure('apply_grocery_change', count, bytes, s => applyAssistantChange(s, {
    requestID:randomUUID(), issuedAt:now.toISOString(), expectedRevision:s.revision, kind:'save_grocery',
    arguments:{name:'Synthetic benchmark grocery',quantity:2,unit:'each'},
  },'chatgpt',now), result => assert(result.entityID), () => structuredClone(state));
  const stored = { environment:'production',items:[{id:'benchmark-item',transactions:ledger.bankActivity[0].transactions}],sessions:[] };
  const storedBytes = Buffer.byteLength(JSON.stringify(stored));
  const vault = vaultStorage(memoryStorage(),Buffer.alloc(32,7));
  await vault.save(stored);
  await measure('encrypted_vault_save',count,storedBytes,() => vault.save(stored),() => undefined);
  await measure('encrypted_vault_load',count,storedBytes,() => vault.load(),value => assert.equal(value.items[0].transactions.length,count));
  const incoming = Array.from({length:count},(_,i) => ({transaction_id:String(i),account_id:'checking',amount:1,date:'2026-11-01',name:`Benchmark merchant ${i}`,iso_currency_code:'USD'}));
  await measure('paginated_bank_sync',count,Buffer.byteLength(JSON.stringify(incoming)),() => syncItem({id:'benchmark-item',token:'synthetic-only',transactions:[]},'production',async (_route,args) => {
    const start = Number(args.cursor ?? 0), end = Math.min(start + 500,count);
    return {added:incoming.slice(start,end),modified:[],removed:[],next_cursor:String(end),has_more:end<count};
  }),result => assert.equal(result.transactions.length,count));
}
output({type:'process_memory',runtime:'node',peak_rss_kib:process.resourceUsage().maxRSS,
  note:'Peak process RSS for this complete benchmark run, not per-operation allocation.'});
