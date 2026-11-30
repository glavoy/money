import { loadData, isoOf, dayNum, valueIn, todayNum } from './data.js';
import * as A from './aggregate.js';
import * as C from './charts.js';

const $ = (id) => document.getElementById(id);
const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);

const DEFAULTS = {
  ledger: '',
  preset: '12m',
  from: null,
  to: null,
  gran: 'auto',
  cur: 'UGX',
  accounts: [],
  categories: [],
  search: '',
  includeExcluded: false,
  trendType: 'bar',
  trendAvg: '0',
  catKind: 'expense',
  catType: 'bar',
  stackType: 'area',
  balType: 'line',
  showArchived: false,
  yoyKind: 'expense',
  yoyMode: 'cumulative',
  calKind: 'expense',
  calYear: null,
  patType: 'weekday',
  // Transactions-table-only filters.
  txKind: '',
  txCat: '',
  txAcc: '',
};
const ARRAY_KEYS = ['accounts', 'categories'];
const BOOL_KEYS = ['includeExcluded', 'showArchived'];
const NUM_KEYS = ['from', 'to', 'calYear'];

let data = null;
let s = { ...DEFAULTS };
// Transient (not persisted): drill-down bucket and table paging/sorting.
let drill = null;
let txSort = { key: 'date', dir: -1 };
// Fold bucket name; distinct from any real category (Mulungu has one called "Other").
const OTHER = 'All other categories';

// ---------------------------------------------------------------- state I/O
function readHash() {
  const p = new URLSearchParams(location.hash.slice(1));
  const out = { ...DEFAULTS };
  for (const [k, v] of p) {
    if (!(k in DEFAULTS)) continue;
    if (ARRAY_KEYS.includes(k)) out[k] = v ? v.split('~') : [];
    else if (BOOL_KEYS.includes(k)) out[k] = v === '1';
    else if (NUM_KEYS.includes(k)) out[k] = v ? (k === 'calYear' ? Number(v) : dayNum(v)) : null;
    else out[k] = v;
  }
  if (!p.has('ledger')) {
    try {
      out.ledger = localStorage.getItem('money.ledger') || '';
    } catch {
      /* storage unavailable */
    }
  }
  return out;
}

function writeHash() {
  const p = new URLSearchParams();
  for (const k of Object.keys(DEFAULTS)) {
    const v = s[k];
    if (JSON.stringify(v) === JSON.stringify(DEFAULTS[k])) continue;
    if (k === 'from' || k === 'to') {
      if (s.preset === 'custom') p.set(k, isoOf(v));
    } else if (ARRAY_KEYS.includes(k)) p.set(k, v.join('~'));
    else if (BOOL_KEYS.includes(k)) p.set(k, v ? '1' : '0');
    else p.set(k, v ?? '');
  }
  history.replaceState(null, '', `#${p}`);
  try {
    localStorage.setItem('money.ledger', s.ledger);
  } catch {
    /* storage unavailable */
  }
}

function set(patch, { resetDrill = true } = {}) {
  Object.assign(s, patch);
  if (resetDrill) drill = null;
  render();
}

// ---------------------------------------------------------------- helpers
const ledgerRows = () => data.transactions.filter((t) => t.ledger === s.ledger);
const earliestDay = () => ledgerRows()[0]?.day ?? todayNum();

function range() {
  if (s.preset === 'custom' && s.from != null && s.to != null) {
    return { from: Math.min(s.from, s.to), to: Math.max(s.from, s.to) };
  }
  return A.presetRange(s.preset, earliestDay());
}
const granOf = (r) => (s.gran === 'auto' ? A.autoGranularity(r.from, r.to) : s.gran);

/**
 * Stable colours per ledger + kind: the 7 largest all-time categories own a
 * fixed palette slot, so a filter or range change never repaints them.
 */
const colorCache = new Map();
function stableCategoryColors(kind) {
  const key = `${s.ledger}|${kind}|${s.cur}`;
  if (!colorCache.has(key)) {
    const ranked = A.byCategory(data, ledgerRows(), s.cur, kind).slice(0, 7);
    colorCache.set(key, new Map(ranked.map(([n], i) => [n, i])));
  }
  const slots = colorCache.get(key);
  const t = C.theme();
  return (name) => (slots.has(name) ? t.series[slots.get(name)] : t.muted);
}

