// ECharts renderers. Each takes a DOM element and pre-aggregated data.
import { MONTHS, WEEKDAYS, isoOf, movingAverage } from './aggregate.js';

const instances = new Map();

function chart(el) {
  let c = instances.get(el);
  if (!c) {
    c = echarts.init(el, null, { renderer: 'canvas' });
    instances.set(el, c);
  }
  return c;
}

export function resizeAll() {
  for (const c of instances.values()) c.resize();
}

/** Reads the CSS color tokens so charts follow the active theme. */
export function theme() {
  const cs = getComputedStyle(document.documentElement);
  const v = (n) => cs.getPropertyValue(n).trim();
  return {
    text: v('--text'),
    text2: v('--text-2'),
    muted: v('--muted'),
    grid: v('--grid'),
    surface: v('--surface'),
    border: v('--border'),
    income: v('--income'),
    expense: v('--expense'),
    net: v('--net'),
    series: [1, 2, 3, 4, 5, 6, 7, 8].map((i) => v(`--s${i}`)),
    seq: [0, 1, 2, 3, 4, 5].map((i) => v(`--seq-${i}`)),
  };
}

export function fmtFull(v, cur) {
  if (v == null || Number.isNaN(v)) return '—';
  const digits = cur === 'UGX' ? 0 : 2;
  return `${v.toLocaleString(undefined, { minimumFractionDigits: digits, maximumFractionDigits: digits })} ${cur}`;
}

export function fmtShort(v) {
  if (v == null) return '';
  return Intl.NumberFormat(undefined, { notation: 'compact', maximumFractionDigits: 1 }).format(v);
}

function empty(el, msg = 'No data for this selection') {
  const c = instances.get(el);
  if (c) {
    c.dispose();
    instances.delete(el);
  }
  el.innerHTML = `<div class="empty">${msg}</div>`;
}

function prepare(el) {
  if (el.querySelector('.empty')) el.innerHTML = '';
  return chart(el);
}

function base(t, cur) {
  return {
    backgroundColor: 'transparent',
    textStyle: { color: t.text2, fontFamily: 'inherit' },
    animationDuration: 300,
    tooltip: {
      backgroundColor: t.surface,
      borderColor: t.border,
      textStyle: { color: t.text },
      valueFormatter: (v) => fmtFull(v, cur),
      confine: true,
    },
    legend: { top: 0, textStyle: { color: t.text2 }, icon: 'roundRect', itemWidth: 12, itemHeight: 8 },
    grid: { left: 8, right: 16, top: 36, bottom: 8, containLabel: true },
  };
}

const valueAxis = (t) => ({
  type: 'value',
  axisLabel: { color: t.muted, formatter: fmtShort },
  splitLine: { lineStyle: { color: t.grid } },
});
const catAxis = (t, data) => ({
  type: 'category',
  data,
  axisLabel: { color: t.muted },
  axisLine: { lineStyle: { color: t.border } },
  axisTick: { show: false },
});
const zoom = (n) =>
  n > 24
    ? [
        { type: 'inside', start: Math.max(0, 100 - (24 / n) * 100), end: 100 },
        { type: 'slider', height: 18, bottom: 4, start: Math.max(0, 100 - (24 / n) * 100), end: 100 },
      ]
    : [];

