import { pick, makeRedactor, safeAccount, resolveTransaction } from './assistant-privacy.mjs';
import { groceryBankPurchaseFields } from './assistant-grocery-edits.mjs';
import { changeLinkedCardArchive } from './assistant-linked-card-archive.mjs';
const stamp = date => date.toISOString().replace(/\.\d{3}Z$/, 'Z');

export function fixedExpensesForMonth(ledger, month) {
  const scoped = ledger.monthlyFixedExpenses?.[month] ?? [];
  const overrides = new Set(scoped.map(f => f.id.toUpperCase()));
  return [...(ledger.fixedExpenses ?? []).filter(f => !overrides.has(f.id.toUpperCase())), ...scoped];
}

export function saveMonthlyFixedExpense(ledger, month, expense) {
  const records = ((ledger.monthlyFixedExpenses ??= {})[month] ??= []);
  const index = records.findIndex(f => f.id === expense.id);
  if (index < 0) records.push(expense);
  else records[index] = expense;
}

const settingsGuidance = {
  profileName: {
    path: ['Settings', 'Profile', 'Edit Name'],
    steps: ['Enter your name and tap Save.'],
  },
  profilePhoto: {
    path: ['Settings', 'Profile', 'Change Profile Photo'],
    steps: ['Choose from Photos, Take Photo if available, or Choose Image File. Adjust the crop and save. For an existing photo, use Adjust Photo or Remove Photo.'],
  },
  reminders: {
    path: ['Settings', 'Bank Updates & Reminders', 'Shopping & recurring reminders'],
    steps: ['Turn the switch on or off. To grant notification access, tap Enable Notifications and approve the iPhone prompt. If permission is already denied, open Groo Money in iPhone Settings and allow notifications there.'],
  },
  bankAccounts: {
    path: ['Settings', 'Accounts & Cash Wallet'],
    steps: ['Tap Import Bank Account via Plaid and follow the bank’s sign-in flow. To repair a connection, open the linked account and tap Reconnect when offered.'],
  },
  cardDesign: {
    path: ['Settings', 'Accounts & Cash Wallet', 'Your card', 'Card design'],
    steps: ['Choose Automatic, Standard display, or a matching design if the catalog offers one.'],
  },
  subscriptionEmails: {
    path: ['Settings', 'Subscription Emails'],
    steps: ['Tap Connect Gmail, review the permission and continue to Google. Use Check Emails to scan a connected inbox or Disconnect beside the address to remove it. You can also paste a notice for review.'],
  },
  aiConnections: {
    path: ['Settings', 'AI Connections'],
    steps: ['Tap Connect next to Claude or ChatGPT and follow the steps, then tap Allow. If you are connecting from a computer, tap Get My Code and type it on the page the computer shows. To stop, tap Connected, then Disconnect or Stop Sharing with All AI.'],
  },
  syncConflict: {
    path: ['Settings', 'AI Connections', 'Choose which budget to keep'],
    steps: ['Compare the two budgets. Tap Keep This Phone’s or Keep the Online Copy, then confirm. Groo Money saves a spare copy of each on the phone first.'],
  },
  archive: {
    path: ['Settings', 'Archive'],
    steps: ['Find the record in its section and tap Restore. For a card, open its archived history first if you want to review it.'],
  },
  backups: {
    path: ['Settings', 'Backup & Restore'],
    steps: ['Tap Save Complete Backup and choose a location in Files. To restore, tap Restore Backup, choose the file and review the confirmation. For reports, open Export for analysis and choose a format.'],
  },
  privacy: {
    path: ['Settings', 'Privacy & Delete Data'],
    steps: ['Choose Wipe My Bank Information or Delete All My Groo Money Data. Review what will be removed and choose whether to save a backup before confirming.'],
  },
  reset: {
    path: ['Settings', 'Privacy & Delete Data', 'Reset App'],
    steps: ['Review the confirmation and choose whether to save a backup before confirming. Reset signs you out of Groo Money.'],
  },
  signOut: {
    path: ['Settings', 'Sign Out'],
    steps: ['Tap Sign Out at the bottom of Settings.'],
  },
  shoppingShortcut: {
    path: ['Settings', 'Quick Actions Shortcut'],
    steps: ['Create a shortcut with Groo Money’s Open Quick Actions action. In iPhone Settings, open Accessibility, Touch, Back Tap, then Double Tap and select the shortcut.'],
  },
};

