# 01 Bulk write to SQL Server

**Question.** Can DuckDB land a few million rows in SQL Server fast enough to be the daily path?

Setup: 5,000,000-row `fact_sales` (10 columns), SQL Server 2019 in Docker on the same host, database in SIMPLE recovery, `mssql` extension v0.3.0, DuckDB v2.0.1, 16 cores. Run on 2026-12-12.

## Write speed

| Route | Seconds | Rows/sec | Notes |
|---|---|---|---|
| A. CTAS, default writers | 4.4 | 1,140,000 | Fastest. Parallel BCP sessions. |
| B. CTAS, 1 writer | 18.3 | 273,000 | `mssql_copy_parallel_writers = 1` |
| C. INSERT SELECT, existing table | 15.2 | 328,000 | |
| D. COPY (FORMAT bcp), existing table | 18.4 | 272,000 | |
| Reference: CSV export + docker cp + bcp | 28.2 | 177,000 | export 2.3 s, cp 3.0 s, bcp 22.9 s |

Every route loaded all 5,000,000 rows. CTAS with parallel writers is about 6 times faster than the `bcp` reference end to end. Loading into an existing table (routes C and D) runs at about single-writer speed, 3.5 to 4.2 times slower than CTAS and roughly level with `bcp` alone; why was not investigated. Each timing is a single run.

The design also asked for an ODBC route. It was not tested: the `nanodbc` extension is not published for DuckDB v2.0.1 and the host has no ODBC driver manager.

These timings were taken on an idle machine. A first pass taken while a large compile was running gave 9.6 s for route A and 22.1 s for the full read, so both directions are sensitive to CPU contention.

## Read speed

| Operation | Seconds | Rows/sec |
|---|---|---|
| Full read of fact_sales into DuckDB | 8.0 | 625,000 |

Filter pushdown: yes, and the aggregate too. The whole query ran in SQL Server and returned one row:

    SELECT COUNT_BIG(*) AS [count_star()], SUM([net_amount]) AS [sum(net_amount)]
    FROM [dbo].[fact_sales]
    WHERE (([date_key] BETWEEN @p0 AND @p1) AND ([store_key] = @p2))

## Fidelity

| Check | Result |
|---|---|
| Fact counts and sums match | Yes, exactly |
| Fact row-level EXCEPT, both directions | 0 and 0 |
| Unicode customer names round trip | 0 and 0 differences over 50,000 rows |
| DECIMAL(38,10), 30 significant digits and a tiny negative | Exact |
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

- Every string column becomes `nvarchar(max)`. Such columns cannot be index keys and make joins and grouping slower in SQL Server. Creating the target table with sized types first and loading with INSERT (route C) avoids that but costs the CTAS speed advantage.
- CTAS creates heaps with nullable columns. Keys and indexes have to be added afterwards.
- The extension describes itself as experimental.

## Syntax differences from the plan

None. Every statement ran as written.

## Verdict

**works with caveats**

The extension is fast enough to be the daily path in both directions and round-trips every tested type exactly. On the CTAS route the Go tool would not need its own bulk loader. The caveat is table design: the fast route (CTAS) produces heaps with `nvarchar(max)` strings, and the route that respects a pre-built table is about 4 times slower, which puts it level with `bcp` alone. So "no custom bulk loader" holds for CTAS today, and for pre-built tables only if the slow path can be sped up. That is the first thing to check before building on this.
