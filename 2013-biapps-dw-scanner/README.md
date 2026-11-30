# DW Scanner: Data-Quality Scanner for Oracle BI Applications

*Project code from 2013, archived as is. It is no longer maintained and is kept here for reference. Table names are standard Oracle BI Applications objects.*

## Why this existed: BI Apps in 2013

In 2013 **Oracle BI Applications (BI Apps)** was a major topic in Oracle analytics. BI Apps shipped a prebuilt enterprise data warehouse (the **Oracle Business Analytics Warehouse**, OBAW) with ETL from EBS, PeopleSoft, Siebel and JD Edwards, plus OBIEE dashboards on top.

That year **BI Apps 11.1.1.7.1** replaced the long-standing Informatica + DAC stack (7.9.6.x) with **Oracle Data Integrator (ODI)** and the new Configuration Manager. Many customers were upgrading, re-implementing, or running both stacks side by side, and they had heavily customized warehouses: hundreds of `W_*` tables plus their own `WC_*` custom tables.

The most common source of wrong dashboard numbers was the warehouse plumbing, not the reports themselves:

- A fact row whose `*_WID` foreign key points to a dimension row that does not exist, or that silently fell back to `0` (the "Unspecified" row).
- Duplicate natural keys (`INTEGRATION_ID` + `DATASOURCE_NUM_ID`) after a bad incremental load.
- Broken SCD Type 2 history: two current rows, overlapping effective dates, gaps.
- Exchange-rate columns that don't match `W_EXCH_RATE_G`.

No tool shipped with the product for checking these issues across the whole warehouse. **DW Scanner** filled that gap. It installs into the BI Apps schema, discovers every warehouse table, generates the right checks for each one from the data dictionary, runs them in parallel threads, and produces a per-module, per-data-source health report.

## Key highlight: one parse, one scan, every check

> [!IMPORTANT]
> **DW Scanner checks all the columns of a table in one query that is parsed once and makes one pass over the data, instead of running one query per column.**

The obvious way to validate a fact table runs one query per `*_WID` column:

```sql
SELECT COUNT(*) FROM W_SALES_ORDER_LINE_F WHERE ACCOUNT_REP_WID IS NULL;
SELECT COUNT(*) FROM W_SALES_ORDER_LINE_F WHERE ACCOUNT_REP_WID = 0;
SELECT COUNT(*) FROM W_SALES_ORDER_LINE_F o WHERE NOT EXISTS (SELECT 1 FROM W_EMPLOYEE_D ...);
-- ...repeat for 40-60 WID columns, then for each DATASOURCE_NUM_ID
```

On a large fact table that means more than 150 full scans and as many hard parses. DW Scanner generates **a single statement per table** in which every column contributes conditional counters to one select list:

```sql
SELECT /*+ PARALLEL (4) */
  COUNT(DECODE(ACCOUNT_REP_WID,NULL,1,NULL)) C1_NULL,
  COUNT(DECODE(ACCOUNT_REP_WID,0,1,NULL))    C1_ZERO,
  COUNT(CASE WHEN ... orphan lookup ... END)  C1_OTHER,
  COUNT(DECODE(BOOKED_ON_DT_WID,NULL,1,NULL)) C2_NULL,
  ...                                          -- every *_WID, ETL_PROC_WID, exchange rate
  DATASOURCE_NUM_ID, COUNT(1) COUNT_ALL
FROM W_SALES_ORDER_LINE_F O
WHERE ROW_WID <> 0
GROUP BY DATASOURCE_NUM_ID
```

| | Query per column | DW Scanner |
|---|---|---|
| Statements parsed per table | 3 × columns × data sources | **1** |
| Full scans of the fact table | 3 × columns | **1** (parallel) |
| Results per data source | extra queries | free, via `GROUP BY` |
| Orphan lookups | separate anti-joins | indexed scalar subquery in the same pass |

The same approach is used for the integrity checks. Duplicates on the standard key, on the unique index, SCD history depth, unspecified rows and invalid data sources all come back as **six metrics from one `SELECT`**, using `COUNT(DISTINCT a||'|'||b)` instead of separate `GROUP BY … HAVING` queries. SCD2 validation evaluates **six rules in one pass** by summing them into a bitmask. The result is about three statements per table no matter how wide the table is, which made a full scan of the BI Apps warehouse practical in one run.

