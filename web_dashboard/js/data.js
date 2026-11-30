// Loads the Money app's CSV export from ./data/ and turns it into plain
// in-memory structures. Mirrors the semantics of the Flutter app:
// lib/shared/currency.dart (FX) and AppDatabase.watchBalances (balances).

export const FILES = ['ledgers', 'accounts', 'categories', 'transactions', 'fx_rates'];
export const CURRENCIES = ['UGX', 'USD', 'CAD'];
const DAY_MS = 86400000;

/** 'YYYY-MM-DD' -> integer day number (days since 1970-01-01 UTC). */
export function dayNum(iso) {
  const [y, m, d] = iso.slice(0, 10).split('-').map(Number);
  return Math.round(Date.UTC(y, m - 1, d) / DAY_MS);
}

/** Integer day number -> 'YYYY-MM-DD'. */
export function isoOf(day) {
  return new Date(day * DAY_MS).toISOString().slice(0, 10);
}

export function todayNum() {
  const n = new Date();
  return Math.round(Date.UTC(n.getFullYear(), n.getMonth(), n.getDate()) / DAY_MS);
}

async function fetchCsv(name) {
  // no-store so replacing a CSV and refreshing always shows the new data.
  const res = await fetch(`data/${name}.csv`, { cache: 'no-store' });
  if (!res.ok) throw new Error(`Could not load data/${name}.csv (HTTP ${res.status})`);
  const text = await res.text();
  const parsed = Papa.parse(text.trim(), { header: true, skipEmptyLines: true });
  return parsed.data;
}

const num = (s) => (s === '' || s == null ? null : Number(s));
const bool = (s) => String(s).toLowerCase() === 'true';

/** Port of FxTable: latest rate on/before a day, else the earliest known. */
class FxTable {
  constructor(rows) {
    this.rates = rows
      .map((r) => ({
        day: dayNum(r.date),
        usdUgx: num(r.usd_ugx),
        cadUgx: num(r.cad_ugx),
      }))
      .sort((a, b) => a.day - b.day);
    this.days = this.rates.map((r) => r.day);
  }

  rateOn(day) {
    const d = this.days;
    if (!d.length) return null;
    let lo = 0;
    let hi = d.length - 1;
    let best = -1;
    while (lo <= hi) {
      const mid = (lo + hi) >> 1;
      if (d[mid] > day) hi = mid - 1;
      else {
        best = mid;
        lo = mid + 1;
      }
    }
    return this.rates[best < 0 ? 0 : best];
  }

  /** Port of convertWithRate: pivots through UGX. Null when a rate is missing. */
  convert(amount, from, to, day) {
    if (from === to) return amount;
    const r = this.rateOn(day);
    if (!r) return null;
    let ugx;
    if (from === 'UGX') ugx = amount;
    else if (from === 'USD') ugx = r.usdUgx == null ? null : amount * r.usdUgx;
    else ugx = r.cadUgx == null ? null : amount * r.cadUgx;
    if (ugx == null) return null;
    if (to === 'UGX') return ugx;
    const div = to === 'USD' ? r.usdUgx : r.cadUgx;
    return div ? ugx / div : null;
  }
}

export async function loadData() {
  const raw = {};
  await Promise.all(
    FILES.map(async (f) => {
      raw[f] = await fetchCsv(f);
    }),
  );

  const ledgers = raw.ledgers
    .filter((l) => !bool(l.archived))
    .map((l) => ({ id: l.id, name: l.name, sort: Number(l.sort_order) || 0 }))
    .sort((a, b) => a.sort - b.sort);

  // Account names repeat across ledgers (e.g. "Cash"), so key by ledger+name.
  const accKey = (ledger, name) => `${ledger}|${name}`;
  const accounts = raw.accounts
    .map((a) => ({
      key: accKey(a.ledger, a.name),
      ledger: a.ledger,
      name: a.name,
      type: a.type,
      currency: (a.currency || 'UGX').toUpperCase(),
      opening: Number(a.opening_balance) || 0,
      archived: bool(a.archived),
      sort: Number(a.sort_order) || 0,
    }))
    .sort((a, b) => a.sort - b.sort);
  const accByKey = new Map(accounts.map((a) => [a.key, a]));

  const categories = raw.categories
    .map((c) => ({
      ledger: c.ledger,
      name: c.name,
      kind: c.kind,
      sort: Number(c.sort_order) || 0,
      archived: bool(c.archived),
    }))
    .sort((a, b) => a.sort - b.sort);

  const transactions = raw.transactions.map((t) => {
    const key = accKey(t.ledger, t.account);
    const toKey = t.to_account ? accKey(t.to_ledger || t.ledger, t.to_account) : null;
    return {
      id: t.id,
      ledger: t.ledger,
      date: t.date,
      day: dayNum(t.date),
      kind: t.kind,
      amount: Number(t.amount) || 0,
      account: t.account,
      accKey: key,
      currency: accByKey.get(key)?.currency ?? 'UGX',
      category: t.category || (t.kind === 'transfer' ? '(transfer)' : '(none)'),
      toAccount: t.to_account || '',
      toLedger: t.to_ledger || '',
      toKey,
      toAmount: num(t.to_amount),
      toCurrency: toKey ? accByKey.get(toKey)?.currency ?? 'UGX' : null,
      note: t.note || '',
      excluded: bool(t.exclude_from_report),
    };
  });
  transactions.sort((a, b) => a.day - b.day);

  const fx = new FxTable(raw.fx_rates);
  const latestDay = transactions.length ? transactions[transactions.length - 1].day : todayNum();

  return {
    ledgers,
    accounts,
    accByKey,
    categories,
    transactions,
    fx,
    latestDay,
    counts: Object.fromEntries(FILES.map((f) => [f, raw[f].length])),
  };
}

/**
 * Converted value of a transaction's (source) amount in `cur`, cached per
 * currency on the row. Null if no FX rate exists.
 */
export function valueIn(data, t, cur) {
  const k = `_v${cur}`;
  if (!(k in t)) t[k] = data.fx.convert(t.amount, t.currency, cur, t.day);
  return t[k];
}
