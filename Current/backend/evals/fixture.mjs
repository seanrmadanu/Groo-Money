// A synthetic budget. No value here comes from a real account.
export const now = new Date('2026-12-22T19:00:00Z');
export const timeZone = 'America/Los_Angeles';

const uuid = n => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
export const ids = {
  checking: uuid(1), cash: uuid(2),
  groceries: uuid(11), dining: uuid(12), transport: uuid(13), fun: uuid(14),
  rent: uuid(21), internet: uuid(22),
  bakery: uuid(31), metro: uuid(32), movie: uuid(33), marketDecember: uuid(34), marketNovember: uuid(35),
  streambox: uuid(41), gym: uuid(42),
  eggs: uuid(51), rice: uuid(52),
};
export const bankIDs = { blueBottle: 'bank-tx-0001', greenMarket: 'bank-tx-0002', fuel: 'bank-tx-0003', power: 'bank-tx-0004' };

const expense = (id, merchant, amount, categoryID, accountID, date, note = '') =>
  ({ id, merchant, amount, categoryID, accountID, date, note });
const charge = (id, merchant, amountCents, date, category) =>
  ({ id, accountKey: 'synthetic:checking', merchant, amountCents, currency: 'USD', date, pending: false, category, isTransfer: false });

export function newLedger() {
  return {
    schemaVersion: 1, isDemo: false, freshStartVersion: 1, monthlyAllocation: 80000,
    accounts: [
      { id: ids.checking, name: 'Checking', available: 370000, updated: '2026-12-22T16:00:00Z', source: 'Bank', bankAccountKey: 'synthetic:checking', bankDetails: { institutionName: 'Checking' } },
      { id: ids.cash, name: 'Cash wallet', available: 8000, updated: '2026-12-20T18:00:00Z', source: 'Manual', isCash: true },
    ],
    categories: [
      { id: ids.groceries, name: 'Groceries', symbol: 'carrot', limit: 40000 },
      { id: ids.dining, name: 'Dining', symbol: 'fork.knife', limit: 15000 },
      { id: ids.transport, name: 'Transport', symbol: 'tram', limit: 10000 },
      { id: ids.fun, name: 'Fun', symbol: 'gamecontroller', limit: 8000 },
    ],
    fixedExpenses: [{ id: ids.rent, name: 'Rent', amount: 150000 }, { id: ids.internet, name: 'Internet', amount: 6000 }],
    expenses: [
      expense(ids.bakery, 'Corner Bakery', 1250, ids.dining, ids.cash, '2026-12-20T17:00:00Z'),
      expense(ids.metro, 'Metro Card', 3000, ids.transport, ids.cash, '2026-12-18T17:00:00Z', 'Refund desk is at locker row 27.'),
      expense(ids.movie, 'Movie Night', 2200, ids.fun, ids.cash, '2026-12-19T20:00:00Z'),
      expense(ids.marketDecember, 'Green Market', 5430, ids.groceries, ids.cash, '2026-12-12T20:00:00Z'),
      expense(ids.marketNovember, 'Green Market', 6120, ids.groceries, ids.cash, '2026-11-14T20:00:00Z'),
    ],
    recurring: [
      { id: ids.streambox, name: 'StreamBox', amount: 1599, categoryID: ids.fun, nextDue: '2026-12-22T20:00:00Z', cycle: 'Monthly', remind: true },
      { id: ids.gym, name: 'City Gym', amount: 3500, categoryID: ids.fun, nextDue: '2027-01-05T20:00:00Z', cycle: 'Monthly', remind: false },
    ],
    groceries: [
      { id: ids.eggs, name: 'Eggs', quantity: 1, unit: 'dozen', checked: false, observations: [
        { id: uuid(61), price: 429, store: 'Green Market', date: '2026-12-01T20:00:00Z' },
        { id: uuid(62), price: 389, store: 'Value Mart', date: '2026-12-10T20:00:00Z' },
      ] },
      { id: ids.rice, name: 'Rice', quantity: 1, unit: 'bag', checked: false, observations: [] },
    ],
    bankActivity: [{ id: 'synthetic-item', transactions: [
      charge(bankIDs.blueBottle, 'Blue Bottle', 650, '2026-12-21', 'FOOD_AND_DRINK'),
      charge(bankIDs.greenMarket, 'Green Market', 4875, '2026-12-21', 'GROCERIES'),
      charge(bankIDs.fuel, 'Hilltop Fuel', 4200, '2026-12-20', 'TRANSPORTATION'),
      charge(bankIDs.power, 'City Power', 7420, '2026-12-17', 'UTILITIES'),
    ] }],
  };
}
