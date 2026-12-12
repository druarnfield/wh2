# 01 Bulk write to SQL Server

**Question.** Can DuckDB land a few million rows in SQL Server fast enough to be the daily path?

Setup: 5,000,000-row `fact_sales` (10 columns), SQL Server 2019 in Docker on the same host, database in SIMPLE recovery, `mssql` extension v0.3.0, DuckDB v2.0.1, 16 cores. Run on 2026-12-12.

## Write speed

| Route | Seconds | Rows/sec | Notes |
|---|---|---|---|
| A. CTAS, default writers | 9.6 | 519,000 | Fastest. Parallel BCP sessions. |
| B. CTAS, 1 writer | 26.6 | 188,000 | `mssql_copy_parallel_writers = 1` |
| C. INSERT SELECT, existing table | 18.1 | 277,000 | |
| D. COPY (FORMAT bcp), existing table | 24.1 | 207,000 | Slower than CTAS; not investigated. |
| Reference: CSV export + docker cp + bcp | 29.3 | 171,000 | export 2.6 s, cp 3.4 s, bcp 23.2 s |

Every route loaded all 5,000,000 rows. The best extension route is about 3 times faster than the `bcp` reference end to end, and the single-writer route roughly matches `bcp` alone.

## Read speed

| Operation | Seconds | Rows/sec |
|---|---|---|
| Full read of fact_sales into DuckDB | 22.1 | 226,000 |

Filter pushdown: yes, and the aggregate too. The whole query ran in SQL Server and returned one row:

    SELECT COUNT_BIG(*) AS [count_star()], SUM([net_amount]) AS [sum(net_amount)]
    FROM [dbo].[fact_sales]
    WHERE (([date_key] BETWEEN @p0 AND @p1) AND ([store_key] = @p2))

Reading is the slow direction: about 2.3 times slower than the best write.

## Fidelity

| Check | Result |
|---|---|
| Fact counts and sums match | Yes, exactly |
| Fact row-level EXCEPT, both directions | 0 and 0 |
| Unicode customer names round trip | 0 and 0 differences over 50,000 rows |
| DECIMAL(38,10) extremes | Exact |
| DATE 0001-01-01 and 9999-12-31 | Exact |
| TIMESTAMP microseconds | Exact (`datetime2(6)`) |
| Empty string stays distinct from NULL | Yes |
| BOOLEAN | Exact (`bit`) |
| Emoji and CJK text | Exact |

DuckDB types after the round trip are identical to the originals.

Column types created in SQL Server by CTAS:

| DuckDB | SQL Server |
|---|---|
| INTEGER / BIGINT | int / bigint |
| DECIMAL(p,s) | decimal(p,s), same precision and scale |
| DATE | date |
| TIMESTAMP | datetime2(6) |
| BOOLEAN | bit |
| VARCHAR | **nvarchar(max)** |

All columns are created nullable, and tables are heaps with no keys or indexes.

## Caveats

- Every string column becomes `nvarchar(max)`. Such columns cannot be index keys and make joins and grouping slower in SQL Server. A real pipeline should create the target table with sized types first and load with INSERT (route C), or the tool should generate that DDL.
- CTAS creates heaps with nullable columns. Keys and indexes have to be added afterwards.
- The extension describes itself as experimental.

## Syntax differences from the plan

None. Every statement ran as written.

## Verdict

**works with caveats**

The extension is fast enough to be the daily path in both directions and round-trips every tested type exactly. The Go tool does not need its own bulk loader. The caveat is table design: CTAS output is not warehouse-quality, so the tool should own target DDL.
