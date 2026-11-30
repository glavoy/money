# Money dashboard

A local, read-only web dashboard for exploring the Money app's CSV export
over time: one ledger at a time (Personal, Mulungu, Investments), any date
range, several chart styles. No build step. It's plain HTML/JS with
[ECharts](https://echarts.apache.org) and [PapaParse](https://www.papaparse.com)
loaded from cdnjs.

## Run

```sh
web_dashboard/serve.sh          # then open http://localhost:8000
PORT=9000 web_dashboard/serve.sh
```

The page has to be served over HTTP; opening `index.html` directly
(`file://`) can't read the CSVs. The server only listens on 127.0.0.1 and
sends `Cache-Control: no-store`, so a refresh always picks up new files.

## Update the data

1. In the app, export (Settings → Export) to get `money_export_<date>.zip`.
2. Unzip it into `web_dashboard/data/`, replacing the five files:
   `ledgers.csv`, `accounts.csv`, `categories.csv`, `transactions.csv`,
   `fx_rates.csv`.
3. Refresh the page (or click **Reload data**).

The CSVs are personal data and are gitignored by the repo's `*.csv` rule.
Never commit them.

## What's in it

- **Controls:** ledger tabs, range presets plus custom from/to with ‹ ›
  stepping, grouping (auto/day/week/month/quarter/year), display currency
  (UGX/USD/CAD), account and category multi-selects, note search, and a
  toggle to include rows marked "exclude from report". The whole view is
  kept in the URL hash, so you can bookmark a view.
- **KPIs:** income, expenses, net, savings rate, average monthly spend and
  transaction count, each compared with the previous period of the same
  length.
- **Charts:** income vs expenses (bars/lines/area, optional moving average;
  click a period to list its transactions), cumulative net, category
  breakdown (bars/donut/treemap; click a category to filter everything),
  category trends (stacked area/bars/100%), category heatmap, account
  balances over time (lines/stacked), year-over-year (monthly/cumulative),
  daily calendar heatmap, and day-of-week/day-of-month spending patterns.
- **Tables:** category summary with change vs previous period and
  sparklines, largest transactions, and a sortable, paged transaction list
  with CSV export of the current view.

## Semantics (same as the app)

- Income/expense totals skip transfers and rows marked "exclude from
  report", like `lib/features/reports/report_data.dart`.
- FX conversion ports `FxTable`/`convertWithRate` from
  `lib/shared/currency.dart`: it uses the latest rate on or before the
  transaction date and pivots through UGX.
- Balances use the formula from `AppDatabase.watchBalances`:
  `opening_balance` + income − expenses − transfers out + transfers in
  (including cross-ledger transfers). Each point uses that date's FX rate.

## Files

- `js/data.js`: CSV loading, the FX table and row normalisation.
- `js/aggregate.js`: pure aggregation (ranges, buckets, totals, balances).
- `js/charts.js`: one ECharts renderer per chart.
- `js/app.js`: state, controls, URL hash, and tables.
