# 02 Read Oracle

**Question.** Can DuckDB read Oracle tables with correct types, and does it push filters down?

Setup: Oracle AI Database 26ai Free in Docker on the same host, `oracle_scanner` extension 0.9.0, DuckDB v2.0.1, no Oracle client installed. Run on 2026-12-12.

Tables appear directly under the attached database (`o.T_ORDERS`), scoped to the connecting user's schema.

## Type mapping

| Oracle type | DuckDB type | Value correct? | Notes |
|---|---|---|---|
| NUMBER (unconstrained), default setting | VARCHAR | Yes, as text | `123456789.123456789` arrives as a string |
| NUMBER (unconstrained), `decimal(38,10)` setting | DECIMAL(38,10) | Yes | The setting must be set **before** `ATTACH`; setting it afterwards has no effect |
| NUMBER(10), NUMBER(18) | BIGINT | Yes | |
| NUMBER(18,4) | DECIMAL(18,4) | Yes | |
| DATE (with time part) | TIMESTAMP | Yes | Time part kept (`13:14:15`) |
| DATE `0001-01-01` | TIMESTAMP | Shifted | Arrives as `0001-12-30 (BC)`, two days earlier. See caveats. |
| TIMESTAMP(6) | TIMESTAMP | Yes | Microseconds kept, including `9999-12-31 23:59:59.999999` |
| VARCHAR2 with non-ASCII | VARCHAR | Yes | |
| NVARCHAR2 with non-ASCII | VARCHAR | Yes | |
| CLOB (8000 chars) | VARCHAR | Length correct | Checked by length only |
| NULLs in every column | | Yes | |

## Pushdown

Filter pushed down: yes. Aggregate pushed down: yes. Oracle returned one row.

Oracle SQL observed:

    SELECT CAST(COUNT(*) AS NUMBER(18,0)) "C0", CAST(SUM("AMOUNT") AS NUMBER(38,2)) "C1"
    FROM "T_ORDERS"
    WHERE "ORDER_DATE" >= TO_DATE('2025-01-01 00:00:00', 'YYYY-MM-DD HH24:MI:SS') AND "CUSTOMER_ID" = 42

## Speed (1,000,000 rows, 5 columns, idle machine)

| Operation | Seconds | Rows/sec |
|---|---|---|
| Oracle -> DuckDB | 1.5 | 682,000 |
| Oracle -> SQL Server, one statement (copy through) | 9.8 | 102,000 |
| Oracle -> DuckDB, then DuckDB -> SQL Server (two statements) | 1.5 + 1.4 = 2.9 | 345,000 |

Streaming straight from Oracle into SQL Server is about 3.4 times slower than landing the rows in DuckDB first and writing from there. The likely cause is that the direct path does not get parallel writers, but this was not confirmed.

## Copy-through fidelity in SQL Server

Counts and sums match: yes (1,000,000 rows, total 249,995,000.00 on all three systems).

Column types created for `T_ORDERS`: `bigint`, `decimal(12,2)`, `datetime2(6)`, and `nvarchar(max)` for the string column.

The type table `T_TYPES` failed to copy as a whole because of its year-1 date (see caveats; the error is in `out/copy_through.log`). It was then copied with that one value replaced by NULL, a one-off command that was not saved to a log. In that copy `NUMBER(18,4)` became `decimal(18,4)`, both timestamps became `datetime2(6)`, every string and CLOB column became `nvarchar(max)`, the non-ASCII text matched, and the CLOB had length 8000.

## Caveats

- **Very old dates shift, and year-1 dates cannot be copied to SQL Server.** `0001-01-01` arrived two days earlier, in 1 BC. That fits a conversion from the Julian calendar Oracle uses for early dates, in which case every date before October 1582 would be affected, but only this one value was tested. The `mssql` extension then refuses that value because it is outside SQL Server's range, so the whole copy fails with a clear error. Sentinel dates such as `0001-01-01` are common in source systems, so a pipeline needs a rule for them.
- Unconstrained `NUMBER` columns arrive as text unless `oracle_unconstrained_number` is set before attaching.
- One-statement copy-through is slow; use two steps.

## Syntax differences from the plan

- The plan's CLOB test value exceeded Oracle's 4000-character VARCHAR2 limit; each half is now wrapped in `TO_CLOB`.
- `SET oracle_unconstrained_number` after `ATTACH` did nothing, so the second half of `read.sql` shows no type change. The setting was verified separately by applying it before the attach.
- The fallback `oracle` (cofin) extension was not needed and not tried.

## Verdict

**works with caveats**

Reads are fast, types are right, and pushdown works without an Oracle client. The caveats are the early-date shift, the attach-time number setting, and the slow one-statement path to SQL Server.
