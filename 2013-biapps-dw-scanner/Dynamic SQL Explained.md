# Dynamic SQL Explained

How [`DWSCANNER.sql`](sql/DWSCANNER.sql) turns data-dictionary metadata into checks. Line numbers refer to that file.

The scanner never contains a query for a specific table. For each table in its thread queue it:

1. **Discovers** which standard BI Apps columns exist (`COL_CHECK`, regex over `ALL_TAB_COLUMNS`, L166).
2. **Reads** indexes (`ALL_INDEXES`/`ALL_IND_COLUMNS`) and FK metadata (`X_DWS_CHECK`).
3. **Builds** SQL text by concatenation, keeping the same predicates to reuse later as drill-down queries.
4. **Runs** it with `EXECUTE IMMEDIATE`, logging the text first so a failure can be reproduced.

> [!IMPORTANT]
> **The core idea is one parse and one scan per check type.** Each table gets one statement for every WID, ETL and exchange-rate column (§3), one for all key and integrity metrics (§4), and one for all SCD2 rules (§5). That is about three queries per table, however many columns it has.

Five kinds of dynamic statement are generated, in this order.

---

## 1. Column discovery: `COL_CHECK` (L166)

```sql
SELECT CAST(RTRIM(XMLAGG(XMLELEMENT(C, COLUMN_NAME||',')).EXTRACT('//text()'), ',') AS VARCHAR2(400))
FROM   ALL_TAB_COLUMNS
WHERE  REGEXP_LIKE(COLUMN_NAME, :regex) AND TABLE_NAME = :t AND OWNER = :o;
```

Returns the matching column name(s), or `NULL`. The regexes absorb naming drift across BI Apps versions and customer extensions:

| Variable | Regex | Matches |
|---|---|---|
| `C_EFF_FM_DT` | `^EFFECTIVE_F(R)?(O)?M_D(A)?T(E)?$` | `EFFECTIVE_FROM_DT`, `EFFECTIVE_FM_DATE`, … |
| `C_CURR_FLAG` | `CURRENT_FL(A)?G$` | `CURRENT_FLG`, `CURRENT_FLAG` |
| exchange rates | `(LOC\|GLOBAL[[:digit:]]?)_EXCH(ANGE\|G)?_R(A)?T(E)?[[:digit:]]?$` | `LOC_EXCHANGE_RATE`, `GLOBAL1_EXCHANGE_RATE`, `GLOBAL2_EXCHG_RT`, … |

`XMLAGG` is used instead of `LISTAGG` to avoid the 4000-byte `VARCHAR2` limit while aggregating. The variables found here (`C_ROW_WID`, `C_INTEGRATION`, `C_DATASRC_NUM`, …) decide which fragments get appended to every statement below. A missing column usually produces a `#METADATA#` message instead of a query.

---

## 2. Empty-table probe (L287)

```sql
SELECT COUNT(*), COUNT(DECODE(ROW_WID,0,1,NULL))
FROM   OBAW.W_SALES_ORDER_LINE_F
WHERE  ROWNUM <= 3
```

This reads at most three rows. If the table is empty, or holds only the `ROW_WID = 0` Unspecified row, every data check is skipped (`'No data loaded'` / `'Only unspecified row loaded'`). If the table has no `ROW_WID`, the fragment becomes the constant `0`.

*Pattern used everywhere:* `COUNT(DECODE(col, value, 1, NULL))` is a conditional count. `DECODE` treats `NULL = NULL` as a match, so `DECODE(col, NULL, 1, NULL)` counts nulls, which a `CASE … = NULL` cannot do.

---

## 3. WID / ETL / exchange-rate check: SQL that writes PL/SQL (L384–L510)

This is the core of the scanner. A fact table can have 30–60 `*_WID` columns. Running one query per column would scan a large fact table dozens of times. Instead the scanner builds **one** select list with three counters per column and wraps it in a **generated anonymous PL/SQL block** that writes the results.

Two strings are built side by side in the loop over `C_TAB_COL`:

- `DYN_STMT0`: the select-list fragments.
- `DYN_STMT1`: one `INSERT INTO X_DWS_RESULT` per column, reading those fragments back from the cursor record `R1`.

### 3a. Per-column fragments