export function appData(l, query, fail) {
  const clean = makeRedactor(l);
  const section = query.section ?? 'settings', offset = query.offset ?? 0, limit = query.limit ?? 50;
  if (!Number.isInteger(offset) || offset < 0 || !Number.isInteger(limit) || limit < 1 || limit > 100) fail('Use an offset and a limit from 1–100.');
  let rows;
  const named = (o, fields) => ({ ...pick(o, fields), name: clean(o.name) });
  switch (section) {
    case 'settings': return {
      profile: { name: clean(l.profileName), photoSet: Boolean(l.profilePhoto) },
      primaryAccountID: l.primaryAccountID ?? null,
      remindersEnabled: l.appPreferences?.remindersEnabled ?? true,
      guidance: settingsGuidance,
      deviceActions: ['camera', 'photo_upload', 'notification_permission', 'backup_restore', 'bank_linking', 'sign_in', 'privacy_deletion'],
      bankAccess: 'Bank name and saved balance only. No bank credentials, account/card/routing numbers or payments.',
    };
    case 'accounts': rows = l.accounts.filter(a => !a.isArchived).map(a => safeAccount(a, l, clean)); break;
    case 'envelopes': rows = l.categories.map(c => ({ ...named(c, ['id', 'limit', 'assistantLastEdit']), symbol: clean(c.symbol) })); break;
    case 'fixed_expenses': rows = fixedExpensesForMonth(l, query.month).map(f => named(f, ['id', 'amount', 'archivedAt', 'assistantOrigin', 'assistantLastEdit'])); break;
    case 'groceries': rows = (l.groceries ?? []).map(g => ({ ...named(g, ['id', 'quantity', 'checked', 'plannedAt', 'remind', 'purchasedAt', 'expenseID', 'assistantOrigin', 'assistantLastEdit']), ...groceryBankPurchaseFields(g), unit: clean(g.unit), storeName: clean(g.storeName), observations: g.observations.map(p => ({ ...pick(p, ['id', 'price', 'date']), store: clean(p.store) })) })); break;
    case 'recurring': rows = (l.recurring ?? []).map(b => named(b, ['id', 'amount', 'categoryID', 'nextDue', 'cycle', 'remind', 'cancelledAt', 'trialEndsAt', 'renewalAmountUnknown', 'assistantOrigin', 'assistantLastEdit'])); break;
    case 'archive': rows = [
      ...(l.archivedItems?.envelopes ?? []).map(x => ({ kind: 'envelope', ...named(x.category, ['id']) })),
      ...(l.archivedItems?.expenses ?? []).map(x => ({ kind: 'purchase', id: x.expense.id, name: clean(x.expense.merchant), amountCents: x.expense.amount })),
      ...(l.archivedItems?.recurring ?? []).map(x => ({ kind: 'recurring', ...named(x, ['id']) })),
      ...(l.archivedItems?.groceries ?? []).map(x => ({ kind: 'grocery', ...named(x, ['id']) })),
      ...fixedExpensesForMonth(l, query.month).filter(x => x.archivedAt).map(x => ({ kind: 'fixed_expense', month: query.month, ...named(x, ['id']) })),
      ...l.accounts.filter(a => a.isArchived).map(a => ({ kind: 'account', ...safeAccount(a, l, clean) })),
    ]; break;
    case 'receipt': {
      const t = resolveTransaction(l, query.itemID);
      const e = [...l.expenses, ...(l.archivedItems?.expenses ?? []).map(x => x.expense), ...(l.archivedCards ?? []).flatMap(c => c.expenses)]
        .find(x => x.id === query.itemID || (t && x.bankTransactionID === t.id));
      const archivedDetail = (l.archivedCards ?? []).flatMap(c => Object.entries(c.details ?? {})).find(([id]) => id === query.itemID)?.[1];
      return { found: Boolean(e || t), hasAttachment: Boolean(e?.attachment || (t && l.bankTransactionDetails?.[t.id]?.attachments?.length) || archivedDetail?.attachments?.length), items: (e?.receipt?.items ?? []).map(i => ({ ...pick(i, ['id', 'quantity', 'total']), name: clean(i.name) })) };
    }
    default: fail('Choose a supported app section.');
  }
  return { section, total: rows.length, offset, items: rows.slice(offset, offset + limit), nextOffset: offset + limit < rows.length ? offset + limit : null };
}
export function applyAppChange(l, kind, args, origin, now, entityID, h) {
  const { fail, cents, text, account, category, fixed, plan, targetMonth, purchaseMonth } = h;
  const name = (v, max = 80) => { if (!text(v, max)) fail('Provide a valid name.'); return v.trim(); };
  const date = v => { if (!Number.isFinite(Date.parse(v))) fail('Provide a valid date.'); return stamp(new Date(v)); };
  const existing = (list, id) => list.find(x => x.id === id) ?? fail('This item is unavailable.');
  const touch = e => { e.assistantLastEdit = origin; return e; };
  const fallback = () => { let c = l.categories.find(c => c.name.toLowerCase() === 'uncategorized'); if (!c) { c = { id: crypto.randomUUID().toUpperCase(), name: 'Uncategorized', symbol: 'tag', limit: 0 }; l.categories.push(c); } return c.id; };
  let entity, label;
  switch (kind) {
    case 'save_settings':
      return fail('Change settings on the iPhone. Read Groo Money app data for the steps.');
    case 'open_screen':
      if (!['home', 'budgets', 'groceries', 'activity', 'profile', 'accounts', 'updates', 'archive', 'backup', 'privacy', 'ai_connections', 'shopping', 'add_purchase'].includes(args.screen)) fail('Choose a Groo Money screen.');
      l.assistantScreenRequest = { id: entityID, screen: args.screen, createdAt: stamp(now) }; label = 'Screen ready on next phone sync'; break;
    case 'save_envelope': {
      if (!cents(args.allocationCents)) fail('Provide a valid allocation.');
      entity = args.envelopeID ? existing(l.categories, args.envelopeID) : null;
      const values = { name: name(args.name), symbol: name(args.symbol), limit: plan ? (entity?.limit ?? 0) : args.allocationCents };
      if (l.categories.some(c => c.id !== entity?.id && c.name.toLowerCase() === values.name.toLowerCase())) fail('An envelope with this name exists.', 409);
      if (entity) Object.assign(touch(entity), values); else { entity = { id: entityID, ...values, assistantLastEdit: origin }; l.categories.push(entity); }
      if (plan) {
        const id = entity.id.toUpperCase();
        if (args.allocationCents === 0) delete plan.envelopeAllocations[id];
        else plan.envelopeAllocations[id] = args.allocationCents;
      }
      label = 'Envelope saved'; break;
    }
    case 'edit_purchase': {
      entity = existing(l.expenses, args.expenseID);
      const values = {};
      if ((entity.importedFromBank || entity.bankTransactionID) &&
          ['merchant', 'amountCents', 'date', 'note'].some(field => args[field] !== undefined)) {
        fail('Bank purchase details follow the bank. Use categorization or transaction notes.');
      }
      const a = account(l, entity.accountID);
      if (args.merchant !== undefined) values.merchant = name(args.merchant, 200);
      if (args.categoryID !== undefined) values.categoryID = category(l, args.categoryID).id;
      if (args.date !== undefined) {
        values.date = date(args.date);
        if (Date.parse(values.date) > +now) fail('Choose a past purchase date.');
      }
      const month = purchaseMonth(values.date ?? entity.date);
      if (args.fixedExpenseID !== undefined) values.fixedExpenseID = fixed(l, args.fixedExpenseID, month)?.id ?? null;
      else if (entity.fixedExpenseID && month !== purchaseMonth(entity.date) &&
          !fixedExpensesForMonth(l, month).some(f => f.id === entity.fixedExpenseID && !f.archivedAt)) values.fixedExpenseID = null;
      if (args.note !== undefined) {
        if (typeof args.note !== 'string' || args.note.length > 10000) fail('Keep notes under 10,000 characters.');
        values.note = args.note;
      }
      if (args.amountCents !== undefined) {
        if (!cents(args.amountCents, true)) fail('Provide a positive amount.');
        values.amount = args.amountCents;
        if (entity.balanceAppliedAt && entity.balanceRevision === a.balanceRevision && entity.amount !== values.amount) {
          a.available += entity.amount - values.amount;
          a.updated = stamp(now);
        }
      }
      if (!Object.keys(values).length) fail('Choose a purchase field to update.');
      Object.assign(touch(entity), values); label = 'Purchase updated'; break;
    }
    case 'save_receipt_line': {
      const expense = existing(l.expenses, args.expenseID);
      if (!Number.isInteger(args.quantity) || args.quantity < 1 || args.quantity > 999 || !cents(args.totalCents, true)) {
        fail('Provide a receipt quantity from 1–999 and a positive line total.');
      }
      const values = { name: name(args.name, 200), quantity: args.quantity, total: args.totalCents };
      const receipt = expense.receipt ??= { items: [] };
      const items = receipt.items ??= [];
      if (args.lineID !== undefined) {
        entity = items.find(item => item.id === args.lineID) ?? fail('That receipt line is unavailable.');
        Object.assign(entity, values);
      } else {
        entity = { id: entityID, ...values };
        items.push(entity);
      }
      touch(expense); label = 'Receipt line saved'; break;
    }
    case 'save_grocery': {
      l.groceries ??= [];
      if (!Number.isInteger(args.quantity) || args.quantity < 1 || args.quantity > 999) fail('Quantity must be 1–999.');
      entity = args.groceryID ? existing(l.groceries, args.groceryID) : null;
      const values = { name: name(args.name), quantity: args.quantity, unit: name(args.unit, 40) };
      if (entity) Object.assign(touch(entity), values); else { entity = { id: entityID, ...values, checked: false, observations: [], assistantOrigin: origin }; l.groceries.push(entity); }
      if (args.checked !== undefined) { if (entity.expenseID || entity.bankPurchaseID) fail('Edit the linked purchase before changing its grocery status.'); entity.checked = args.checked; }
      if (args.storeName === null) delete entity.storeName;
      else if (args.storeName !== undefined) entity.storeName = name(args.storeName);
      if (args.plannedAt !== undefined) entity.plannedAt = args.plannedAt === null ? null : date(args.plannedAt);
      if (args.remind !== undefined) entity.remind = args.remind;
      label = 'Grocery saved'; break;
    }
    case 'grocery_price':
      entity = existing(l.groceries ?? [], args.groceryID);
      if (!cents(args.priceCents, true)) fail('Provide a positive unit price.');
      entity.observations.push({ id: entityID, price: args.priceCents, store: name(args.storeName), date: date(args.date) }); touch(entity); label = 'Grocery price recorded'; break;
    case 'save_offline_account': {
      entity = args.accountID ? account(l, args.accountID) : null;
      if (entity?.bankAccountKey) fail('AI cannot edit a linked bank balance or connection.');
      if (!Number.isSafeInteger(args.balanceCents) || Math.abs(args.balanceCents) > 99_999_999_999) fail('Provide a valid balance.');
      const values = { name: name(args.name), available: args.balanceCents, updated: stamp(now), snapshotAt: stamp(now), balanceRevision: crypto.randomUUID().toUpperCase() };
      if (entity) Object.assign(touch(entity), values);
      else { if (args.isCash && l.accounts.some(a => !a.isArchived && a.isCash)) fail('Update the existing cash wallet.', 409); entity = { id: entityID, ...values, isCash: args.isCash, source: 'Manual', assistantOrigin: origin }; l.accounts.push(entity); }
      label = 'Offline balance saved'; break;
    }
    case 'archive_item': {
      const a = l.archivedItems ??= { envelopes: [], expenses: [], recurring: [], groceries: [] }, { itemKind, itemID, action } = args;
      if (!['archive', 'restore'].includes(action)) fail('Choose archive or restore.');
      const restore = action === 'restore';
      if (itemKind === 'fixed_expense') {
        entity = { ...existing(fixedExpensesForMonth(l, targetMonth), itemID) };
        if (restore) delete entity.archivedAt;
        else entity.archivedAt = stamp(now);
        saveMonthlyFixedExpense(l, targetMonth, touch(entity));
      }
      else if (itemKind === 'account') {
        entity = existing(l.accounts, itemID);
        if (entity.bankAccountKey) changeLinkedCardArchive(l, entity, restore, { fail, fallback });
        else if (!restore) {
          if (entity.isArchived) fail('Account is already archived.', 409);
          const expenses = l.expenses.filter(e => e.accountID === itemID), ids = new Set(expenses.map(e => e.id));
          const groceries = l.groceries.filter(g => ids.has(g.expenseID));
          (l.archivedCards ??= []).push({ id: itemID, expenses, groceries, recurring: [], bankItems: [], details: {} });
          l.expenses = l.expenses.filter(e => !ids.has(e.id)); l.groceries = l.groceries.filter(g => !ids.has(g.expenseID));
          if (l.primaryAccountID === itemID) delete l.primaryAccountID;
        } else {
          if (!entity.isArchived) fail('Account is already active.', 409);
          const history = l.archivedCards?.find(c => c.id === itemID);
          if (history) {
            for (const e of history.expenses) {
              if (l.expenses.some(x => x.id === e.id || (e.bankTransactionID && x.bankTransactionID === e.bankTransactionID))) fail('A saved purchase already exists.', 409);
              if (!l.categories.some(c => c.id === e.categoryID)) e.categoryID = fallback(); l.expenses.push(e);
            }
            for (const b of history.recurring) if (!l.recurring.some(x => x.id === b.id)) { if (!l.categories.some(c => c.id === b.categoryID)) b.categoryID = fallback(); l.recurring.push(b); }
            for (const g of history.groceries) if (!l.groceries.some(x => x.id === g.id)) l.groceries.push(g);
            // Offline accounts must never carry imported bank records.
            if (history.bankItems?.some(i => i.transactions.length) || Object.keys(history.details ?? {}).length) fail('Restore this historical linked account inside Groo Money.');
            l.archivedCards = l.archivedCards.filter(c => c.id !== itemID);
          }
        }
        entity.isArchived = !restore; touch(entity);
      }
      else if (itemKind === 'purchase') {
        if (!restore) {
          entity = existing(l.expenses, itemID); const acct = existing(l.accounts, entity.accountID), reversedBalance = Boolean(entity.balanceAppliedAt && entity.balanceRevision === acct.balanceRevision);
          a.expenses.push({ expense: structuredClone(entity), reversedBalance, groceryLinks: structuredClone(l.groceries.filter(g => g.expenseID === itemID)) });
          l.expenses = l.expenses.filter(e => e.id !== itemID); if (reversedBalance) { acct.available += entity.amount; acct.updated = stamp(now); }
          for (const g of l.groceries.filter(g => g.expenseID === itemID)) {
            delete g.expenseID;
            if (!g.bankPurchaseID) { delete g.purchasedAt; g.checked = false; }
          }
        } else {
          const saved = a.expenses.find(e => e.expense.id === itemID) ?? fail('Archived purchase is unavailable.'); entity = saved.expense;
          const acct = account(l, entity.accountID);
          if (l.expenses.some(e => e.id === itemID || (entity.bankTransactionID && e.bankTransactionID === entity.bankTransactionID))) fail('Purchase already exists.', 409);
          if (!l.categories.some(c => c.id === entity.categoryID)) entity.categoryID = fallback();
          if (saved.reversedBalance && entity.balanceRevision === acct.balanceRevision) { acct.available -= entity.amount; acct.updated = stamp(now); } else delete entity.balanceAppliedAt;
          for (const link of saved.groceryLinks) {
            const g = l.groceries.find(g => g.id === link.id && !g.expenseID);
            if (g) Object.assign(g, pick(link, g.bankPurchaseID ? ['expenseID'] : ['expenseID', 'purchasedAt', 'checked']));
          }
          l.expenses.push(touch(entity)); a.expenses = a.expenses.filter(e => e.expense.id !== itemID);
        }
      } else if (itemKind === 'envelope') {
        if (!restore) {
          entity = existing(l.categories, itemID);
          const expenseIDs = l.expenses.filter(e => e.categoryID === itemID).map(e => e.id), recurringIDs = l.recurring.filter(b => b.categoryID === itemID).map(b => b.id);
          l.categories = l.categories.filter(c => c.id !== itemID);
          const fallbackID = expenseIDs.length || recurringIDs.length ? fallback() : null;
          for (const e of l.expenses) if (expenseIDs.includes(e.id)) e.categoryID = fallbackID;
          for (const b of l.recurring) if (recurringIDs.includes(b.id)) b.categoryID = fallbackID;
          a.envelopes.push({ category: entity, expenseIDs, recurringIDs, fallbackID });
        } else {
          const saved = a.envelopes.find(e => e.category.id === itemID) ?? fail('Archived envelope is unavailable.'); entity = saved.category;
          if (l.categories.some(c => c.id === itemID)) fail('Envelope already exists.', 409);
          l.categories.push(touch(entity));
          for (const e of l.expenses) if (saved.expenseIDs.includes(e.id) && e.categoryID === saved.fallbackID) e.categoryID = itemID;
          for (const b of l.recurring) if (saved.recurringIDs.includes(b.id) && b.categoryID === saved.fallbackID) b.categoryID = itemID;
          a.envelopes = a.envelopes.filter(e => e.category.id !== itemID);
        }
      } else {
        const key = { grocery: 'groceries', recurring: 'recurring' }[itemKind]; if (!key) fail('Choose a supported archive category.');
        entity = existing(restore ? a[key] : l[key], itemID);
        if (restore) {
          if (l[key].some(x => x.id === itemID)) fail('Item already exists.', 409);
          if (key === 'recurring' && !l.categories.some(c => c.id === entity.categoryID)) entity.categoryID = fallback();
          if (key === 'groceries') {
            const hadManual = Boolean(entity.expenseID);
            const manual = l.expenses.find(e => e.id === entity.expenseID);
            if (!manual) delete entity.expenseID;
            if (entity.bankPurchaseID && !(l.bankActivity ?? []).some(batch => batch.transactions.some(t => t.id === entity.bankPurchaseID && !t.pending && !t.isTransfer && t.currency === 'USD' && t.amountCents > 0 && l.accounts.some(a => !a.isArchived && a.bankAccountKey === t.accountKey)))) {
              delete entity.bankPurchaseID;
              if (manual) entity.purchasedAt = manual.date;
              else { delete entity.purchasedAt; entity.checked = false; }
            } else if (!entity.bankPurchaseID && hadManual && !manual) {
              delete entity.purchasedAt;
              entity.checked = false;
            }
          }
          l[key].push(touch(entity)); a[key] = a[key].filter(x => x.id !== itemID);
        } else { a[key].push(entity); l[key] = l[key].filter(x => x.id !== itemID); }
      }
      label = restore ? 'Item restored' : 'Item moved to Archive'; break;
    }
    default: fail('This action is not supported.');
  }
  return { entity, label };
}