// 1. Income vs expense over time --------------------------------------------
export function renderTrend(el, { buckets, cur, type, avg, onClick }) {
  if (!buckets.length) return empty(el);
  const t = theme();
  const c = prepare(el);
  const labels = buckets.map((b) => b.label);
  const inc = buckets.map((b) => b.income);
  const exp = buckets.map((b) => b.expense);
  const net = buckets.map((b) => b.income - b.expense);
  const kind = type === 'bar' ? 'bar' : 'line';
  const style = (color) => ({
    type: kind,
    itemStyle: { color, borderRadius: kind === 'bar' ? [4, 4, 0, 0] : 0 },
    lineStyle: { width: 2 },
    showSymbol: false,
    symbolSize: 8,
    areaStyle: type === 'area' ? { opacity: 0.18 } : undefined,
    barGap: '10%',
    barMaxWidth: 28,
    emphasis: { focus: 'none' },
  });
  const series = [
    { name: 'Income', data: inc, ...style(t.income) },
    { name: 'Expenses', data: exp, ...style(t.expense) },
    {
      name: 'Net',
      type: 'line',
      data: net,
      showSymbol: false,
      symbolSize: 8,
      lineStyle: { width: 2, type: 'dashed' },
      itemStyle: { color: t.net },
    },
  ];
  const n = Number(avg);
  if (n > 0) {
    series.push(
      {
        name: `Income ${n}-pt avg`,
        type: 'line',
        data: movingAverage(inc, n),
        showSymbol: false,
        smooth: true,
        lineStyle: { width: 2, opacity: 0.9 },
        itemStyle: { color: t.series[5] },
      },
      {
        name: `Expenses ${n}-pt avg`,
        type: 'line',
        data: movingAverage(exp, n),
        showSymbol: false,
        smooth: true,
        lineStyle: { width: 2, opacity: 0.9 },
        itemStyle: { color: t.series[7] },
      },
    );
  }
  const z = zoom(buckets.length);
  c.setOption(
    {
      ...base(t, cur),
      tooltip: { ...base(t, cur).tooltip, trigger: 'axis', axisPointer: { type: kind === 'bar' ? 'shadow' : 'line' } },
      grid: { ...base(t, cur).grid, bottom: z.length ? 32 : 8 },
      xAxis: catAxis(t, labels),
      yAxis: valueAxis(t),
      dataZoom: z,
      series,
    },
    true,
  );
  c.off('click');
  c.getZr().off('click');
  c.getZr().on('click', (e) => {
    const p = [e.offsetX, e.offsetY];
    if (!c.containPixel('grid', p)) return;
    const idx = c.convertFromPixel({ seriesIndex: 0 }, p)[0];
    if (buckets[idx]) onClick(buckets[idx]);
  });
}

// 2. Cumulative net ----------------------------------------------------------
export function renderCumulative(el, { buckets, cur }) {
  if (!buckets.length) return empty(el);
  const t = theme();
  const c = prepare(el);
  let run = 0;
  const vals = buckets.map((b) => (run += b.income - b.expense));
  c.setOption(
    {
      ...base(t, cur),
      legend: { show: false },
      grid: { ...base(t, cur).grid, top: 16 },
      tooltip: { ...base(t, cur).tooltip, trigger: 'axis' },
      xAxis: catAxis(t, buckets.map((b) => b.label)),
      yAxis: valueAxis(t),
      series: [
        {
          name: 'Cumulative net',
          type: 'line',
          data: vals,
          showSymbol: false,
          symbolSize: 8,
          lineStyle: { width: 2 },
          itemStyle: { color: t.net },
          areaStyle: { opacity: 0.15 },
          markLine: {
            silent: true,
            symbol: 'none',
            lineStyle: { color: t.muted, type: 'solid', width: 1 },
            label: { show: false },
            data: [{ yAxis: 0 }],
          },
        },
      ],
    },
    true,
  );
}

