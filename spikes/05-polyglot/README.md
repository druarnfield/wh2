# 05 Polyglot, both directions

Setup: `polyglot` community extension v0.7.0 on DuckDB v2.0.1; dbt-core 1.12.8 with dbt-duckdb 1.11.1 and the `duckdb` Python package pinned to 2.0.1. Run on 2026-12-12.

## T-SQL in

**Question.** Can existing T-SQL dbt models run against a local DuckDB mirror?

Each query ran on DuckDB through `polyglot_query(sql, 'tsql')` and on SQL Server, and the two results were compared row by row.

| Query | Feature | Result | Notes |
|---|---|---|---|
| q01 | TOP, [brackets] | same | |
| q02 | ISNULL, IIF | translation failed | `ISNULL` becomes `COALESCE`, but `IIF` is passed through and DuckDB has no `iif`. Fixed by a one-line shim macro (below). |
| q03 | DATEFROMPARTS, EOMONTH, DATEDIFF | same | Values match. Integer columns come back BIGINT where SQL Server gives INTEGER. |
| q04 | LEN, CHARINDEX, LEFT, + concat, CONVERT | translation failed | `+` between strings is passed through; DuckDB needs `||`. Also `CONVERT(varchar(10), n)` becomes `CAST(n AS TEXT(10))`. |
| q05 | CONVERT style 23, CAST to date, DATEADD | different values | `CONVERT(varchar(10), sold_at, 23)` loses its style and length: DuckDB returns `2023-08-21 03:08:18`, SQL Server returns `2023-08-21`. This is silent. |
| q06 | CROSS APPLY | translation failed | Becomes `INNER JOIN LATERAL` without an `ON`, which DuckDB rejects. |
| q07 | STRING_AGG WITHIN GROUP | same | |
| q08 | CTE, window frame | same | |
| q09 | integer division, %, TRY_CAST | same | Integer division is handled correctly. |
| q10 | DECLARE @variable | translation failed | As documented. The error is clear. |

Five of ten match. Of the five that do not, one is a documented limit (`@variables`), three fail loudly, and one (`q05`) silently returns different values, which is the dangerous kind.

`IIF`, string `+`, `CONVERT` with a style, and `CROSS APPLY` are all everyday T-SQL, so a real project should expect to hit these gaps. Ten hand-picked queries do not give a coverage percentage.

**Shim macros close some gaps.** Defining `CREATE MACRO iif(c, a, b) AS CASE WHEN c THEN a ELSE b END` in the DuckDB database made `q02` match SQL Server. The same trick should work for other untranslated functions, but not for operators such as string `+` or for syntax such as `CROSS APPLY`.

**One hazard.** `polyglot_transpile` on `q10` returned nonsense (`sold_at >= ABS("from")`) without an error, while `polyglot_query` on the same text raised a clear "Unsupported" error. Do not trust `polyglot_transpile` output without running it. Its text can also differ from what `polyglot_query` executes: for `q09` it shows `quantity / 5`, which is not integer division in DuckDB, yet `polyglot_query` returned integer results. The T-SQL-out test below relies on `polyglot_transpile`.

Session dialect (`SET SESSION polyglot_input_dialect = 'tsql'`): plain T-SQL queries work, and `CREATE TABLE ... AS` works under it. `SELECT ... INTO dbo.t` runs, but it creates the table in the default schema (`main.t`), dropping the `dbo` qualifier.

### Through dbt-duckdb

| Approach | Result | Notes |
|---|---|---|
| dbt-duckdb installs with duckdb 2.0.1 | Yes | dbt-duckdb 1.11.1 |
| wrapped (macro around each model) | works | 2 of 2 models once the `iif` shim exists |
| session (dialect set in profile) | works | 2 of 2 models once the `iif` shim exists. Model files stay pure T-SQL. |

The dialect clash the design worried about is not real: dbt-duckdb's own DDL (`create table ... as`, schema creation, the rename-and-swap) parses under the T-SQL input dialect, and the profile's `settings` block is enough to switch it on. Both approaches produced the same output as SQL Server for the test models (658 rows, same totals).

Without the shim, both approaches failed on the second model with `Scalar Function with name iif does not exist`, which is the `q02` gap, not a dbt problem.

Only table materializations with `source()` and `ref()` were tested. Incremental models, snapshots, and T-SQL-specific dbt macros were not.

## T-SQL out

**Question.** Can a metric defined once run in SQL Server directly?

The SQL that Malloy generated for month x category was translated with `polyglot_transpile(sql, 'duckdb', 'tsql')` and run in SQL Server against the original tables.

| Stage | Result |
|---|---|
| Translate Malloy's DuckDB SQL to T-SQL | Yes. Identifiers become `[bracketed]`, `COALESCE` becomes `ISNULL`, the division gets a `NULLIF` guard. |
| SQL Server executes it unedited | No: `Incorrect syntax near ')'` |
| Manual edits needed | Two. `GROUP BY 1, 2` must name the expressions, and the outer `SELECT * FROM (...)` needs an alias. |
| Results match the DuckDB mart | Yes after the two edits: 288 rows, 0 differences with revenue rounded to 2 places and the average to 4 |

Both edits are mechanical and could be automated: the first by rewriting ordinals, the second by taking Malloy's inner query without the wrapper.

One thing to watch: in SQL Server `SUM` of an `int` column returns `int`, so `units` would overflow past about 2.1 billion where DuckDB would not.

| Path | Seconds |
|---|---|
| Pushed down: translated SQL runs in SQL Server | 3.6 |
| Round trip: read fact into DuckDB (8.0) + Malloy query (0.1) | 8.1, plus about 5 s of Malloy start-up per session |

SQL Server ran the aggregate over an unindexed heap, so 3.6 s is close to its worst case. The round trip pays the full table read every refresh unless the mirror is kept incrementally.

## Syntax differences from the plan

- The mssql extension's raw-query function is `mssql_scan('ms', sql)`, as assumed.
- `tsql_out.sh` as written fails at the SQL Server step; the two edits were applied by hand into `out/by_month_category.tsql.fixed.sql` and compared from there.
- dbt creates a `.user.yml` file in the project folder; it is git-ignored.
- An `iif` macro now exists in the `main` schema of `data/wh.duckdb`.

## Verdict

T-SQL in: **works with caveats**. The mechanism is sound and dbt runs unmodified T-SQL model files, but half of the ten test queries hit a translation gap, one of them silently.

T-SQL out: **works with caveats**. Results match after two mechanical edits that a tool could apply automatically.