export function spendingEntries(l, zone, bankDate) {
  const active = new Set(l.accounts.filter(a => !a.isArchived).map(a => a.id));
  const byKey = new Map(l.accounts.filter(a => active.has(a.id)).map(a => [a.bankAccountKey, a.id]));
  const excluded = new Set((l.archivedItems?.expenses ?? []).map(x => x.expense.bankTransactionID).filter(Boolean));
  const manual = l.expenses;
  const linked = new Set(manual.map(e => e.bankTransactionID).filter(Boolean));
  const dayFormatter = new Intl.DateTimeFormat('en-CA', { timeZone: zone, year: 'numeric', month: '2-digit', day: '2-digit' });
  const localDay = date => dayFormatter.format(new Date(date));
  const normalized = name => name.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase().replace(/[^\p{L}\p{N}]/gu, '');
  const bank = (l.bankActivity ?? []).flatMap(i => i.transactions).filter(t => byKey.has(t.accountKey) && !t.pending && !t.isTransfer && t.currency === 'USD' && t.amountCents > 0 && !excluded.has(t.id) && !linked.has(t.id));
  // Count matching identities once. Repeated full-history scans and formatter
  // construction made an ordinary mixed bank/manual report quadratic.
  const key = (account, amount, day, merchant) => JSON.stringify([account, amount, day, normalized(merchant)]);
  const manualCounts = new Map(), bankCounts = new Map(), receiptDates = new Map();
  const amountKey = (account, amount) => JSON.stringify([account, amount]);
  for (const e of manual) if (!e.bankTransactionID) {
    const id = key(e.accountID, e.amount, localDay(e.date), e.merchant);
    manualCounts.set(id, (manualCounts.get(id) ?? 0) + 1);
    const amount = amountKey(e.accountID, e.amount);
    if (!receiptDates.has(amount)) receiptDates.set(amount, []);
    receiptDates.get(amount).push(Date.parse(e.date));
  }
  const bankKeys = bank.map(t => key(byKey.get(t.accountKey), t.amountCents, t.date, t.merchant));
  for (const id of bankKeys) bankCounts.set(id, (bankCounts.get(id) ?? 0) + 1);
  return [...manual.filter(e => e.bankPaymentPending !== true).map(e => ({ amount: e.amount, date: e.date, categoryID: e.categoryID, fixedExpenseID: e.fixedExpenseID })),
    ...bank.filter((_t, i) => !(manualCounts.get(bankKeys[i]) === 1 && bankCounts.get(bankKeys[i]) === 1)).map(t => {
      const date = bankDate(t.date, zone);
      const candidates = receiptDates.get(amountKey(byKey.get(t.accountKey), t.amountCents)) ?? [];
      const ambiguous = candidates.some(receipt => Math.abs(receipt - Date.parse(date)) < 4 * 86400000);
      return { amount: t.amountCents, date, categoryID: ambiguous ? undefined : bankEnvelope(l.categories, t.category) };
    })];
}

function bankEnvelope(categories, bankCategory) {
  const source = String(bankCategory ?? '').toUpperCase();
  let symbol;
  if (source.includes('GROCERIES')) symbol = 'carrot';
  else if (source.startsWith('FOOD_AND_DRINK')) symbol = 'cup.and.saucer';
  else if (source.startsWith('TRANSPORTATION') || source.startsWith('TRAVEL')) symbol = 'tram';
  else if (source.startsWith('RENT_AND_UTILITIES')) symbol = 'house';
  else if (source.startsWith('MEDICAL') || source.startsWith('PERSONAL_CARE')) symbol = 'heart';
  else if (source.startsWith('GENERAL_MERCHANDISE')) symbol = 'bag';
  if (!symbol) return;
  const matches = categories.filter(c => c.symbol === symbol);
  if (matches.length === 1) return matches[0].id;
}