Details: [Dynamic SQL Explained → §3](Dynamic%20SQL%20Explained.md#3-wid--etl--exchange-rate-check-sql-that-writes-plsql-l366l488).

## BI Apps concepts in 30 seconds

| Concept | Meaning |
|---|---|
| `W_*_D`, `W_*_F`, `W_*_A`, `W_*_H`, `W_*_DH` | Dimension, fact, aggregate, helper and dimension-hierarchy tables. `WC_*` are customer extensions. |
| `ROW_WID` | Surrogate key of every warehouse row. `ROW_WID = 0` is the special **Unspecified** row that each dimension must have exactly once. |
| `*_WID` | Foreign key on a fact or dimension that holds the `ROW_WID` of another dimension. If the ETL lookup fails, it writes `0`. |
| `INTEGRATION_ID` + `DATASOURCE_NUM_ID` | Natural key from the source system plus the ID of the source instance. This combination must be unique (with `EFFECTIVE_FROM_DT` for SCD2). |
| `EFFECTIVE_FROM_DT`, `EFFECTIVE_TO_DT`, `CURRENT_FLG` | SCD Type 2 history columns. |
| `ETL_PROC_WID` | ID of the ETL run that last touched the row. |
| `LOC_EXCHANGE_RATE`, `GLOBAL1..3_EXCHANGE_RATE` | Document → local/global currency rates, sourced from `W_EXCH_RATE_G` / `W_GLOBAL_CURR_G`. |

## What it checks

| Check | Data rules | Metadata rules |
|---|---|---|
| `WID_CHECK` | For each `*_WID`, per `DATASOURCE_NUM_ID`: count of `NULL`s, count of `0`s (unspecified), count of **orphans** (no matching row in the referenced dimension). | Referenced table/column missing; no index on the referenced key, so the orphan check is skipped. |
| `ETL_CHECK` | `ETL_PROC_WID` null or zero. | `ETL_PROC_WID` missing. |
| `ROW_WID_CHECK` | Dimension has no unspecified row, or has more than one. | `ROW_WID` missing, nullable, or without a unique index. |
| `INTEGRATION_CHECK` | Duplicates on the natural key. | No unique key on `INTEGRATION_ID`; it is nullable; the key is missing `DATASOURCE_NUM_ID`/`EFFECTIVE_FROM_DT`; or it has extra columns such as `ROW_WID`/`ETL_PROC_WID`. Suggests a `CREATE INDEX`. |
| `SCDII_CHECK` | From ≥ to date, invalid `CURRENT_FLG`, null from date, latest row not current, older row still current, gaps between versions. | Required SCD2 columns missing. |
| `EXCHG_RATE_CHECK` | Rate ≠ 1 when document currency = target currency; rate not found in `W_EXCH_RATE_G`. | `DOC_CURR_CODE`, `LOC_CURR_CODE` or `DATASOURCE_NUM_ID` missing. |
| `DATASOURCE_CHECK` | `DATASOURCE_NUM_ID` null or negative. | n/a |

Every failure is stored with a ready-to-run **drill-down `SELECT`** that returns the offending rows, so a developer can go straight from the report to the bad data.

## How it runs

```mermaid
flowchart LR
  A[DWS_INIT.sql<br/>create repository] --> B[DWS_INIT_POST.sql<br/>seed module + FK metadata]
  B --> C[DWS_SETUP.sql<br/>discover tables & columns]
  C --> U[DWS_UPLOAD.sql<br/>apply user edits]
  U --> P[DWS_PRE_RUN.sql<br/>new RUN_ID, balance threads]
  P --> T1[DWSCANNER.sql<br/>thread 1]
  P --> T2[DWSCANNER.sql<br/>thread 2]
  P --> T3[DWSCANNER.sql<br/>thread N]
  T1 & T2 & T3 --> R[DWS_QUERIES.xml<br/>report queries]
```

The scripts are anonymous PL/SQL blocks with JDBC-style `?` bind parameters. A small front-end ran them: it installed the repository, started one session per thread, polled `X_DWS_INFO` for progress, and pulled the report queries into a workbook. That front-end is not part of this archive.

| File | Role |
|---|---|
| [`DWS_INIT.sql`](sql/DWS_INIT.sql) | Creates the repository: four physical tables and a set of views (see *Design notes*). It is idempotent and only rebuilds when tables are missing. |
| [`DWS_INIT_POST.sql`](sql/DWS_INIT_POST.sql) | One-time seed (~10K rows): initial status/parameters, plus the shipped knowledge base that maps ~580 tables to a module (Financials, HR, SCM, CRM…) and records which dimension every `*_WID` points to. The mappings come from DAC metadata (`WID_TABLE`) and from back-tracing ODI mappings (`ODI_WID_TABLE`). |
| [`DWS_SETUP.sql`](sql/DWS_SETUP.sql) | Reads `ALL_TABLES`/`ALL_TAB_COLUMNS`, registers every `W*_(D\|F\|A\|DH\|H)` table, and uses regex column discovery to decide which checks apply. Picks the BI Apps schema automatically, detects ODI vs DAC (`W_ETL_EVENT_LOG`), and merges the seed data. |
| [`DWS_UPLOAD.sql`](sql/DWS_UPLOAD.sql) | Applies user edits from the setup sheet: module, include/exclude per table or column, table owner email, and FK overrides. |
| [`DWS_PRE_RUN.sql`](sql/DWS_PRE_RUN.sql) | Creates a `RUN_ID` (`YYYYMMDDHH24MI`), skips unselected modules, and **load-balances tables across N threads**. It can also *resume* a failed run by re-queuing only the tables that did not finish. |
| [`DWSCANNER.sql`](sql/DWSCANNER.sql) | The scanner itself: one instance per thread. It processes its queue of tables and builds and runs the dynamic SQL for each one. |
| [`DWS_QUERIES.xml`](sql/DWS_QUERIES.xml) | Report queries: job status, data-check detail, metadata-check detail, data/metadata health matrices by module and data source, setup sheets, and the FK provenance list. |

## The dynamic SQL

Most of the interesting code is in how `DWSCANNER.sql` generates SQL. No check is hard-coded to a table. Instead, the scanner looks at the table's columns, indexes and FK metadata, then writes **one wide aggregate query per table**, so each table is scanned once regardless of how many `*_WID` columns it has.

**[Dynamic SQL Explained](Dynamic%20SQL%20Explained.md)** walks through each generated statement with real examples.

## Companion: real-time time dimension (`DAY_DIM.sql`)

BI Apps was a **nightly batch** warehouse. ETL loaded `W_DAY_D` and the other calendar tables, then looked up a `*_DT_WID` surrogate key for every date on every fact row. That only works when an ETL run sits between the source and the report.

[`DAY_DIM.sql`](sql/DAY_DIM.sql) was the alternative for **real-time BI**: OBIEE reporting directly on the transactional tables (EBS), where no ETL computes `DATE_WID`s. It removes the need for ETL in two ways.

**1. The whole calendar is one short SQL statement.** No load job and no seed file: a row generator on `DUAL` produces every date, and every attribute is derived inline.

```sql
CREATE MATERIALIZED VIEW RT_DIM_DAY BUILD IMMEDIATE AS
SELECT DIM_DATE                         AS CAL_DATE,
       TO_CHAR(DIM_DATE,'MM')           AS CAL_MONTH,
       TO_CHAR(DIM_DATE,'YYYY')         AS CAL_YEAR,
       RTRIM(TO_CHAR(DIM_DATE,'Day'))   AS DAY_NAME,
       1 + DIM_DATE - TRUNC(DIM_DATE,'YY') AS DAY_OF_YEAR,
       ...
       DIM_DATE                         AS ROW_START_TIME,
       DIM_DATE + 1                     AS ROW_END_TIME
FROM (SELECT DATE '1990-01-01' + ROWNUM - 1 AS DIM_DATE
      FROM DUAL CONNECT BY ROWNUM < DATE '2020-12-31' - DATE '1990-01-01');
```

It is materialized once, with a unique index on the date and bitmap indexes on the low-cardinality attributes, so OBIEE gets warehouse-style star-join performance. Week, month, quarter and year are **plain views** over the same table, each filtered to the row that starts its period (`DAY_NAME='Sunday'`, `DAY_OF_MONTH='01'`, …). There is one source of truth and nothing to keep in sync.

**2. Join on a time range, not a surrogate key.** Every level exposes `ROW_START_TIME` / `ROW_END_TIME` as a half-open interval, and the RPD joins the source table's raw timestamp straight to it:

```sql
fact.CREATION_DATE >= dim.ROW_START_TIME AND fact.CREATION_DATE < dim.ROW_END_TIME
```

- **No WID lookup.** A transaction is reportable as soon as it is committed.
- **No `TRUNC()` on the fact column**, so indexes on the OLTP date column can still be used, and timestamps with a time-of-day fall into the right day.
- **Any level joins directly.** A fact can join to `RT_DIM_MONTH` or `RT_DIM_YEAR` at that grain with the same predicate.

The same idea extends to the **fiscal calendar**. `RT_DIM_GL_PERIOD` reads EBS `GL_PERIODS` directly and derives quarter and year end dates with `MAX() OVER (PARTITION BY …)`. `RT_DIM_GL_PERIOD_DAY` expands each period into days by range-joining `RT_DIM_DAY`. Reports must filter on `PERIOD_SET_NAME`, `PERIOD_TYPE` and `ADJUSTMENT_PERIOD_FLAG`, because adjustment periods overlap regular ones.

| | BI Apps (nightly batch) | `DAY_DIM.sql` (real-time) |
|---|---|---|
| Calendar build | ETL load of `W_DAY_D` and others | one `CONNECT BY` query, materialized once |
| Fact → date join | `*_DT_WID = ROW_WID` (ETL lookup) | `timestamp >= ROW_START_TIME AND < ROW_END_TIME` |
| Data latency | last ETL run | committed transaction |
| Fiscal calendar | ETL from `GL_PERIODS` | view over `GL_PERIODS` |

## Design notes

- **One physical table, many views.** Almost all configuration and state lives in a single key-value table, `X_DWS_MASTER`, discriminated by `RESULT_TYPE` (`#STATUS#`, `#PARAM#`, `#RUN#`, `#MODULE#`, `#OWNER#`, `WID_CHECK`…). Typed, *updatable* views (`X_DWS_STATUS`, `X_DWS_MODULE`, `X_DWS_WID`, `X_DWS_CHECK`, `X_DWS_RUN`, `X_DWS_PARAM`) give each slice meaningful column names. Installing into a customer's warehouse schema only adds four tables. The layout is documented in the `<DUMMY>` block of `DWS_QUERIES.xml`.
- **Status as a lock.** `X_DWS_STATUS.STATUS` works as a state machine and mutex: `0` idle, `-1` locked by setup/upload/pre-run, `1` running, `2` finished (waiting for the front-end to collect results), `3` finished with exceptions (resumable).
- **Thread balancing.** Each table gets a cost of `SUM(AVG_ROW_LEN+1) × number of checks`. Tables are ranked by size and cut into rounds of N. Within each round, `ROW_NUMBER() OVER (… ORDER BY DBMS_RANDOM.VALUE)` deals them to threads 1..N, so each thread gets one table of each size class. Progress percentages are weighted by the same cost.
- **Fail soft.** Every table runs inside its own exception block. A failure is written to `X_DWS_MSG` as `#EXCEPTION`, together with the generated SQL and `DBMS_UTILITY.FORMAT_ERROR_BACKTRACE`, and the thread moves on. A rerun with the same `RUN_ID` retries only the failed tables.
- **Scan feature bits.** `X_DWS_PARAM.SCAN_FLAG_BIT` turns on the expensive checks: `1` cross-WID orphan lookup, `2` exchange-rate validation, `4` integration checks. The seed sets it to `101`. That reads like the binary string "1-0-1", and as the decimal number 101 (`1100101`) it happens to give the same result: orphan checks on, exchange-rate checks off.

## Known quirks (left as is)

This is an archive, so the code has not been fixed. Some issues found while writing this up:

- `L_DUP_FLG` is never initialized, so the duplicate-key branch of `INTEGRATION_CHECK` (`DWSCANNER.sql` ~L659/L773) never runs, and only the SCD path is taken.
- In the SCD2 summary query, `COUNT(BITAND(FLG,n))` counts every row, because `BITAND` returns `0`, not `NULL`. Each per-rule count therefore equals the total. It should be `COUNT(NULLIF(BITAND(FLG,n),0))`. Every SCD message also prints `L_STD_COL` as its count.
- The "delete removed columns" step in `DWS_SETUP.sql` compares `U.COLUMN_NAME = U.COLUMN_NAME` (should be `M.`), so it never removes anything.
- The global-currency exchange-rate subqueries don't prefix `W_EXCH_RATE_G`/`W_GLOBAL_CURR_G` with the schema owner, unlike the local-currency one.
- `DAY_DIM.sql`:
  - `CAL_QTR` is `CEIL(MM/4)`. It should be `CEIL(MM/3)`, because April currently falls in Q1.
  - The row generator stops at 30-Dec-2020 (an off-by-one in `ROWNUM <`), and the range ended in 2020 anyway.
  - `CAL_WEEK` is `00` when 1 January is a Sunday.
  - `'Day'` and `TRUNC(…,'Day')` depend on `NLS_DATE_LANGUAGE`/`NLS_TERRITORY`, so the `DAY_NAME='Sunday'` filter is locale-sensitive.
  - `RT_DIM_GL_PERIOD_DAY.YEAR_END_DATE` is mapped from `YEAR_START_DATE`.
- Table/column names are concatenated straight into SQL. They come from the data dictionary rather than user input, but a modern version would use `DBMS_ASSERT.ENQUOTE_NAME`.
