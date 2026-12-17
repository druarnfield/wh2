# Feasibility findings

Date: 2026-12-12

Environment: DuckDB v2.0.1, linux_amd64, 16 cores. SQL Server 2019 and Oracle AI Database 26ai Free in Docker on the same host. All timings are from an idle machine and a same-host network, so they are best cases.

Each spike's detail is in its own `spikes/NN-*/README.md`. Some one-off measurements were not saved to log files; the READMEs say which.

## Summary

| # | Capability | Verdict | Key number or caveat | What it means for the tool |
|---|---|---|---|---|
| 1 | Bulk write DuckDB -> SQL Server | works with caveats | 1,140,000 rows/sec by CTAS; 272,000 to 328,000 into a pre-built table; `bcp` reference 177,000 end to end | Fast enough either way, but the headline speed is CTAS only, which makes heaps with `nvarchar(max)`. Loading a properly designed table is about 4 times slower. ODBC was not tested (no extension for v2.0.1). |
| 1 | Read SQL Server -> DuckDB | works | 625,000 rows/sec; filters and aggregates pushed down | Mirroring a warehouse locally is practical. |
| 2 | Read Oracle | works with caveats | 682,000 rows/sec; filters and aggregates pushed down; no Oracle client | Oracle sources need no client install. A year-1 date shifted by two days, and unconstrained NUMBER needs a setting before attach. |
| 2 | Oracle -> SQL Server | works with caveats | 102,000 rows/sec in one statement; 345,000 in two steps | Land in DuckDB first, then write. This replaces a linked-server copy. |
| 3 | SSAS via xmla | works with caveats | NTLM login, DAX and MDX all work from Linux against a real Tabular server (tested 2026-12-17). 12,864 rows by 30 columns of MDX took 74.5 s with the upstream extension and 13.7 s with our fork (a Windows client: 11 s); the same query in DAX took about half that | SSAS can be a source with no Windows gateway. Our fork of the extension types measure columns and shortens names; attribute columns stay text. The tool must build and ship the fork itself. |
| 4 | Malloy semantic layer over the mirror | works with caveats | Matches hand-written SQL; about 5 s start-up per session | Joins and measures can be declared once. The extension is an early prototype. |
| 5 | T-SQL in (queries) | works with caveats | 5 of 10 same as SQL Server; 1 silently different | Not a drop-in. Needs shims and a tested allow-list of constructs. |
| 5 | T-SQL in (dbt-duckdb) | works with caveats | Both approaches run; unmodified T-SQL model files work with the session dialect | Local dbt dev is mechanically possible. Coverage is the limit, not dbt. |
| 5 | T-SQL out (metric pushed to SQL Server) | works with caveats | 2 mechanical edits, then results match; 3.6 s against 8.1 s for the round trip, before Malloy start-up and the write-back | A metric defined in Malloy can run inside SQL Server with no data movement, if the tool post-processes the SQL. |

Nothing tested came back as "doesn't work". The SSAS row was added on 2026-12-17 after a test at work; everything else is from 2026-12-12.

## Version constraints

- `mssql` v0.3.0, `oracle_scanner` 0.9.0, `malloy` (build 01c8a26684), and `polyglot` v0.7.0 all install from the community repository into DuckDB v2.0.1 and load together in one process. Malloy and polyglot were confirmed working in the same session. The concern that they needed different DuckDB versions did not materialise.
- `xmla` is not published for v2.0.1, v2.0.0, or v1.5.6. It builds from source against the v2.0.1 tag in about 15 minutes and loads only with unsigned extensions allowed.
- These extensions load only into the exact DuckDB version they were built for (documented for polyglot and malloy, observed for xmla, assumed for the rest). A Go binary that embeds DuckDB is therefore pinned to whatever version all five support, and upgrading DuckDB means waiting for all of them.
- Three of the five (`mssql`, `malloy`, `xmla`) describe themselves as experimental or early.

## What the tool can be

**Linked-server replacement.** This is the strongest result. DuckDB reads Oracle and SQL Server at 600,000 to 700,000 rows per second with filters pushed down, and writes to SQL Server at over a million rows per second when it creates the table itself, with every tested type surviving the round trip. Writing into a pre-built table, which is what a tool that manages target DDL would do, measured about 300,000 rows per second: still faster than the `bcp` reference end to end, but not the headline figure. Whether the Go tool can do without its own bulk loader depends on closing that gap (first open question below). It also needs to handle out-of-range dates and stage through DuckDB instead of streaming source-to-target. Excel ingestion was out of scope and is still untested. SSAS works as a source; with our fork of the extension measures arrive typed and attribute columns as text (spike 3).

**Semantic layer.** The round trip works: mirror the star schema out, define joins and measures once in Malloy, compute any grain, write marts back. Results match hand-written SQL to the row. The more interesting result is that the round trip may be avoidable: Malloy's generated SQL translates to T-SQL and runs in SQL Server with the same answer, after two edits a tool can make automatically. That would make the tool a metric compiler for SQL Server, with DuckDB needed only to do the compiling. This was shown for one metric with two joins; distinct counts, more complex measures, and Malloy's nested queries were not tried in T-SQL.

**Local dbt dev.** The mechanism works better than expected: dbt-duckdb runs unmodified T-SQL model files when the connection's input dialect is set to T-SQL. The limit is translation coverage. Half of a small set of ordinary T-SQL constructs failed or differed, including `IIF`, string concatenation with `+`, `CONVERT` with a style, and `CROSS APPLY`. One of those differed silently. Shim macros fix function gaps but not operators or syntax. For a real project this means a per-model compatibility check, not a switch you turn on.

## Open questions

- **SSAS (spike 3).** The slow MDX result was the extension, not the server, and is fixed in our fork. Still to do: Kerberos, a Multidimensional database, `ATTACH`, a larger result, and a check of the numbers against a Windows client. Details in `spikes/03-ssas-xmla/HANDOVER.md`.
- **Why loading an existing SQL Server table is slow.** Routes C and D ran at single-writer speed. Check whether `mssql_copy_tablock` or the parallel-writer setting applies to INSERT and COPY, since that decides whether sized, indexed target tables can be loaded fast.
- **Why one-statement Oracle -> SQL Server is slow.** Same likely cause; confirm.
- **T-SQL in on a real model.** Run polyglot over a sample of the actual dbt project's compiled SQL to measure real coverage. Ten hand-picked queries are not a coverage number.
- **T-SQL out on harder metrics.** Distinct counts, ratios across joins, and filtered measures.
- **Network realism.** Everything ran on one host. Repeat the read and write timings against a remote SQL Server.
- **Excel ingestion and the embedded UI** were out of scope and are untested.

## Recommended next step

Build the linked-server replacement first: a Go binary embedding DuckDB v2.0.1 that copies a table from Oracle or SQL Server to SQL Server, staging through DuckDB, with target DDL generated from a small pipeline file. It rests on the two strongest results, it replaces the thing that hurts most day to day, and it forces the decisions every later feature needs (how extensions are pinned and shipped, how connections and secrets are configured). In parallel, test polyglot against real model SQL, since that result decides how much of the dbt work is worth building. The SSAS test has now been run and passed with caveats.
