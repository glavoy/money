// Pure aggregation helpers: date ranges, buckets, filtering, totals, balances.
import { dayNum, isoOf, todayNum, valueIn } from './data.js';

export const MONTHS = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
export const WEEKDAYS = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

const ymd = (day) => {
  const d = new Date(day * 86400000);
  return { y: d.getUTCFullYear(), m: d.getUTCMonth(), d: d.getUTCDate(), wd: (d.getUTCDay() + 6) % 7 };
};
const utcDay = (y, m, d) => Math.round(Date.UTC(y, m, d) / 86400000);

export const PRESETS = [
  ['this-month', 'This month'],
  ['last-month', 'Last month'],
  ['3m', 'Last 3 months'],
  ['6m', 'Last 6 months'],
  ['12m', 'Last 12 months'],
  ['ytd', 'Year to date'],
  ['last-year', 'Last year'],
  ['5y', 'Last 5 years'],
  ['all', 'All time'],
  ['custom', 'Custom'],
];

/** Resolves a preset to {from, to} day numbers. `earliest` = first tx day. */
export function presetRange(preset, earliest) {
  const t = todayNum();
  const { y, m } = ymd(t);
  switch (preset) {
    case 'this-month':
      return { from: utcDay(y, m, 1), to: utcDay(y, m + 1, 0) };
    case 'last-month':
      return { from: utcDay(y, m - 1, 1), to: utcDay(y, m, 0) };
    case '3m':
      return { from: utcDay(y, m - 2, 1), to: utcDay(y, m + 1, 0) };
    case '6m':
      return { from: utcDay(y, m - 5, 1), to: utcDay(y, m + 1, 0) };
    case '12m':
      return { from: utcDay(y, m - 11, 1), to: utcDay(y, m + 1, 0) };
    case 'ytd':
      return { from: utcDay(y, 0, 1), to: t };
    case 'last-year':
      return { from: utcDay(y - 1, 0, 1), to: utcDay(y - 1, 11, 31) };
    case '5y':
      return { from: utcDay(y - 4, 0, 1), to: utcDay(y, 11, 31) };
    default: {
      const e = ymd(earliest ?? t);
      return { from: utcDay(e.y, e.m, 1), to: t };
    }
  }
}

/** Suggests a granularity that keeps bucket counts readable. */
export function autoGranularity(from, to) {
  const days = to - from + 1;
  if (days <= 62) return 'day';
  if (days <= 190) return 'week';
  if (days <= 365 * 4) return 'month';
  if (days <= 365 * 8) return 'quarter';
  return 'year';
}

/** Start day of the bucket containing `day`. */
export function bucketStart(day, gran) {
  const { y, m, wd } = ymd(day);
  switch (gran) {
    case 'day':
      return day;
    case 'week':
      return day - wd;
    case 'month':
      return utcDay(y, m, 1);
    case 'quarter':
      return utcDay(y, m - (m % 3), 1);
    default:
      return utcDay(y, 0, 1);
  }
}

function nextBucket(start, gran) {
  const { y, m } = ymd(start);
  switch (gran) {
    case 'day':
      return start + 1;
    case 'week':
      return start + 7;
    case 'month':
      return utcDay(y, m + 1, 1);
    case 'quarter':
      return utcDay(y, m + 3, 1);
    default:
      return utcDay(y + 1, 0, 1);
  }
}

export function bucketLabel(start, gran) {
  const { y, m, d } = ymd(start);
  switch (gran) {
    case 'day':
      return `${d} ${MONTHS[m]} ${y}`;
    case 'week':
      return `Wk ${d} ${MONTHS[m]} ${y}`;
    case 'month':
      return `${MONTHS[m]} ${y}`;
    case 'quarter':
      return `Q${m / 3 + 1} ${y}`;
    default:
      return `${y}`;
  }
}

/** Continuous list of buckets covering [from, to]. */
export function makeBuckets(from, to, gran) {
  const out = [];
  for (let s = bucketStart(from, gran); s <= to; s = nextBucket(s, gran)) {
    const e = nextBucket(s, gran) - 1;
    out.push({ start: s, end: e, label: bucketLabel(s, gran), income: 0, expense: 0 });
  }
  return out;
}

/** Number of (fractional) months in a range, for per-month averages. */
export const monthsIn = (from, to) => Math.max((to - from + 1) / 30.4375, 1 / 30.4375);

/**
 * Rows of the ledger matching every filter except the date range.
 * opts.withTransfers keeps transfer rows (for tables).
 */
export function baseRows(data, s, { withTransfers = false } = {}) {
  const q = s.search.trim().toLowerCase();
  return data.transactions.filter((t) => {
    if (t.ledger !== s.ledger) return false;
    if (t.kind === 'transfer' && !withTransfers) return false;
    if (t.excluded && !s.includeExcluded) return false;
    if (s.accounts.length && !s.accounts.includes(t.accKey)) return false;
    if (s.categories.length && !s.categories.includes(t.category)) return false;
    if (q && !`${t.note} ${t.category} ${t.account}`.toLowerCase().includes(q)) return false;
    return true;
  });
}

export const inRange = (rows, from, to) => rows.filter((t) => t.day >= from && t.day <= to);

export function totals(data, rows, cur) {
  let income = 0;
  let expense = 0;
  let missing = 0;
  for (const t of rows) {
    if (t.kind === 'transfer') continue;
    const v = valueIn(data, t, cur);
    if (v == null) {
      missing++;
      continue;
    }
    if (t.kind === 'income') income += v;
    else expense += v;
  }
  return { income, expense, net: income - expense, count: rows.length, missing };
}

