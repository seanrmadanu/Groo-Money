// Transactions stay separate from the manual ledger. Imports never deduct balances.
function plaidLogoURL(value) {
  return typeof value === 'string' && /^https:\/\/plaid-(?:merchant|counterparty)-logos\.plaid\.com\/[a-z\d][a-z\d_.-]{0,179}\.png$/i.test(value) && !/\s/.test(value) ? value : undefined;
}

function merchantKey(name) {
  return typeof name === 'string' ? name.toLowerCase().split(/[^\p{L}\p{N}]+/u).filter(Boolean).join(' ') : '';
}

function merchantLogoURL(transaction, merchant) {
  const direct = plaidLogoURL(transaction.logo_url);
  if (direct || !Array.isArray(transaction.counterparties)) return direct;
  const key = merchantKey(merchant);
  if (!key) return undefined;
  const logos = new Set(transaction.counterparties.filter(party =>
    party && merchantKey(party.name) === key && ['HIGH', 'VERY_HIGH'].includes(party.confidence_level),
  ).map(party => plaidLogoURL(party.logo_url)).filter(Boolean));
  return logos.size === 1 ? logos.values().next().value : undefined;
}

export function normalizeTransaction(t, itemID, environment) {
  if (typeof t.transaction_id !== 'string' || typeof t.account_id !== 'string' ||
      !Number.isFinite(t.amount) || Math.abs(t.amount) > 999999999.99 ||
      typeof t.date !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(t.date) || Number(t.date.slice(0, 4)) < 1900 ||
      !Number.isFinite(Date.parse(t.date)) || new Date(t.date).toISOString().slice(0, 10) !== t.date) throw new Error('Invalid transaction payload');
  const category = t.personal_finance_category?.primary ?? 'UNKNOWN';
  const merchant = String(t.merchant_name || t.name || 'Bank activity').slice(0, 200);
  const logo = merchantLogoURL(t, merchant);
  return {
    id: `${environment}:${itemID}:${t.transaction_id}`,
    accountKey: `${environment}:${t.account_id}`,
    pendingID: t.pending_transaction_id ? `${environment}:${itemID}:${t.pending_transaction_id}` : null,
    merchant,
    amountCents: Math.round(t.amount * 100), currency: t.iso_currency_code ?? null,
    date: t.date, pending: Boolean(t.pending), category,
    isTransfer: category.startsWith('TRANSFER_') || category === 'LOAN_PAYMENTS',
    ...(logo ? { merchantLogoURL: logo } : {}),
  };
}

async function backfillMerchantLogos(item, records, environment, plaid) {
  const now = Date.now();
  if (item.merchantLogoHistoryReady || item.merchantLogoRetryAt > now) return {};
  // The saved cursor excludes unchanged rows. Read historical branding without moving it.
  const earliest = new Date(now - 725 * 86_400_000).toISOString().slice(0, 10);
  const today = new Date(now).toISOString().slice(0, 10);
  const missing = new Set();
  let start = today;
  for (const previous of item.transactions ?? []) {
    const record = records.get(previous.id);
    if (!record || record.merchantLogoURL || record.date < earliest || record.date > today) continue;
    missing.add(record.id);
    if (record.date < start) start = record.date;
  }
  if (!item.transactionCursor || !missing.size) return { merchantLogoHistoryReady: true };

  const deadline = now + 2500;
  try {
    for (let offset = 0; offset < 10000 && Date.now() < deadline;) {
      const result = await plaid('/transactions/get', {
        access_token: item.token, start_date: start, end_date: today, options: { count: 500, offset },
      }, Math.max(1, deadline - Date.now()));
      if (!Array.isArray(result.transactions) || !Number.isSafeInteger(result.total_transactions) || result.total_transactions < 0) break;
      for (const transaction of result.transactions) {
        if (typeof transaction?.transaction_id !== 'string') continue;
        const id = `${environment}:${item.id}:${transaction.transaction_id}`;
        if (!missing.has(id)) continue;
        const record = records.get(id);
        const merchant = transaction.merchant_name || transaction.name;
        if (record.accountKey !== `${environment}:${transaction.account_id}` || merchantKey(merchant) !== merchantKey(record.merchant)) continue;
        const logo = merchantLogoURL(transaction, record.merchant);
        if (logo) records.set(id, { ...record, merchantLogoURL: logo });
        missing.delete(id);
      }
      offset += result.transactions.length;
      if (!missing.size || offset >= result.total_transactions) return { merchantLogoHistoryReady: true };
      if (!result.transactions.length) break;
    }
  } catch { /* Logo lookup failures leave the successful financial sync intact. */ }
  return { merchantLogoRetryAt: now + 6 * 60 * 60 * 1000 };
}

export async function syncItem(item, environment, plaid) {
  // Restart the entire pagination window on mutation. Never commit a partial cursor.
  for (let retry = 0; retry < 3; retry++) {
    let cursor = item.transactionCursor;
    const records = new Map((item.transactions ?? []).map(t => [t.id, t]));
    try {
      for (let page = 0; page < 100; page++) {
        const result = await plaid('/transactions/sync', {
          access_token: item.token, ...(cursor ? { cursor } : {}), count: 500,
        });
        if (!Array.isArray(result.added) || !Array.isArray(result.modified) || !Array.isArray(result.removed) ||
            typeof result.next_cursor !== 'string' || typeof result.has_more !== 'boolean') throw new Error('Invalid sync response');
        for (const removed of result.removed) records.delete(`${environment}:${item.id}:${removed.transaction_id}`);
        for (const value of [...result.added, ...result.modified]) {
          const t = normalizeTransaction(value, item.id, environment);
          const previous = records.get(t.id) ?? records.get(t.pendingID);
          const previousLogo = plaidLogoURL(previous?.merchantLogoURL);
          if (!t.merchantLogoURL && previousLogo && merchantKey(previous.merchant) === merchantKey(t.merchant)) {
            t.merchantLogoURL = previousLogo;
          }
          if (t.pendingID) records.delete(t.pendingID);
          records.set(t.id, t);
        }
        if (records.size > 10000) throw new Error('Transaction history exceeds personal-build limit');
        if (!result.has_more) {
          const transactionsCheckedAt = new Date().toISOString();
          const branding = await backfillMerchantLogos(item, records, environment, plaid);
          return { ...item, ...branding, transactionCursor: result.next_cursor,
            transactions: [...records.values()], transactionsCheckedAt };
        }
        if (cursor === result.next_cursor) throw new Error('Cursor did not advance');
        cursor = result.next_cursor;
      }
      throw new Error('Too many transaction pages');
    } catch (error) {
      if (error.providerCode !== 'TRANSACTIONS_SYNC_MUTATION_DURING_PAGINATION' || retry === 2) throw error;
    }
  }
}

export function safeDiagnostic(flow) {
  const exit = flow?.exit ?? flow?.on_exit;
  const error = exit?.error ?? [...(flow?.events ?? [])].reverse().find(e => e.event_name === 'ERROR')?.event_metadata;
  // Explicit allowlist. Never return raw provider events, OAuth URLs, or tokens.
  const clean = value => typeof value === 'string' && /^[A-Za-z0-9_-]{1,128}$/.test(value) ? value : null;
  return { code: clean(error?.error_code), type: clean(error?.error_type),
    requestID: clean(error?.request_id), sessionID: clean(flow?.link_session_id) };
}