// 3. Category breakdown ------------------------------------------------------
export function renderCategory(el, { cats, cur, type, colorOf, onClick }) {
  if (!cats.length) return empty(el);
  const t = theme();
  const c = prepare(el);
  const total = cats.reduce((s, [, v]) => s + v, 0);
  const pct = (v) => `${((v / total) * 100).toFixed(1)}%`;
  let option;
  if (type === 'donut') {
    option = {
      ...base(t, cur),
      legend: { show: false },
      tooltip: {
        ...base(t, cur).tooltip,
        trigger: 'item',
        formatter: (p) => `${p.marker}${p.name}<br/><b>${fmtFull(p.value, cur)}</b> · ${pct(p.value)}`,
      },
      series: [
        {
          type: 'pie',
          radius: ['45%', '72%'],
          itemStyle: { borderColor: t.surface, borderWidth: 2, borderRadius: 4 },
          label: { color: t.text2, formatter: (p) => (p.percent >= 3 ? `${p.name}\n${p.percent.toFixed(0)}%` : '') },
          labelLine: { lineStyle: { color: t.border } },
          data: cats.map(([name, value]) => ({ name, value, itemStyle: { color: colorOf(name) } })),
        },
      ],
    };
  } else if (type === 'treemap') {
    option = {
      ...base(t, cur),
      legend: { show: false },
      tooltip: {
        ...base(t, cur).tooltip,
        formatter: (p) => `${p.name}<br/><b>${fmtFull(p.value, cur)}</b> · ${pct(p.value)}`,
      },
      series: [
        {
          type: 'treemap',
          roam: false,
          nodeClick: false,
          breadcrumb: { show: false },
          width: '100%',
          height: '100%',
          itemStyle: { borderColor: t.surface, borderWidth: 2, gapWidth: 2 },
          label: { color: '#fff', formatter: (p) => `${p.name}\n${pct(p.value)}` },
          data: cats.map(([name, value]) => ({ name, value, itemStyle: { color: colorOf(name) } })),
        },
      ],
    };
  } else {
    const shown = cats.slice(0, 25).reverse();
    option = {
      ...base(t, cur),
      legend: { show: false },
      grid: { ...base(t, cur).grid, top: 8 },
      tooltip: {
        ...base(t, cur).tooltip,
        trigger: 'axis',
        axisPointer: { type: 'shadow' },
        formatter: (ps) => `${ps[0].name}<br/><b>${fmtFull(ps[0].value, cur)}</b> · ${pct(ps[0].value)}`,
      },
      xAxis: valueAxis(t),
      yAxis: { ...catAxis(t, shown.map(([n]) => n)), axisLabel: { color: t.text2 } },
      series: [
        {
          type: 'bar',
          barMaxWidth: 16,
          itemStyle: { borderRadius: [0, 4, 4, 0] },
          label: { show: true, position: 'right', color: t.muted, formatter: (p) => pct(p.value) },
          data: shown.map(([name, value]) => ({ value, itemStyle: { color: colorOf(name) } })),
        },
      ],
    };
    if (cats.length > 25) option.title = { text: `Top 25 of ${cats.length}`, right: 0, bottom: 0, textStyle: { fontSize: 11, color: t.muted, fontWeight: 400 } };
  }
  c.setOption(option, true);
  c.off('click');
  c.on('click', (p) => p.name && onClick(p.name));
}

// 4. Category trends (stacked) ----------------------------------------------
export function renderStack(el, { buckets, series, cur, type, colorOf }) {
  if (!series.length) return empty(el);
  const t = theme();
  const c = prepare(el);
  let data = series.map((s) => ({ ...s }));
  if (type === 'pct') {
    const tot = buckets.map((_, i) => data.reduce((s, d) => s + d.values[i], 0));
    data = data.map((d) => ({ ...d, values: d.values.map((v, i) => (tot[i] ? (v / tot[i]) * 100 : 0)) }));
  }
  const isBar = type === 'bar';
  const z = zoom(buckets.length);
  c.setOption(
    {
      ...base(t, cur),
      tooltip: {
        ...base(t, cur).tooltip,
        trigger: 'axis',
        valueFormatter: type === 'pct' ? (v) => `${v.toFixed(1)}%` : (v) => fmtFull(v, cur),
      },
      legend: { ...base(t, cur).legend, type: 'scroll' },
      grid: { ...base(t, cur).grid, bottom: z.length ? 32 : 8 },
      xAxis: { ...catAxis(t, buckets.map((b) => b.label)), boundaryGap: isBar },
      yAxis: type === 'pct' ? { ...valueAxis(t), max: 100, axisLabel: { color: t.muted, formatter: '{value}%' } } : valueAxis(t),
      dataZoom: z,
      series: data.map((d) => ({
        name: d.name,
        type: isBar ? 'bar' : 'line',
        stack: 'all',
        data: d.values,
        showSymbol: false,
        lineStyle: { width: 0 },
        areaStyle: isBar ? undefined : { opacity: 0.85 },
        itemStyle: { color: colorOf(d.name), borderColor: t.surface, borderWidth: isBar ? 1 : 0 },
        barMaxWidth: 32,
        emphasis: { focus: 'series' },
      })),
    },
    true,
  );
}