function accountColors() {
  const t = C.theme();
  const accs = data.accounts.filter((a) => a.ledger === s.ledger && !a.archived);
  const idx = new Map(accs.map((a, i) => [a.key, i]));
  return (key) => (idx.has(key) && idx.get(key) < 8 ? t.series[idx.get(key)] : t.muted);
}

const fmt = (v) => C.fmtFull(v, s.cur);

// ---------------------------------------------------------------- controls
function initControls() {
  const presetSel = $('preset');
  presetSel.innerHTML = A.PRESETS.map(([v, l]) => `<option value="${v}">${l}</option>`).join('');
  presetSel.onchange = () => {
    if (presetSel.value === 'custom') {
      const r = range();
      set({ preset: 'custom', from: r.from, to: r.to });
    } else set({ preset: presetSel.value, from: null, to: null });
  };
  const onDate = () => {
    const f = $('fromDate').value;
    const t = $('toDate').value;
    if (f && t) set({ preset: 'custom', from: dayNum(f), to: dayNum(t) });
  };
  $('fromDate').onchange = onDate;
  $('toDate').onchange = onDate;
  const shift = (dir) => {
    const r = range();
    let from;
    let to;
    // Month-aligned ranges step by whole months; anything else by its length.
    const a = A.ymd(r.from);
    const b = A.ymd(r.to + 1);
    if (a.d === 1 && b.d === 1) {
      const months = (b.y - a.y) * 12 + (b.m - a.m);
      from = Math.round(Date.UTC(a.y, a.m + dir * months, 1) / 864e5);
      to = Math.round(Date.UTC(a.y, a.m + dir * months + months, 1) / 864e5) - 1;
    } else {
      const len = r.to - r.from + 1;
      from = r.from + dir * len;
      to = r.to + dir * len;
    }
    set({ preset: 'custom', from, to });
  };
  $('prevBtn').onclick = () => shift(-1);
  $('nextBtn').onclick = () => shift(1);

  document.querySelectorAll('.seg[data-key]').forEach((seg) => {
    seg.addEventListener('click', (e) => {
      const b = e.target.closest('button[data-v]');
      if (b) set({ [seg.dataset.key]: b.dataset.v }, { resetDrill: false });
    });
  });

  let searchTimer;
  $('search').oninput = (e) => {
    clearTimeout(searchTimer);
    searchTimer = setTimeout(() => set({ search: e.target.value }), 250);
  };
  $('includeExcluded').onchange = (e) => set({ includeExcluded: e.target.checked });
  $('showArchived').onchange = (e) => set({ showArchived: e.target.checked }, { resetDrill: false });
  for (const k of ['txKind', 'txCat', 'txAcc']) {
    $(k).onchange = (e) => {
      s[k] = e.target.value;
      writeHash();
      renderTx(range());
    };
  }
  $('calYear').onchange = (e) => set({ calYear: Number(e.target.value) }, { resetDrill: false });
  $('exportBtn').onclick = exportCsv;
  $('reloadBtn').onclick = () => boot();
  $('themeBtn').onclick = () => {
    const root = document.documentElement;
    const dark = root.dataset.theme
      ? root.dataset.theme === 'dark'
      : matchMedia('(prefers-color-scheme: dark)').matches;
    root.dataset.theme = dark ? 'light' : 'dark';
    try {
      localStorage.setItem('money.theme', root.dataset.theme);
    } catch {
      /* storage unavailable */
    }
    render();
  };
  matchMedia('(prefers-color-scheme: dark)').addEventListener('change', () => render());

  // Close multi-select menus when clicking elsewhere.
  document.addEventListener('click', (e) => {
    document.querySelectorAll('details.multi[open]').forEach((d) => {
      if (!d.contains(e.target)) d.open = false;
    });
  });

  let resizeTimer;
  addEventListener('resize', () => {
    clearTimeout(resizeTimer);
    resizeTimer = setTimeout(C.resizeAll, 120);
  });
  // replaceState doesn't fire this, so it only runs for manual/back edits.
  addEventListener('hashchange', () => {
    s = readHash();
    drill = null;
    render();
  });
}