For column number *i*, the scanner always adds:

```sql
COUNT(DECODE(<col>,NULL,1,NULL)) Ci_NULL,
COUNT(DECODE(<col>,0,1,NULL))    Ci_ZERO,
```

then a third counter, `Ci_OTHER`, which depends on the check type:

**`WID_CHECK`: orphan detection (L442–L481).** The referenced dimension (`FK_TABLE`) and key (`FK_COLUMN`, usually `ROW_WID`, sometimes `SCD1_WID` for ODI-traced keys) come from the seeded metadata. Before generating the lookup, the scanner checks `ALL_IND_COLUMNS` for an index **led by** that key (`C_INDEX_CHECK`), because the lookup is a correlated scalar subquery run once per row:

```sql
COUNT(CASE WHEN NVL(PRODUCT_WID,0)=0 THEN NULL
           WHEN (select max(ROW_WID) from OBAW.W_PRODUCT_D
                 where ROW_WID = o.PRODUCT_WID) IS NULL THEN 1 END) C3_OTHER,
```

`NULL` and `0` are excluded because they are already counted, so `Ci_OTHER` counts only true orphans. `MAX()` guarantees exactly one row back, so the subquery never raises `ORA-01427`. The FK table and column can come from the user's setup sheet, so both are checked with `DBMS_ASSERT.SIMPLE_SQL_NAME` before being concatenated. An invalid name is treated as a missing FK (`SKIP-INVALID`). The table and owner being scanned are checked the same way with `SIMPLE_SQL_NAME` and `SCHEMA_NAME`. If no supporting index exists, the fragment becomes `0 Ci_OTHER` and the status becomes `SKIP-NO-INDEX`. The skipped predicate is still saved so a person can run it by hand.

**`EXCHG_RATE_CHECK` (L397–L435).** For `LOC_EXCHANGE_RATE` the target currency is the row's own `LOC_CURR_CODE`. For `GLOBALn_*` it is `W_GLOBAL_CURR_G.GLOBALn_CURR_CODE` for that data source:

```sql
COUNT(CASE WHEN NVL(LOC_EXCHANGE_RATE,0)=0 THEN NULL
           WHEN DOC_CURR_CODE = LOC_CURR_CODE AND LOC_EXCHANGE_RATE <> 1 THEN 1
           WHEN DOC_CURR_CODE <> LOC_CURR_CODE AND NOT EXISTS (
                select 1 from OBAW.w_exch_rate_g a
                where a.to_curcy_cd = o.loc_curr_code
                and   a.from_curcy_cd = o.doc_curr_code
                and   a.datasource_num_id = o.datasource_num_id
                and   a.exch_rate = o.LOC_EXCHANGE_RATE) THEN 1 END) C5_OTHER,
```

Same-currency rows must have a rate of exactly 1. Every other rate must exist in the warehouse rate table.

**`ETL_CHECK`.** Only null/zero counts. `Ci_OTHER` is `0`.

Each predicate (the text inside `COUNT(...)`) is also written to `X_DWS_MSG` as the *action* for that column (`LOG_MSG(..., '#', ..., L_COMMENT)`), to be reused in step 3d.

### 3b. The generated block

After the loop, both strings are wrapped (L496):

