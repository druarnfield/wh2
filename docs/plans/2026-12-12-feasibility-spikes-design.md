# Feasibility spikes: design

Date: 2026-12-12

## Background

The project is an opinionated data engineering tool written in Go that embeds DuckDB 2.x. The first idea was a broad multitool. Discussion narrowed it to two jobs, with everything else as convenience on top.

**The setting.** SQL Server is the analytics warehouse. It is fed by Excel files, Oracle, and SSAS, with linked servers as the integration glue. dbt builds a star schema in SQL Server using T-SQL.

**The two jobs.**

1. **Replace linked servers.** Read from Oracle, SSAS, and Excel, and write to SQL Server. DuckDB is a transient engine here and holds nothing.
2. **Provide a semantic layer.** Declare the star schema's joins and measures once, compute metrics from that definition, and land the results in SQL Server marts.

**Three layers of pain this addresses.**

- Getting data in: linked servers are unreliable and unpleasant.
- Conforming: each metric draws on several sources, so models become stacks of unions and the metric definition is lost in the plumbing.
- Defining metrics: plain SQL over a star schema repeats the same joins in every metric.

## Decisions made

- **SQL Server stays the home for ad hoc analysis.** Reporting tools (Qlik Sense, SSRS, Power BI, Excel, Python) keep reading SQL Server. Pushing metric results into SQL Server marts works with all of them without new connectors.
- **Round-trip data flow.** dbt keeps building the star schema in SQL Server. The tool mirrors facts and dimensions out to DuckDB/DuckLake, computes metrics, and pushes marts back. The existing dbt project does not move to DuckDB SQL.
- **Feasibility first.** No Go is written until the spikes show which capabilities are achievable.
- **SQL-only spikes.** Each unknown gets a short script run in the DuckDB CLI, ordered so the most load-bearing unknowns go first.

## Deferred

Not part of this phase: Go code, the embedded UI, pipeline config in YAML or TOML, secrets management, the Power Query endpoint, Excel ingestion via excelize, and Quack/DuckLake setup tooling. A directly queryable endpoint for BI tools remains a possible later addition.

## Environment

- **DuckDB.** The installed CLI is v1.1.3 (snap). The spikes use a v2.0.1 binary downloaded into `bin/`, which is git-ignored. The version is pinned because the polyglot extension loads only into the exact DuckDB version it was built for, currently v2.0.1.
- **SQL Server 2019.** Docker container `mssql` on `127.0.0.1:1433`. The password is `MSSQL_SA_PASSWORD` in `~/mssql/.env`.
- **Oracle Free.** Docker container `oracle` on `127.0.0.1:1521`. The password is `ORACLE_PWD` in `~/oracle/.env`.
- **SSAS.** Not available on this machine and cannot be: SSAS runs only on Windows. Spike 3 runs on a Linux machine at work.
- **Credentials.** Scripts source the two `.env` files above. No credentials are stored in the repo.
- **Test data.** A synthetic star schema generated in DuckDB: one fact table of a few million rows and three or four dimensions. It is loaded into SQL Server in spike 1 and reused in spikes 4 and 5.

## Layout

```
bin/                      DuckDB v2.0.1 binary (git-ignored)
spikes/
  00-setup/
  01-mssql-bulk-write/
  02-oracle-read/
  03-ssas-xmla/           runbook only
  04-malloy-metrics/
  05-polyglot/
docs/plans/               this design, the plan, and the findings summary
```

Each spike folder holds its scripts and a `README.md` recording what was tried, what happened, and a verdict: **works**, **works with caveats**, or **doesn't work**.

## The spikes

Where several extensions could do a job, the first step of the spike is to check which are published for DuckDB v2.0.1 on Linux. None has been confirmed yet.

### 0. Setup

Download DuckDB v2.0.1. Confirm it reaches both containers. Generate the synthetic star schema.

### 1. Bulk write to SQL Server

**Question.** Can DuckDB land a few million rows in SQL Server fast enough to be the daily path?

- Try each available route: a native SQL Server extension, ODBC, and export to file followed by `bcp` inside the container.
- Record rows per second for each route.
- Check type fidelity for dates, decimals, and Unicode strings.
- Time the reverse direction, reading the fact table back into DuckDB, because the mirror step depends on it.

`bcp` is the reference. If every DuckDB route is far slower, the Go tool needs its own bulk loader.

### 2. Read Oracle

**Question.** Can DuckDB read Oracle tables with correct types, and does it push filters down?

- Test tables with `NUMBER`, `DATE`, and `CLOB` columns.
- Copy a table straight through to SQL Server. This is the linked-server replacement case.

### 3. SSAS via xmla (runbook)

**Question.** Can DuckDB on Linux query SSAS over XMLA using [hugr-lab/xmla-extention](https://github.com/hugr-lab/xmla-extention)?

The deliverable is a standalone runbook for the work machine. It assumes nothing from this repo beyond a DuckDB binary. It contains:

- Install steps for DuckDB and the extension.
- A connection test.
- One DAX query and one MDX query to run.
- A short form for recording what happened.

### 4. Malloy over the mirror

**Question.** Can a Malloy model declare the star schema's joins and a handful of measures once, then produce results at two different grains without repeating the joins?

- Use [malloy-duckdb](https://github.com/lloydtabb/malloy-duckdb) or the closest working equivalent.
- Write one result back to SQL Server as a mart.

### 5. Polyglot, both directions

Uses the [polyglot](https://duckdb.org/community_extensions/extensions/polyglot) community extension.

**T-SQL in.** Can existing T-SQL dbt models run against a local DuckDB mirror?

- Run a few representative T-SQL model bodies with `polyglot_input_dialect = 'tsql'`.
- Run them through dbt-duckdb. dbt-duckdb wraps each model in DuckDB-syntax DDL, so the model body and wrapper may be in different dialects within one statement. Find out whether that clash is real.
- Known limits to watch: T-SQL `@variables` are unsupported, DuckDB-only syntax is invalid while a foreign dialect is selected, and the parsers are lenient in places.

**T-SQL out.** Can a metric defined once run in SQL Server directly?

- Take the SQL that Malloy generated in spike 4, transpile it to T-SQL with `polyglot_transpile`, and run it in SQL Server.
- Compare the results with spike 4's.
- T-SQL as an output dialect is accepted by the function signature but not demonstrated in the extension's docs. If it works, the round trip disappears for metrics.

## Final deliverable

A findings summary in `docs/plans/` that lists each capability as works, works with caveats, or doesn't work, and states what that means for the tool's scope.