function multiMenu(menuEl, labelEl, items, selected, key) {
  // items: [{value, label, group?}]
  let html = `<div class="menu-head"><button data-act="all">All</button><button data-act="none">Clear</button></div>`;
  let group = null;
  for (const it of items) {
    if (it.group && it.group !== group) {
      group = it.group;
      html += `<div class="group">${esc(group)}</div>`;
    }
    html += `<label><input type="checkbox" value="${esc(it.value)}" ${selected.includes(it.value) ? 'checked' : ''}/> ${esc(it.label)}</label>`;
  }
  menuEl.innerHTML = html;
  labelEl.textContent = !selected.length
    ? 'All'
    : selected.length === 1
      ? items.find((i) => i.value === selected[0])?.label ?? selected[0]
      : `${selected.length} selected`;
  menuEl.onchange = () => {
    const vals = [...menuEl.querySelectorAll('input:checked')].map((i) => i.value);
    set({ [key]: vals.length === items.length ? [] : vals });
  };
  menuEl.onclick = (e) => {
    const act = e.target.dataset?.act;
    if (act) set({ [key]: [] });
  };
}

function syncControls(r) {
  $('ledgerTabs').innerHTML = data.ledgers
    .map((l) => `<button data-l="${esc(l.name)}" class="${l.name === s.ledger ? 'active' : ''}">${esc(l.name)}</button>`)
    .join('');
  $('ledgerTabs').onclick = (e) => {
    const b = e.target.closest('button[data-l]');
    if (b && b.dataset.l !== s.ledger) {
      set({ ledger: b.dataset.l, accounts: [], categories: [], calYear: null, txCat: '', txAcc: '' });
    }
  };
  $('preset').value = s.preset;
  $('fromDate').value = isoOf(r.from);
  $('toDate').value = isoOf(r.to);
  document.querySelectorAll('.seg[data-key]').forEach((seg) => {
    const v = String(s[seg.dataset.key]);
    seg.querySelectorAll('button').forEach((b) => b.classList.toggle('active', b.dataset.v === v));
  });
  if ($('search').value !== s.search && document.activeElement !== $('search')) $('search').value = s.search;
  $('includeExcluded').checked = s.includeExcluded;
  $('showArchived').checked = s.showArchived;

  const accs = data.accounts.filter((a) => a.ledger === s.ledger);
  multiMenu(
    $('accountsMenu'),
    $('accountsLabel'),
    accs.map((a) => ({ value: a.key, label: `${a.name} (${a.currency})${a.archived ? ' · archived' : ''}` })),
    s.accounts,
    'accounts',
  );
  const cats = data.categories.filter((c) => c.ledger === s.ledger);
  const catItems = [
    ...cats.filter((c) => c.kind === 'expense').map((c) => ({ value: c.name, label: c.name, group: 'Expense' })),
    ...cats.filter((c) => c.kind === 'income').map((c) => ({ value: c.name, label: c.name, group: 'Income' })),
  ];
  multiMenu($('categoriesMenu'), $('categoriesLabel'), catItems, s.categories, 'categories');

  // Active-filter chips.
  const chips = [];
  if (s.categories.length)
    chips.push(['categories', `Categories: ${s.categories.slice(0, 3).join(', ')}${s.categories.length > 3 ? '…' : ''}`]);
  if (s.accounts.length) chips.push(['accounts', `Accounts: ${s.accounts.length}`]);
  if (s.search) chips.push(['search', `Search: “${s.search}”`]);
  if (drill) chips.push(['drill', `Transactions in ${drill.label}`]);
  $('chips').innerHTML = chips
    .map(([k, l]) => `<span class="chip">${esc(l)} <button data-k="${k}" aria-label="Remove filter">✕</button></span>`)
    .join('');
  $('chips').onclick = (e) => {
    const k = e.target.dataset?.k;
    if (!k) return;
    if (k === 'drill') {
      drill = null;
          render();
    } else set({ [k]: k === 'search' ? '' : [] });
  };
}