```sql
DECLARE
CURSOR C1 IS
SELECT /*+ PARALLEL (4) */
COUNT(DECODE(ACCOUNT_REP_WID,NULL,1,NULL)) C1_NULL, COUNT(DECODE(ACCOUNT_REP_WID,0,1,NULL)) C1_ZERO,
COUNT(CASE WHEN NVL(ACCOUNT_REP_WID,0)=0 THEN NULL WHEN (select max(ROW_WID) from OBAW.W_EMPLOYEE_D where ROW_WID=o.ACCOUNT_REP_WID) IS NULL THEN 1 END) C1_OTHER,
COUNT(DECODE(BOOKED_ON_DT_WID,NULL,1,NULL)) C2_NULL, COUNT(DECODE(BOOKED_ON_DT_WID,0,1,NULL)) C2_ZERO,
COUNT(CASE WHEN NVL(BOOKED_ON_DT_WID,0)=0 THEN NULL WHEN (select max(ROW_WID) from OBAW.W_DAY_D where ROW_WID=o.BOOKED_ON_DT_WID) IS NULL THEN 1 END) C2_OTHER,
COUNT(DECODE(ETL_PROC_WID,NULL,1,NULL)) C3_NULL, COUNT(DECODE(ETL_PROC_WID,0,1,NULL)) C3_ZERO,
0 C3_OTHER,
-- ... one triple per *_WID column ...
NVL(TO_CHAR(DATASOURCE_NUM_ID), 'NULL') DATASOURCE_NUM_ID, COUNT(1) COUNT_ALL
FROM OBAW.W_SALES_ORDER_LINE_F O WHERE ROW_WID<>0 GROUP BY DATASOURCE_NUM_ID;
BEGIN
FOR R1 IN C1 LOOP
INSERT INTO X_DWS_RESULT VALUES(201311041530,'WID_CHECK','W_SALES_ORDER_LINE_F','ACCOUNT_REP_WID',R1.DATASOURCE_NUM_ID,'PROCESS',R1.COUNT_ALL,0,R1.C1_OTHER,R1.C1_NULL, R1.C1_ZERO);
INSERT INTO X_DWS_RESULT VALUES(201311041530,'WID_CHECK','W_SALES_ORDER_LINE_F','BOOKED_ON_DT_WID',R1.DATASOURCE_NUM_ID,'PROCESS',R1.COUNT_ALL,0,R1.C2_OTHER,R1.C2_NULL, R1.C2_ZERO);
INSERT INTO X_DWS_RESULT VALUES(201311041530,'ETL_CHECK','W_SALES_ORDER_LINE_F','ETL_PROC_WID',R1.DATASOURCE_NUM_ID,'PROCESS',R1.COUNT_ALL,0,R1.C3_OTHER,R1.C3_NULL, R1.C3_ZERO);
END LOOP;
COMMIT;
END;
```

The design choices:

- **One full scan per table.** All WID columns are checked in a single pass with `PARALLEL(4)`.
- **Per data source.** `GROUP BY DATASOURCE_NUM_ID` gives one result row per source system (EBS vs. PeopleSoft vs. flat file…), which is how BI Apps teams split up work. If the table has no `DATASOURCE_NUM_ID`, the literal `'NA'` is selected and the `GROUP BY` is dropped.
- **`ROW_WID<>0`.** The Unspecified row is excluded so it doesn't count as a zero-WID error.
- **Why generate PL/SQL rather than `INSERT … SELECT`?** The aggregate returns one *wide* row per data source, but the results table is *narrow* (one row per column). The generated `FOR` loop unpivots it. `UNPIVOT` arrived in 11g and wasn't available on every warehouse back then.
- **Run ID and names are literals** inside the generated block, so the block is self-contained and can be pasted into SQL*Plus. Before running, the whole text is logged as `#SQL#` (L504). On failure it is logged again with `SQLERRM` as `#EXCEPTION`.

If a table has no WID columns but does have `DATASOURCE_NUM_ID`, a smaller block (L490) still records row counts per data source, which feed the health matrix.

### 3c. Status and invalid %

The scanner reads back what the block inserted (`C_RESULTS`, L514) and computes:

```
INVALID_PERCENT = (COUNT_ZERO + COUNT_NULL + COUNT_OTHER) / COUNT_ALL × 100
```

| Result | Status |
|---|---|
| no nulls, no orphans, no zeros | `PASSED` |
| zeros only (unspecified) | `WARNING` |
| any null or orphan | `FAILED` |
| skipped lookup, otherwise clean | `SKIPPED` |

### 3d. Drill-down query

The predicate saved in step 3a is wrapped into a query the report shows next to the failure (L542):

```sql
SELECT * FROM W_SALES_ORDER_LINE_F o
WHERE DATASOURCE_NUM_ID = 4
AND CASE WHEN NVL(ACCOUNT_REP_WID,0)=0 THEN NULL
         WHEN (select max(ROW_WID) from OBAW.W_EMPLOYEE_D where ROW_WID=o.ACCOUNT_REP_WID) IS NULL THEN 1 END IS NOT NULL
```

The same text that *counted* the bad rows now *returns* them, so the count and the drill-down cannot disagree.

---

