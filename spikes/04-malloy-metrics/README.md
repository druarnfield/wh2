# 04 Malloy over the mirror

**Question.** Can a Malloy model declare the star schema's joins and measures once, then produce results at different grains without repeating the joins?

Setup: `malloy` community extension (build `01c8a26684`, Malloy compiler 0.0.439) on DuckDB v2.0.1, over the 5,000,000-row star schema mirrored from SQL Server. Run on 2026-12-12.

## Results

| Check | Result |
|---|---|
| Extension loads into DuckDB v2.0.1 | Yes. The v2.0.0 fallback in the plan was not needed. |
| Loads in the same session as polyglot | Yes |
| Model with 4 joins and 5 measures installs | Yes, with `malloy install`; it is stored in the database and survives new sessions |
| Month x category matches hand-written SQL | Yes, 288 rows, 0 differences |
| Region x segment (with distinct count) matches hand-written SQL | Yes, 20 rows, 0 differences |
| Ad hoc grain with no declared view works | Yes (year x region) |
| Generated SQL can be extracted and run on its own | Yes, with `malloy sql <statement>` |
| Mart written back to SQL Server | Yes, 288 rows, revenue total matches (`write_mart.sql`) |

## Speed (5,000,000-row fact, idle machine)

| Query | Malloy seconds | Hand-written seconds |
|---|---|---|
| Month x category, first Malloy statement in a session | 5.3 to 5.6 | 0.05 |
| Month x category, later in the same session | 0.10 | 0.05 |
| Region x segment | 0.29 to 0.56 | 0.13 |

The first Malloy statement in each session pays about 5 seconds to start the embedded compiler. After that the overhead per query is well under a second, and the generated SQL run on its own took 0.09 s against 0.05 s for the hand-written version.

## Observations

- **Size.** The model is 39 lines and covers every grain. The two hand-written answer-key queries are 16 lines for just those two grains, each restating its joins.
- **Join pruning.** The generated SQL joins only the dimensions a query uses. Month x category joins `dim_date` and `dim_product` and leaves out the other two.
- **Readable output.** The generated SQL is plain and short: aliased joins, `COALESCE(SUM(...), 0)`, `GROUP BY 1,2`. Someone debugging a number can read it.
- **Joins are LEFT JOINs.** `join_one` compiles to `LEFT JOIN`, where the hand-written version used inner joins. Results match here because every fact key has a dimension row. With orphan keys, Malloy would keep those rows under a NULL group.
- **Reserved words.** A column named `year` must be written `` dates.`year` `` in Malloy. The error message says so plainly.
- **Error messages.** A misspelled field gives `Malloy: 'categry' is not defined (line 1, column 27)`.
- **Output types.** Sums of DECIMAL come back as `DECIMAL(38,4)` and sums of INTEGER as `HUGEINT`; SQL Server receives these as `decimal(38,4)` and `decimal(38,0)`, and strings as `nvarchar(max)`.
- **Maturity.** The extension reports a commit hash, not a version, and its README calls it an early prototype.

## Syntax differences from the plan

- The ad hoc query needed backticks around `year`.
- `malloy sql` output is already clean SQL; no trimming was needed.

## Verdict

**works with caveats**

The semantic-layer idea holds: joins and measures are declared once, any grain is one line, and results match hand-written SQL (compared with revenue rounded to 2 places and the average to 4). The caveats are the 5-second compiler start per session, LEFT JOIN semantics, and that the extension is an early prototype.