// ---------------------------------------------------------------- render
function render() {
  if (!data) return;
  if (!data.ledgers.some((l) => l.name === s.ledger)) s.ledger = data.ledgers[0]?.name ?? '';
  const r = range();
  const gran = granOf(r);
  writeHash();
  syncControls(r);

  const base = A.baseRows(data, s);
  const rows = A.inRange(base, r.from, r.to);
  const len = r.to - r.from + 1;
  const prev = A.inRange(base, r.from - len, r.from - 1);

  renderKpis(rows, prev, r);

  const buckets = A.fillBuckets(data, A.makeBuckets(r.from, r.to, gran), rows, s.cur);
  C.renderTrend($('chTrend'), {
    buckets,
    cur: s.cur,
    type: s.trendType,
    avg: s.trendAvg,
    onClick: (b) => {
      drill = { from: Math.max(b.start, r.from), to: Math.min(b.end, r.to), label: b.label };
          syncControls(r);
      renderTx(r);
      $('txCard').scrollIntoView({ behavior: 'smooth', block: 'start' });
    },
  });
  C.renderCumulative($('chCumulative'), { buckets, cur: s.cur });

  const kind = s.catKind;
  const colorOf = stableCategoryColors(kind);
  const cats = A.byCategory(data, rows, s.cur, kind);
  C.renderCategory($('chCategory'), {
    cats,
    cur: s.cur,
    type: s.catType,
    colorOf,
    onClick: (name) => set({ categories: s.categories.length === 1 && s.categories[0] === name ? [] : [name] }),
  });

  // Category trends: top 7 in range + Other. Newcomers outside the stable
  // top 7 take free palette slots so all visible series stay distinct.
  const catSeries = A.categorySeries(data, rows, buckets, s.cur, kind);
  const top = cats.slice(0, 7).map(([n]) => n);
  const other = new Array(buckets.length).fill(0);
  for (const [n, vals] of catSeries) if (!top.includes(n)) vals.forEach((v, i) => (other[i] += v));
  const stackSeries = top.map((n) => ({ name: n, values: catSeries.get(n) }));
  if (other.some((v) => v)) stackSeries.push({ name: OTHER, values: other });
  const t = C.theme();
  const used = new Set(top.map(colorOf).filter((c) => c !== t.muted));
  const free = t.series.filter((c) => !used.has(c));
  const local = new Map();
  for (const n of top) local.set(n, colorOf(n) !== t.muted ? colorOf(n) : free.shift() ?? t.muted);
  local.set(OTHER, t.muted);
  C.renderStack($('chStack'), { buckets, series: stackSeries, cur: s.cur, type: s.stackType, colorOf: (n) => local.get(n) });

  // Heatmap: every category; day/week buckets are too fine, so use months+.
  const heatGran = gran === 'day' || gran === 'week' ? 'month' : gran;
  const heatBuckets = heatGran === gran ? buckets : A.makeBuckets(r.from, r.to, heatGran);
  const heatSeries = [...A.categorySeries(data, rows, heatBuckets, s.cur, kind)]
    .map(([name, values]) => ({ name, values, total: values.reduce((a, b) => a + b, 0) }))
    .sort((a, b) => b.total - a.total);
  C.renderHeat($('chHeat'), { buckets: heatBuckets, series: heatSeries, cur: s.cur });

  const balBuckets = A.makeBuckets(r.from, r.to, gran);
  C.renderBalances($('chBalances'), {
    buckets: balBuckets,
    accounts: A.balanceSeries(data, s, balBuckets, s.cur),
    cur: s.cur,
    type: s.balType,
    colorOf: accountColors(),
  });

  const years = [...A.monthlyByYear(data, rows, s.cur, s.yoyKind)].sort((a, b) => a[0] - b[0]);
  C.renderYoy($('chYoy'), { years, cur: s.cur, mode: s.yoyMode });

  const yearsInRange = [];
  for (let y = A.ymd(r.from).y; y <= A.ymd(r.to).y; y++) yearsInRange.push(y);
  let calYear = s.calYear;
  if (!yearsInRange.includes(calYear)) calYear = Math.min(A.ymd(Math.min(r.to, todayNum())).y, yearsInRange.at(-1));
  if (!yearsInRange.includes(calYear)) calYear = yearsInRange.at(-1);
  $('calYear').innerHTML = yearsInRange
    .slice()
    .reverse()
    .map((y) => `<option ${y === calYear ? 'selected' : ''}>${y}</option>`)
    .join('');
  C.renderCalendar($('chCalendar'), { year: calYear, daily: A.dailyTotals(data, rows, s.cur, s.calKind), cur: s.cur });

  C.renderPattern($('chPattern'), {
    pattern: A.patterns(data, rows, s.cur, 'expense', r.from, Math.min(r.to, Math.max(todayNum(), r.from))),
    cur: s.cur,
    type: s.patType,
  });

  renderTop(rows);
  renderCatTable(rows, prev, buckets, r, colorOf);
  renderTx(r);
  renderBanner(rows);
}