// 5. Category × period heatmap -------------------------------------------------
export function renderHeat(el, { buckets, series, cur }) {
  if (!series.length) return empty(el);
  const t = theme();
  const c = prepare(el);
  const cats = series.map((s) => s.name).reverse();
  const pts = [];
  let max = 0;
  series.forEach((s) => {
    const y = cats.indexOf(s.name);
    s.values.forEach((v, x) => {
      if (v > 0) {
        pts.push([x, y, v]);
        if (v > max) max = v;
      }
    });
  });
  el.style.height = `${Math.max(320, cats.length * 22 + 110)}px`;
  c.resize();
  const z = zoom(buckets.length);
  c.setOption(
    {
      ...base(t, cur),
      legend: { show: false },
      tooltip: {
        ...base(t, cur).tooltip,
        formatter: (p) => `${cats[p.value[1]]} · ${buckets[p.value[0]].label}<br/><b>${fmtFull(p.value[2], cur)}</b>`,
      },
      grid: { left: 8, right: 16, top: 8, bottom: z.length ? 80 : 56, containLabel: true },
      xAxis: { ...catAxis(t, buckets.map((b) => b.label)), splitArea: { show: false } },
      yAxis: { ...catAxis(t, cats), axisLabel: { color: t.text2 } },
      dataZoom: z.length ? [{ ...z[0], xAxisIndex: 0 }, { ...z[1], xAxisIndex: 0, bottom: 44 }] : [],
      visualMap: {
        min: 0,
        max: max || 1,
        calculable: true,
        orient: 'horizontal',
        left: 'center',
        bottom: 0,
        itemHeight: 160,
        itemWidth: 12,
        textStyle: { color: t.muted },
        formatter: (v) => fmtShort(v),
        inRange: { color: t.seq.slice(1) },
      },
      series: [
        {
          type: 'heatmap',
          data: pts,
          itemStyle: { borderColor: t.surface, borderWidth: 2, borderRadius: 2 },
          emphasis: { itemStyle: { borderColor: t.text, borderWidth: 1 } },
        },
      ],
    },
    true,
  );
}

// 6. Year over year ----------------------------------------------------------
export function renderYoy(el, { years, cur, mode }) {
  if (!years.length) return empty(el);
  const t = theme();
  const c = prepare(el);
  const latest = years[years.length - 1][0];
  // Older years recede along one sequential ramp; the latest is the accent.
  const ramp = t.seq.slice(1, 5);
  const series = years.map(([y, vals], i) => {
    let v = vals;
    if (mode === 'cumulative') {
      let r = 0;
      v = vals.map((x) => (r += x));
    }
    const isLatest = y === latest;
    const color = isLatest ? t.expense : ramp[Math.floor((i / Math.max(years.length - 1, 1)) * (ramp.length - 1))];
    return {
      name: String(y),
      type: 'line',
      data: v,
      showSymbol: false,
      symbolSize: 8,
      z: isLatest ? 10 : 2,
      lineStyle: { width: isLatest ? 3 : 1.5, opacity: isLatest ? 1 : 0.85 },
      itemStyle: { color },
      endLabel: { show: years.length <= 6 || isLatest, formatter: '{a}', color: t.text2 },
      emphasis: { focus: 'series' },
    };
  });
  c.setOption(
    {
      ...base(t, cur),
      tooltip: { ...base(t, cur).tooltip, trigger: 'axis', order: 'valueDesc' },
      legend: { ...base(t, cur).legend, type: 'scroll' },
      grid: { ...base(t, cur).grid, right: 48 },
      xAxis: { ...catAxis(t, MONTHS), boundaryGap: false },
      yAxis: valueAxis(t),
      series,
    },
    true,
  );
}