/** Fills income/expense on each bucket from rows. Returns the buckets. */
export function fillBuckets(data, buckets, rows, cur) {
  let bi = 0;
  const sorted = rows; // transactions are kept sorted by day
  for (const t of sorted) {
    if (t.kind === 'transfer') continue;
    while (bi < buckets.length && t.day > buckets[bi].end) bi++;
    if (bi >= buckets.length) break;
    if (t.day < buckets[bi].start) continue;
    const v = valueIn(data, t, cur);
    if (v == null) continue;
    buckets[bi][t.kind === 'income' ? 'income' : 'expense'] += v;
  }
  return buckets;
}

/** Category -> total for a kind, sorted descending. */
export function byCategory(data, rows, cur, kind) {
  const m = new Map();
  for (const t of rows) {
    if (t.kind !== kind) continue;
    const v = valueIn(data, t, cur);
    if (v == null) continue;
    m.set(t.category, (m.get(t.category) || 0) + v);
  }
  return [...m.entries()].sort((a, b) => b[1] - a[1]);
}

/** Category -> array of per-bucket totals. */
export function categorySeries(data, rows, buckets, cur, kind) {
  const m = new Map();
  let bi = 0;
  for (const t of rows) {
    if (t.kind !== kind) continue;
    while (bi < buckets.length && t.day > buckets[bi].end) bi++;
    if (bi >= buckets.length) break;
    if (t.day < buckets[bi].start) continue;
    const v = valueIn(data, t, cur);
    if (v == null) continue;
    if (!m.has(t.category)) m.set(t.category, new Array(buckets.length).fill(0));
    m.get(t.category)[bi] += v;
  }
  return m;
}

/** Day -> total of a kind (for the calendar heatmap). */
export function dailyTotals(data, rows, cur, kind) {
  const m = new Map();
  for (const t of rows) {
    if (t.kind !== kind) continue;
    const v = valueIn(data, t, cur);
    if (v == null) continue;
    m.set(t.day, (m.get(t.day) || 0) + v);
  }
  return m;
}

/** Year -> 12 monthly totals of a kind. */
export function monthlyByYear(data, rows, cur, kind) {
  const m = new Map();
  for (const t of rows) {
    if (t.kind !== kind) continue;
    const v = valueIn(data, t, cur);
    if (v == null) continue;
    const { y, m: mo } = ymd(t.day);
    if (!m.has(y)) m.set(y, new Array(12).fill(0));
    m.get(y)[mo] += v;
  }
  return m;
}

/** Average spend per weekday and per day-of-month across the range. */
export function patterns(data, rows, cur, kind, from, to) {
  const wd = new Array(7).fill(0);
  const wdCount = new Array(7).fill(0);
  const dom = new Array(31).fill(0);
  const domCount = new Array(31).fill(0);
  for (let d = from; d <= to; d++) {
    const p = ymd(d);
    wdCount[p.wd]++;
    domCount[p.d - 1]++;
  }
  for (const t of rows) {
    if (t.kind !== kind) continue;
    const v = valueIn(data, t, cur);
    if (v == null) continue;
    const p = ymd(t.day);
    wd[p.wd] += v;
    dom[p.d - 1] += v;
  }
  return {
    weekday: wd.map((v, i) => (wdCount[i] ? v / wdCount[i] : 0)),
    dayOfMonth: dom.map((v, i) => (domCount[i] ? v / domCount[i] : 0)),
  };
}

/**
 * Per-account balances sampled at each bucket end, in `cur`.
 * Balance = opening + income - expense - transfers out + transfers in, the
 * same formula as AppDatabase.watchBalances (all rows, excluded or not).
 * Balances are valued at each sample date's FX rate.
 */
export function balanceSeries(data, s, buckets, cur) {
  const accs = data.accounts.filter(
    (a) =>
      a.ledger === s.ledger &&
      (s.showArchived || !a.archived) &&
      (!s.accounts.length || s.accounts.includes(a.key)),
  );
  const keys = new Set(accs.map((a) => a.key));
  const bal = new Map(accs.map((a) => [a.key, a.opening]));
  const out = new Map(accs.map((a) => [a.key, []]));
  const rows = data.transactions.filter((t) => keys.has(t.accKey) || keys.has(t.toKey));
  const today = todayNum();
  let i = 0;
  for (const b of buckets) {
    while (i < rows.length && rows[i].day <= b.end) {
      const t = rows[i++];
      if (keys.has(t.accKey)) {
        bal.set(t.accKey, bal.get(t.accKey) + (t.kind === 'income' ? t.amount : -t.amount));
      }
      if (t.kind === 'transfer' && keys.has(t.toKey) && t.toAmount != null) {
        bal.set(t.toKey, bal.get(t.toKey) + t.toAmount);
      }
    }
    // Balances in the future are unknown, so leave a gap rather than a flat line.
    const future = b.start > today;
    for (const a of accs) {
      out.get(a.key).push(future ? null : data.fx.convert(bal.get(a.key), a.currency, cur, Math.min(b.end, today)));
    }
  }
  return accs.map((a) => ({ account: a, values: out.get(a.key) }));
}

/** Simple trailing moving average; null until the window is full. */
export function movingAverage(values, n) {
  let sum = 0;
  return values.map((v, i) => {
    sum += v;
    if (i >= n) sum -= values[i - n];
    return i >= n - 1 ? sum / n : null;
  });
}

export { dayNum, isoOf, ymd };