function delta(cur, prev, upIsGood) {
  if (!prev) return `<div class="delta">no previous data</div>`;
  const d = (cur - prev) / Math.abs(prev);
  const up = d >= 0;
  const good = up === upIsGood;
  return `<div class="delta ${up ? 'up' : 'down'} ${good ? 'good' : 'bad'}">${Math.abs(d * 100).toFixed(1)}% vs previous period</div>`;
}

function renderKpis(rows, prevRows, r) {
  const a = A.totals(data, rows, s.cur);
  const p = A.totals(data, prevRows, s.cur);
  const months = A.monthsIn(r.from, Math.min(r.to, Math.max(todayNum(), r.from)));
  const rate = a.income ? (a.net / a.income) * 100 : null;
  const prate = p.income ? (p.net / p.income) * 100 : null;
  // The currency code is shrunk so full amounts fit in narrow tiles.
  const tile = (label, value, d = '') =>
    `<div class="kpi"><div class="label">${label}</div><div class="value" title="${esc(value.replace(/<[^>]+>/g, ''))}">${value.replace(/ (UGX|USD|CAD)(<|$)/, ' <small>$1</small>$2')}</div>${d}</div>`;
  $('kpis').innerHTML = [
    tile('Income', fmt(a.income), delta(a.income, p.income, true)),
    tile('Expenses', fmt(a.expense), delta(a.expense, p.expense, false)),
    tile('Net', `<span class="${a.net >= 0 ? 'pos' : 'neg'}">${fmt(a.net)}</span>`, delta(a.net, p.net, true)),
    tile(
      'Savings rate',
      rate == null ? '—' : `${rate.toFixed(1)}%`,
      prate == null || rate == null
        ? '<div class="delta">net ÷ income</div>'
        : `<div class="delta ${rate >= prate ? 'up good' : 'down bad'}">${Math.abs(rate - prate).toFixed(1)} pts vs previous</div>`,
    ),
    tile('Avg monthly spend', fmt(a.expense / months), `<div class="delta">over ${months.toFixed(1)} months</div>`),
    tile('Transactions', a.count.toLocaleString(), delta(a.count, p.count, true).replace(/ good| bad/, '')),
  ].join('');
}

function renderTop(rows) {
  const top = rows
    .filter((t) => t.kind === 'expense')
    .map((t) => [t, valueIn(data, t, s.cur) ?? 0])
    .sort((a, b) => b[1] - a[1])
    .slice(0, 10);
  $('topTable').innerHTML = top.length
    ? `<table><thead><tr><th>Date</th><th>Category</th><th class="num">Amount</th><th>Note</th></tr></thead><tbody>${top
        .map(
          ([t, v]) =>
            `<tr><td>${t.date}</td><td>${esc(t.category)}</td><td class="num">${fmt(v)}</td><td class="note">${esc(t.note)}</td></tr>`,
        )
        .join('')}</tbody></table>`
    : '<div class="empty" style="height:120px">No expenses in range</div>';
}

function sparkline(values, color) {
  const w = 90;
  const h = 22;
  const max = Math.max(...values, 0);
  if (!max || values.length < 2) return '';
  const pts = values.map((v, i) => `${((i / (values.length - 1)) * w).toFixed(1)},${(h - 2 - (v / max) * (h - 4)).toFixed(1)}`);
  return `<svg class="spark" width="${w}" height="${h}" viewBox="0 0 ${w} ${h}"><polyline fill="none" stroke="${color}" stroke-width="1.5" points="${pts.join(' ')}"/></svg>`;
}

