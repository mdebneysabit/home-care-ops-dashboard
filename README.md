# Home-Care Operations Dashboard: SQL + interactive dashboard

**Live dashboard:** https://mdebneysabit.github.io/home-care-ops-dashboard/

An end-to-end analytics project for a **fictional** US home-care agency operating in New York, New Jersey,
Pennsylvania and Florida (December 2025 to November 2026). It covers the back-office questions such an agency
asks every week: Are caregivers turning up? Are they on time? Are claims being paid, and if not, why not?

> **All data is synthetic.** `data/generate.py` creates it with a fixed random seed, with a few patterns
> planted on purpose (for example, more missed visits in Pennsylvania). The SQL finds and measures them.
> No real agency, client or caregiver appears anywhere.

## What's here

| Path | What it is |
|---|---|
| `data/generate.py` | Generates the 5 CSV tables (deterministic; seed 20261214) |
| `data/*.csv` | The generated data: 4 payers, 460 caregivers, 720 clients, 119,606 visits, 6,982 claims |
| `sql/01_schema.sql` | PostgreSQL schema with keys, checks and indexes |
| `sql/02_analysis.sql` | 11 analysis queries (the main SQL deliverable) |
| `sql/03_dashboard.sql` | 4 queries that pre-aggregate by month × state × payer type for the dashboard |
| `scripts/run_analysis.py` | Loads the CSVs into PostgreSQL, runs every query, writes `results/` and `dashboard-data.js` |
| `results/*.csv` | The output of every analysis query |
| `index.html` + `dashboard-data.js` | The dashboard: filters, KPI tiles, 8 charts with hover tooltips and table views, light and dark mode |
| `report/` | The PDF report with the queries, results and the public link |

## Data model

```
payers 1───* clients 1───* visits *───1 caregivers
              │
              └──────* claims (one per client per service month) *───1 payers
```

* **visits**: scheduled start, status (Completed / Missed / Cancelled by client), EVV clock-in and clock-out, and
  whether the EVV entry was verified or typed in by hand.
* **claims**: monthly claim per client: billed hours and amount, status (Paid / Denied / Pending), denial reason,
  paid amount and date. Receivables are measured as of 10 December 2026.

## The 11 analysis queries

| # | Question | SQL techniques |
|---|---|---|
| q01 | Headline KPIs for the year | CTEs, `FILTER` aggregates, interval arithmetic |
| q02 | Monthly hours, month-over-month change, 3-month rolling average | `LAG`, windowed `AVG ... ROWS BETWEEN`, named `WINDOW` |
| q03 | Missed-visit rate by state, weekday vs weekend | `FILTER`, `extract(isodow)`, `NULLIF` |
| q04 | Late EVV clock-ins (> 15 min) by state and day type | `CASE`, timestamp + interval comparison |
| q05 | Claim outcomes and collection by payer type | joins, conditional sums and averages |
| q06 | Denial reasons and share of all denials | `sum(count(*)) OVER ()` |
| q07 | Do manual EVV entries lead to denials? | CTE joined on a composite key |
| q08 | Accounts-receivable aging buckets | date subtraction, `CASE` buckets |
| q09 | Caregiver turnover by state | headcount at start/end, leavers ÷ average headcount |
| q10 | Least reliable caregivers (≥ 100 visits) | `HAVING`, `RANK() OVER (PARTITION BY ...)` |
| q11 | Clients receiving < 85% of authorised weekly hours | windowed `MIN`/`MAX` to drop partial first and last weeks |

## Findings (full year, all states)

1. **Pennsylvania misses about twice as many visits** as other states: 5.05% vs 2.4–2.7%.
2. **Weekend clock-ins are late about twice as often** (13.8–18.2% vs 6.9–10.5%); New Jersey is worst on both.
3. **Manual EVV entries drive denials:** 4.0% denial rate when every visit is verified, 16.2% with one manual
   entry, 29.7% with two or more. "EVV mismatch" is 55% of denials ($1.03M billed).
4. **Long-term care insurers pay slowest:** 46.6 days on average vs 11.5 for private pay; $1.82M pending, all < 90 days.
5. **Florida and Pennsylvania lose the most caregivers** (39% and 36% turnover) and have the most under-served
   clients (19.8% and 18.8%).

Because the data is synthetic, these are findings about the planted patterns, not claims about any real agency.

## Run it yourself

```bash
pip install psycopg[binary] pgserver   # pgserver = embedded PostgreSQL 16; or set DATABASE_URL to your own server
python data/generate.py                # optional: the CSVs are already committed
python scripts/run_analysis.py         # loads the data, runs every query, rebuilds results/ and dashboard-data.js
python -m http.server 8000             # then open http://localhost:8000
```

Every query runs in under 100 ms on a laptop.

## How it was built

Md Ebney Sabit designed the project and wrote it with help from Claude (Anthropic's AI assistant), then checked it:
the dashboard's numbers were compared with the SQL output (for example, the KPI tiles match `q01` exactly), and every
chart was looked at in light and dark mode. The charts are hand-written SVG with no chart library; the colour
palette was checked for colour-blind separation.