// 7. Calendar heatmap --------------------------------------------------------
export function renderCalendar(el, { year, daily, cur }) {
  if (year == null) return empty(el);
  const t = theme();
  const c = prepare(el);
  const pts = [];
  let max = 0;
  for (const [day, v] of daily) {
    const iso = isoOf(day);
    if (iso.startsWith(String(year))) {
      pts.push([iso, v]);
      if (v > max) max = v;
    }
  }
  c.setOption(
    {
      ...base(t, cur),
      legend: { show: false },
      tooltip: {
        ...base(t, cur).tooltip,
        formatter: (p) => `${p.value[0]}<br/><b>${fmtFull(p.value[1], cur)}</b>`,
      },
      visualMap: {
        min: 0,
        max: max || 1,
        calculable: true,
        orient: 'horizontal',
        left: 'center',
        bottom: 0,
        itemHeight: 160,
        itemWidth: 12,
        textStyle: { color: t.muted },
        formatter: (v) => fmtShort(v),
        inRange: { color: t.seq.slice(1) },
      },
      calendar: {
        top: 30,
        left: 36,
        right: 12,
        bottom: 60,
        range: String(year),
        cellSize: ['auto', 'auto'],
        splitLine: { lineStyle: { color: t.border, width: 1 } },
        itemStyle: { color: t.seq[0], borderColor: t.surface, borderWidth: 2 },
        dayLabel: { firstDay: 1, color: t.muted, nameMap: ['S', 'M', 'T', 'W', 'T', 'F', 'S'] },
        monthLabel: { color: t.muted },
        yearLabel: { show: false },
      },
      series: [{ type: 'heatmap', coordinateSystem: 'calendar', data: pts }],
    },
    true,
  );
}

// 8. Account balances ---------------------------------------------------------
export function renderBalances(el, { buckets, accounts, cur, type, colorOf }) {
  if (!accounts.length) return empty(el, 'No accounts match the filters');
  const t = theme();
  const c = prepare(el);
  const total = buckets.map((_, i) => (accounts[0].values[i] == null ? null : accounts.reduce((s, a) => s + (a.values[i] ?? 0), 0)));
  const stacked = type === 'stack';
  const series = accounts.map((a) => ({
    name: a.account.name,
    type: 'line',
    stack: stacked ? 'all' : undefined,
    data: a.values,
    showSymbol: false,
    symbolSize: 8,
    lineStyle: { width: stacked ? 0 : 2 },
    areaStyle: stacked ? { opacity: 0.85 } : undefined,
    itemStyle: { color: colorOf(a.account.key) },
    emphasis: { focus: 'series' },
  }));
  if (accounts.length > 1) {
    series.push({
      name: 'Total',
      type: 'line',
      data: total,
      showSymbol: false,
      symbolSize: 8,
      lineStyle: { width: 2.5, type: 'dashed' },
      itemStyle: { color: t.text },
      z: 10,
    });
  }
  const z = zoom(buckets.length);
  c.setOption(
    {
      ...base(t, cur),
      tooltip: { ...base(t, cur).tooltip, trigger: 'axis', order: 'valueDesc' },
      legend: { ...base(t, cur).legend, type: 'scroll' },
      grid: { ...base(t, cur).grid, bottom: z.length ? 32 : 8 },
      xAxis: { ...catAxis(t, buckets.map((b) => b.label)), boundaryGap: false },
      yAxis: valueAxis(t),
      dataZoom: z,
      series,
    },
    true,
  );
}

// 9. Patterns -----------------------------------------------------------------
export function renderPattern(el, { pattern, cur, type }) {
  const t = theme();
  const c = prepare(el);
  const isWd = type === 'weekday';
  const vals = isWd ? pattern.weekday : pattern.dayOfMonth;
  if (!vals.some((v) => v > 0)) return empty(el);
  c.setOption(
    {
      ...base(t, cur),
      legend: { show: false },
      grid: { ...base(t, cur).grid, top: 16 },
      tooltip: { ...base(t, cur).tooltip, trigger: 'axis', axisPointer: { type: 'shadow' } },
      xAxis: catAxis(t, isWd ? WEEKDAYS : vals.map((_, i) => String(i + 1))),
      yAxis: valueAxis(t),
      series: [
        {
          name: 'Average per day',
          type: 'bar',
          data: vals,
          barMaxWidth: 36,
          itemStyle: { color: t.expense, borderRadius: [4, 4, 0, 0] },
        },
      ],
    },
    true,
  );
}