function renderCatTable(rows, prevRows, buckets, r, colorOf) {
  const kind = s.catKind;
  const cur = A.byCategory(data, rows, s.cur, kind);
  const prev = new Map(A.byCategory(data, prevRows, s.cur, kind));
  const series = A.categorySeries(data, rows, buckets, s.cur, kind);
  const total = cur.reduce((a, [, v]) => a + v, 0);
  const months = A.monthsIn(r.from, Math.min(r.to, Math.max(todayNum(), r.from)));
  const counts = new Map();
  for (const t of rows) if (t.kind === kind) counts.set(t.category, (counts.get(t.category) || 0) + 1);
  const t = C.theme();
  $('catTable').innerHTML = cur.length
    ? `<table><thead><tr><th>Category</th><th class="num">Total</th><th class="num">Share</th><th class="num">Per month</th><th class="num">Count</th><th class="num">Previous period</th><th class="num">Change</th><th>Trend</th></tr></thead><tbody>${cur
        .map(([name, v]) => {
          const p = prev.get(name) || 0;
          const ch = p ? ((v - p) / p) * 100 : null;
          const goodUp = kind === 'income';
          const cls = ch == null ? '' : (ch >= 0) === goodUp ? 'pos' : 'neg';
          return `<tr class="clickable" data-cat="${esc(name)}"><td><span class="swatch" style="background:${colorOf(name)}"></span>${esc(name)}</td><td class="num">${fmt(v)}</td><td class="num">${((v / total) * 100).toFixed(1)}%</td><td class="num">${fmt(v / months)}</td><td class="num">${counts.get(name) || 0}</td><td class="num">${p ? fmt(p) : '—'}</td><td class="num ${cls}">${ch == null ? 'new' : `${ch >= 0 ? '+' : ''}${ch.toFixed(1)}%`}</td><td>${sparkline(series.get(name) || [], t.text2)}</td></tr>`;
        })
        .join('')}</tbody><tfoot><tr><th>Total</th><th class="num">${fmt(total)}</th><th class="num">100%</th><th class="num">${fmt(total / months)}</th><th></th><th class="num">${fmt([...prev.values()].reduce((a, b) => a + b, 0))}</th><th></th><th></th></tr></tfoot></table>`
    : '<div class="empty" style="height:120px">Nothing in range</div>';
  $('catTable').onclick = (e) => {
    const tr = e.target.closest('tr[data-cat]');
    if (tr) set({ categories: [tr.dataset.cat] });
  };
}

function txRows(r) {
  const withTransfers = s.txKind === 'transfer' || s.txKind === 'all';
  const base = A.baseRows(data, s, { withTransfers });
  const from = drill ? drill.from : r.from;
  const to = drill ? drill.to : r.to;
  let rows = A.inRange(base, from, to);
  // Incoming cross-ledger transfers belong in this ledger's list too.
  if (withTransfers) {
    for (const t of data.transactions) {
      if (t.kind === 'transfer' && t.toLedger === s.ledger && t.ledger !== s.ledger && t.day >= from && t.day <= to) rows.push(t);
    }
  }
  rows = rows.filter(
    (t) =>
      (!s.txKind || s.txKind === 'all' || t.kind === s.txKind) &&
      (!s.txCat || t.category === s.txCat) &&
      (!s.txAcc || t.accKey === s.txAcc || t.toKey === s.txAcc),
  );
  const k = txSort.key;
  const val = (t) => (k === 'amount' ? valueIn(data, t, s.cur) ?? 0 : k === 'date' ? t.day : String(t[k]).toLowerCase());
  return rows.sort((a, b) => (val(a) < val(b) ? -1 : val(a) > val(b) ? 1 : 0) * txSort.dir);
}

/** Fills the table's own type/category/account dropdowns for this ledger. */
function syncTxFilters() {
  const opt = (v, l, sel) => `<option value="${esc(v)}" ${v === sel ? 'selected' : ''}>${esc(l)}</option>`;
  $('txKind').value = s.txKind;
  const cats = data.categories.filter((c) => c.ledger === s.ledger);
  if (s.txCat && !cats.some((c) => c.name === s.txCat)) s.txCat = '';
  const group = (kind, label) => {
    const items = cats.filter((c) => c.kind === kind);
    return items.length ? `<optgroup label="${label}">${items.map((c) => opt(c.name, c.name, s.txCat)).join('')}</optgroup>` : '';
  };
  $('txCat').innerHTML = opt('', 'All categories', s.txCat) + group('expense', 'Expense') + group('income', 'Income');
  const accs = data.accounts.filter((a) => a.ledger === s.ledger);
  if (s.txAcc && !accs.some((a) => a.key === s.txAcc)) s.txAcc = '';
  $('txAcc').innerHTML =
    opt('', 'All accounts', s.txAcc) + accs.map((a) => opt(a.key, `${a.name} (${a.currency})`, s.txAcc)).join('');
}

