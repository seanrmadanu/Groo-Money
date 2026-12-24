import { randomUUID } from 'node:crypto';

// Every amount is a whole number of nano-dollars, so no rounding can lose money.
// $1 per million tokens is 1,000 nano-dollars per token.
export const NANOS = 1_000_000_000;

// Prices belong to the code, not to settings: changing the model without
// changing its price would make the monthly cap wrong. Checked 2026-12-23,
// https://platform.claude.com/docs/en/about-claude/pricing (prompts up to 100K tokens).
export const MODEL = Object.freeze({ id: 'claude-haiku-5-5', inputNanos: 100, cacheWriteNanos: 200, outputNanos: 500 });

// Settings may lower these but can never raise them, so a typing mistake in
// the monthly amount turns paid answers off instead of raising the bill.
export const CEILING = Object.freeze({ monthlyUSD: 25, userDaily: 50, userMonthly: 500, userMinute: 5, networkDaily: 100 });

export function limitsFromEnv(env) {
  if (env.NOVA_ENABLED !== 'on') return null;
  const number = (value, fallback, max) => {
    const parsed = value === undefined || value === '' ? fallback : Number(value);
    return Number.isFinite(parsed) && parsed > 0 && parsed <= max ? parsed : null;
  };
  const monthlyUSD = number(env.NOVA_MONTHLY_USD, null, CEILING.monthlyUSD);
  const userDaily = number(env.NOVA_USER_DAILY, 20, CEILING.userDaily);
  const userMonthly = number(env.NOVA_USER_MONTHLY, 200, CEILING.userMonthly);
  if (monthlyUSD === null || userDaily === null || userMonthly === null) return null;
  const monthNanos = Math.floor(monthlyUSD * NANOS);
  // One day can use at most a fifth of the month, so a bad day can't end the month.
  return { monthNanos, dayNanos: Math.floor(monthNanos / 5), userDaily, userMonthly, userMinute: CEILING.userMinute, networkDaily: CEILING.networkDaily };
}

export function worstCaseNanos(inputTokens, outputTokens) {
  return inputTokens * MODEL.cacheWriteNanos + outputTokens * MODEL.outputNanos;
}
export function actualNanos(usage) {
  const tokens = [usage?.input_tokens, usage?.cache_creation_input_tokens ?? 0, usage?.cache_read_input_tokens ?? 0, usage?.output_tokens];
  if (tokens.some(value => !Number.isSafeInteger(value) || value < 0)) return null;
  return (tokens[0] + tokens[2]) * MODEL.inputNanos + tokens[1] * MODEL.cacheWriteNanos + tokens[3] * MODEL.outputNanos;
}

// One instance for the whole service. Durable Objects run one storage step at a
// time, so two questions can't both take the last of the budget.
export class NovaBudget {
  constructor(ctx) {
    this.ctx = ctx;
    this.sql = ctx.storage.sql;
    this.sql.exec('CREATE TABLE IF NOT EXISTS spend (period TEXT PRIMARY KEY, nanos INTEGER NOT NULL)');
    this.sql.exec('CREATE TABLE IF NOT EXISTS uses (key TEXT PRIMARY KEY, day TEXT NOT NULL, count INTEGER NOT NULL)');
    this.sql.exec('CREATE TABLE IF NOT EXISTS holds (id TEXT PRIMARY KEY, day TEXT NOT NULL, nanos INTEGER NOT NULL)');
  }
  async fetch(request) {
    const route = new URL(request.url).pathname, input = await request.json();
    const result = this.ctx.storage.transactionSync(() => route === '/reserve' ? this.reserve(input) : route === '/settle' ? this.settle(input) : null);
    return Response.json(result ?? { error: 'Unknown operation' }, { status: result ? 200 : 404 });
  }
  count(key) { return this.sql.exec('SELECT count FROM uses WHERE key = ?', key).toArray()[0]?.count ?? 0; }
  spent(period) { return this.sql.exec('SELECT nanos FROM spend WHERE period = ?', period).toArray()[0]?.nanos ?? 0; }
  addSpend(period, nanos) {
    this.sql.exec('INSERT INTO spend VALUES (?, ?) ON CONFLICT(period) DO UPDATE SET nanos = MAX(0, nanos + excluded.nanos)', period, nanos);
  }
  // Takes the most this question could cost before the paid call is made.
  reserve({ owner, network, nanos, limits, now }) {
    const day = new Date(now).toISOString().slice(0, 10), month = day.slice(0, 7);
    const keys = {
      minute: `m:${owner}:${Math.floor(now / 60000)}`, daily: `d:${owner}:${day}`,
      monthly: `M:${owner}:${month}`, network: `n:${network}:${day}`,
    };
    const daily = this.count(keys.daily), monthly = this.count(keys.monthly);
    if (this.count(keys.minute) >= limits.userMinute) return { allowed: false, reason: 'slow_down' };
    if (daily >= limits.userDaily || this.count(keys.network) >= limits.networkDaily) return { allowed: false, reason: 'daily_limit' };
    if (monthly >= limits.userMonthly) return { allowed: false, reason: 'monthly_limit' };
    if (this.spent(month) + nanos > limits.monthNanos || this.spent(day) + nanos > limits.dayNanos) return { allowed: false, reason: 'resting' };
    for (const key of Object.values(keys)) this.sql.exec('INSERT INTO uses VALUES (?, ?, 1) ON CONFLICT(key) DO UPDATE SET count = count + 1', key, day);
    this.addSpend(day, nanos); this.addSpend(month, nanos);
    const id = randomUUID();
    this.sql.exec('INSERT INTO holds VALUES (?, ?, ?)', id, day, nanos);
    // Counters are only needed for the current month.
    const old = new Date(now - 40 * 86400000).toISOString().slice(0, 10);
    this.sql.exec('DELETE FROM uses WHERE day < ?', old);
    this.sql.exec('DELETE FROM holds WHERE day < ?', old);
    return { allowed: true, id, remainingToday: Math.min(limits.userDaily - daily, limits.userMonthly - monthly) - 1 };
  }
  // Replaces the reserved amount with the real one, once. A question that is
  // never settled keeps its full reserved amount, so doubt always counts as spent.
  settle({ id, nanos }) {
    const hold = this.sql.exec('SELECT day, nanos FROM holds WHERE id = ?', id).toArray()[0];
    if (!hold || !Number.isSafeInteger(nanos) || nanos < 0) return { settled: false };
    this.sql.exec('DELETE FROM holds WHERE id = ?', id);
    this.addSpend(hold.day, nanos - hold.nanos); this.addSpend(hold.day.slice(0, 7), nanos - hold.nanos);
    return { settled: true };
  }
}