## 4. Key and integrity summary: one row, six metrics (L595–L759)

### 4a. Find the unique key from metadata (`C_UNQ_IND`, L92)

For `INTEGRATION_ID`, the cursor lists every valid unique index that contains it, with its columns (`LISTAGG` by position) and which of them are nullable. The candidates are ranked so the best match comes last in the loop. The scanner then compares that index with the BI Apps standard key:

```
standard key = INTEGRATION_ID [, DATASOURCE_NUM_ID] [, EFFECTIVE_FROM_DT]
```

String surgery with `REGEXP_INSTR`/`REGEXP_REPLACE` over `'(^|,)COL,'` produces the metadata findings:

- *No unique key on INTEGRATION_ID* / *Multiple unique key – verifying X*
- *Make INTEGRATION_ID not nullable*
- *ROW_WID / ETL_PROC_WID not required in unique key*
- *Missing index columns: DATASOURCE_NUM_ID*
- *Additional index columns: …*

`ROW_WID` gets a similar check (L705): is it a primary key (unique and not null), unique but nullable, or not indexed at all?

### 4b. The generated summary query

Both column lists are turned into a single concatenated expression (`','` → `||'|'||`), so `COUNT(DISTINCT …)` can measure uniqueness without a `GROUP BY … HAVING`:

```sql
SELECT COUNT(*) C_ALL,
       COUNT(DISTINCT INTEGRATION_ID||'|'||DATASOURCE_NUM_ID||'|'||EFFECTIVE_FROM_DT) C_STD,
       COUNT(DISTINCT <actual unique-index columns joined the same way>)            C_IND,
       COUNT(DISTINCT INTEGRATION_ID||'|'||DATASOURCE_NUM_ID)                        C_SCD,
       COUNT(DECODE(ROW_WID, 0, 1, NULL))                                             R_ZERO,
       COUNT(CASE WHEN NVL(DATASOURCE_NUM_ID,-1) < 0 THEN 1 ELSE NULL END)            DS_INV
FROM OBAW.W_CUSTOMER_D
```

Each `COUNT(DISTINCT key)` is subtracted from `COUNT(*)` to give a duplicate count. The `C_IND` comparison is generated when scan bit `4` (integration checks) is on. When it is off, only the standard key and SCD metrics are computed. Columns that don't apply become literal `NULL`, `0` or `-1` sentinels, so the `INTO` list is always the same six variables:

| Metric | Use |
|---|---|
| `C_ALL − C_STD` | duplicates on the **standard** BI Apps key |
| `C_ALL − C_IND` | duplicates on the key **as indexed**. `-1` means no unique index exists, and the report suggests `CREATE INDEX <T>_PK1 ON <T>(...)` |
| `C_ALL − C_SCD` | how many rows are *historical versions*. If > 0, the table has real SCD2 history and step 5 runs |
| `R_ZERO` | count of unspecified rows: a dimension must have exactly one (`No unspecified row_wid` / `Multiple unspecified row_wid`) |
| `DS_INV` | rows with null/negative `DATASOURCE_NUM_ID` → `DATASOURCE_CHECK` |

---

## 5. SCD Type 2 validation: windows plus a bitmask (L831–L931)

This step only runs when step 4 found more than one row per natural key.

### 5a. Inner query: neighbours in each history chain

```sql
SELECT CURRENT_FLG CURR_FLG, DATASOURCE_NUM_ID, INTEGRATION_ID,
       EFFECTIVE_FROM_DT EFF_FM_DT, EFFECTIVE_TO_DT EFF_TO_DT,
       LEAD(CURRENT_FLG)    OVER (PARTITION BY DATASOURCE_NUM_ID, INTEGRATION_ID
                                  ORDER BY EFFECTIVE_FROM_DT, EFFECTIVE_TO_DT) LD_CR_FLG,
       LAG(EFFECTIVE_TO_DT) OVER (PARTITION BY DATASOURCE_NUM_ID, INTEGRATION_ID
                                  ORDER BY EFFECTIVE_FROM_DT, EFFECTIVE_TO_DT) LAG_TO_DT
FROM OBAW.W_EMPLOYEE_D O
WHERE ROW_WID<>0
AND EXISTS (SELECT 1 FROM OBAW.W_EMPLOYEE_D
            WHERE ROWID<>O.ROWID AND INTEGRATION_ID=O.INTEGRATION_ID
            AND DATASOURCE_NUM_ID=O.DATASOURCE_NUM_ID)
```