function renderTx(r) {
  syncTxFilters();
  const rows = txRows(r);
  $('txCount').textContent = `· ${rows.length.toLocaleString()}${drill ? ` in ${drill.label}` : ''}`;
  const head = [
    ['date', 'Date'],
    ['kind', 'Type'],
    ['category', 'Category'],
    ['account', 'Account'],
    ['amount', `Amount (${s.cur})`],
    ['amountOrig', 'Original'],
    ['note', 'Note'],
  ];
  const arrow = (k) => (txSort.key === k ? (txSort.dir > 0 ? ' ▲' : ' ▼') : '');
  $('txTable').innerHTML = rows.length
    ? `<table><thead><tr>${head
        .map(([k, l]) =>
          k === 'amountOrig'
            ? `<th class="num">${l}</th>`
            : `<th class="sortable ${k === 'amount' ? 'num' : ''}" data-k="${k}">${l}${arrow(k)}</th>`,
        )
        .join('')}</tr></thead><tbody>${rows
        .map((t) => {
          const v = valueIn(data, t, s.cur);
          const sign = t.kind === 'income' ? 'pos' : t.kind === 'expense' ? 'neg' : '';
          const acct =
            t.kind === 'transfer'
              ? `${esc(t.account)} → ${esc(t.toAccount)}${t.toLedger && t.toLedger !== t.ledger ? ` (${esc(t.toLedger)})` : ''}`
              : esc(t.account);
          return `<tr><td>${t.date}</td><td><span class="tag">${t.kind}</span>${t.excluded ? ' <span class="tag">excluded</span>' : ''}</td><td>${esc(t.category)}</td><td>${acct}</td><td class="num ${sign}">${fmt(v)}</td><td class="num muted">${t.currency !== s.cur ? C.fmtFull(t.amount, t.currency) : ''}</td><td class="note">${esc(t.note)}</td></tr>`;
        })
        .join('')}</tbody></table>`
    : '<div class="empty" style="height:120px">No transactions</div>';
  $('txTable').querySelectorAll('th[data-k]').forEach((th) => {
    th.onclick = () => {
      const k = th.dataset.k;
      txSort = { key: k, dir: txSort.key === k ? -txSort.dir : k === 'date' || k === 'amount' ? -1 : 1 };
      renderTx(r);
    };
  });
}

function exportCsv() {
  const rows = txRows(range());
  const cols = ['date', 'ledger', 'kind', 'category', 'account', 'to_account', 'amount', 'currency', `amount_${s.cur}`, 'note', 'exclude_from_report'];
  const q = (v) => (/[",\n]/.test(String(v)) ? `"${String(v).replace(/"/g, '""')}"` : v);
  const lines = [cols.join(',')].concat(
    rows.map((t) =>
      [t.date, t.ledger, t.kind, t.category, t.account, t.toAccount, t.amount, t.currency, valueIn(data, t, s.cur) ?? '', t.note, t.excluded]
        .map(q)
        .join(','),
    ),
  );
  const blob = new Blob([lines.join('\n')], { type: 'text/csv' });
  const a = document.createElement('a');
  const r = range();
  a.href = URL.createObjectURL(blob);
  a.download = `${s.ledger.toLowerCase()}_${isoOf(r.from)}_${isoOf(r.to)}.csv`;
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 1000);
}

function renderBanner(rows) {
  const missing = A.totals(data, rows, s.cur).missing;
  const b = $('banner');
  if (missing) {
    b.hidden = false;
    b.className = 'banner';
    b.textContent = `${missing} transaction(s) in this range have no FX rate for ${s.cur} and are left out of totals.`;
  } else b.hidden = true;
}

// ---------------------------------------------------------------- boot
async function boot() {
  const b = $('banner');
  if (location.protocol === 'file:') {
    b.hidden = false;
    b.innerHTML =
      'This page must be served over HTTP to read the CSV files. In a terminal run <code>web_dashboard/serve.sh</code> and open <code>http://localhost:8000</code>.';
    return;
  }
  try {
    data = await loadData();
  } catch (e) {
    b.hidden = false;
    b.textContent = `${e.message}. Put the five CSVs from the app's export (ledgers, accounts, categories, transactions, fx_rates) into web_dashboard/data/.`;
    return;
  }
  colorCache.clear();
  $('freshness').textContent = `${data.counts.transactions.toLocaleString()} transactions · latest ${isoOf(data.latestDay)}`;
  render();
}

try {
  const th = localStorage.getItem('money.theme');
  if (th) document.documentElement.dataset.theme = th;
} catch {
  /* storage unavailable */
}
s = readHash();
initControls();
boot();