The `EXISTS … ROWID<>O.ROWID` filter keeps only keys that have more than one version, so single-version rows never reach the window sort. Real column names (`EFFECTIVE_FM_DATE`, `CURRENT_FLAG`, …) are aliased to fixed names, so the outer query can be static text.

### 5b. Outer query: one bit per rule

```sql
SELECT COUNT(1), COUNT(NULLIF(BITAND(FLG,1),0)), COUNT(NULLIF(BITAND(FLG,2),0)), ... COUNT(NULLIF(BITAND(FLG,32),0))
FROM (SELECT  CASE WHEN EFF_FM_DT >= EFF_TO_DT                   THEN  1 ELSE 0 END
            + CASE WHEN CURR_FLG NOT IN ('N','Y')                THEN  2 ELSE 0 END
            + CASE WHEN EFF_FM_DT IS NULL                        THEN  4 ELSE 0 END
            + CASE WHEN LD_CR_FLG IS NULL     AND CURR_FLG <> 'Y' THEN  8 ELSE 0 END
            + CASE WHEN LD_CR_FLG IS NOT NULL AND CURR_FLG =  'Y' THEN 16 ELSE 0 END
            + CASE WHEN EFF_FM_DT <> LAG_TO_DT                   THEN 32 ELSE 0 END FLG
      FROM (<5a>)
      WHERE <same sum> > 0)
```

| Bit | Rule | Message |
|---|---|---|
| 1 | from ≥ to | *SCD from_date >= to_date* |
| 2 | flag not Y/N | *SCD invalid current_flag* |
| 4 | from date null | *SCD null from_date* |
| 8 | latest version not current (`LEAD` is null) | *SCD current_flag <> Y for latest record* |
| 16 | older version still current (`LEAD` exists) | *SCD current_flag = Y for old records* |
| 32 | gap or overlap with previous version | *SCD from_dt is not updated correctly* |

Combining the rules into one bitmask lets a single pass evaluate all six. `NULLIF(BITAND(FLG,n),0)` turns "bit not set" into `NULL`, so each `COUNT` returns the number of rows that break that rule. `BITAND` alone returns `0`, which `COUNT` would still count.

### 5c. Drill-down per rule

For each rule that fires, the scanner generates a query that returns the **whole history chain** of every affected key, not just the bad row, with an `ERROR_IND` label on the offending version:

```sql
SELECT CASE WHEN LD_CR_FLG IS NOT NULL AND CURR_FLG = 'Y'
            THEN 'SCD current_flag = Y for old records' END ERROR_IND, O.*
FROM (<5a> AND (DATASOURCE_NUM_ID, INTEGRATION_ID) IN
        (SELECT DATASOURCE_NUM_ID, INTEGRATION_ID FROM (<5a>)
         WHERE LD_CR_FLG IS NOT NULL AND CURR_FLG = 'Y')) O
ORDER BY 3,4,5,6
```

Seeing the full chain, ordered by key and dates, is usually enough to tell which ETL run broke the history.

---

## Summary

| # | Statement | Built from | Executed as |
|---|---|---|---|
| 1 | Column discovery | regex + `ALL_TAB_COLUMNS` | static cursor/function |
| 2 | Empty probe | `ROW_WID` present? | `EXECUTE IMMEDIATE … INTO` |
| 3 | WID/ETL/FX counters | FK metadata + index check + currency columns | generated **PL/SQL block** with `EXECUTE IMMEDIATE` |
| 4 | Key/integrity summary | unique-index analysis + standard columns | `EXECUTE IMMEDIATE … INTO` (6 vars) |
| 5 | SCD2 bitmask | SCD columns, window functions | `EXECUTE IMMEDIATE … INTO` (7 vars) |
| – | Drill-downs | the same predicates | stored as text in `X_DWS_MSG.ACTION` |

The approach throughout: **inspect the data dictionary, generate the least SQL that answers every question in one scan, and keep each predicate as text so the same logic produces the count, the status and the drill-down query.**
