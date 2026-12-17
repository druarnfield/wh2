# SSAS from Linux: handover

Written 2026-12-17. Covers everything done on spike 03 since the first test against a real server: what works, what was changed, where the code is, how to use it, and what is still open.

Names of the server, database, cubes, columns and measures are left out of both repositories on purpose. Tests and docs use made-up names. Keep it that way.

## Where things stand

DuckDB on Linux can log in to a named SSAS Tabular instance with NTLM and run DAX and MDX, with no Windows machine in between. With our fork of the `xmla` extension, the test MDX query runs within about 25% of a Windows client, measures come back as numbers, and column names are short.

| Measurement (one MDX query, 12,864 rows by 30 columns) | Result |
|---|---|
| Upstream extension | 74.5 s and 100.7 s on two runs |
| Our fork | 13.7 s |
| Windows MDX client | 11 s |
| Same query rewritten in DAX, our fork | about half the MDX time, same row count |

All figures are single runs on one server and one database (Tabular, compatibility level 1500).

## The two repositories

| Repository | Branch | What is there |
|---|---|---|
| `druarnfield/wh2` | `claude/vibrant-tesla-2it43d` | The container images, their workflows, and the write-ups. Not merged; no pull request opened. |
| `druarnfield/xmla-extension` | `claude/chunked-execute` | Our fork of `hugr-lab/xmla-extention` (note the upstream spelling). Twelve commits on top of upstream `c6112da`; the first four are listed below, the next five add chunked queries. `main` is untouched upstream. Nothing has been offered upstream. |

Fork commits, oldest first. Each is also the tip of its own branch, stacked in this order:

| Commit | Branch | Change |
|---|---|---|
| `3157422` | `claude/linear-receive-parse` | The speed fix. |
| `2d06379` | `claude/limits-and-shape` | Response size option, longer timeout, shape capture. |
| `bdee5c9` | `claude/types-and-names` | Column types and order from the response; `types` and `names` options. |
| `347f118` | `claude/types-and-names` | Types and short names become the default. |

## The images

All are `ghcr.io/druarnfield/wh2-ssas-test`, built by GitHub Actions in `wh2` when the matching folder changes.

| Tag | Folder | Contents |
|---|---|---|
| `latest`, `duckdb-2.0.1` | `container/` | DuckDB 2.0.1, the upstream extension, NTLM libraries, the `ssas-test` command. Slow to build (about 15 minutes). |
| `report` | `report/` | The above plus a `report` command. Builds in under a minute. |
| `patched` | `patched/` | The `report` image with the extension replaced by our fork. **This is the one to use.** |

Do not edit `container/` without meaning to: any change there starts the slow build and overwrites `latest`.

## Using it

Connection settings go in an env file (`container/ssas.env.example` lists them). For a named instance, `SSAS_HOST` is the bare hostname and `SSAS_PORT` is the instance's own port, not 2383. The port was found on a Windows PC that already had a client connected, with `Get-NetTCPConnection` in PowerShell.

```bash
docker pull ghcr.io/druarnfield/wh2-ssas-test:patched
```

```bash
docker run --rm --env-file ssas.env -it ghcr.io/druarnfield/wh2-ssas-test:patched check
```

Run every `.mdx` and `.dax` file in `queries/` and save each result under `out/`. `--user` is needed so the container can write to `out/`:

```bash
docker run --rm --env-file ssas.env -it --user "$(id -u):$(id -g)" \
  -v "$PWD/queries:/queries:ro" -v "$PWD/out:/out" \
  ghcr.io/druarnfield/wh2-ssas-test:patched run /queries
```

Other commands: `discover <ROWSET>`, `report /queries` (writes `out/report.md`, which holds names but no data values), `sql "<statements>"`, `shell`, `info`.

Inside `sql` or `shell` the functions are:

```sql
FROM xmla_execute('secret=ssas', '<DAX or MDX>', catalog := '<database>');
FROM xmla_discover('secret=ssas', 'DBSCHEMA_CATALOGS');
```

Options added by the fork:

| Option | Where | Default | Meaning |
|---|---|---|---|
| `types := 'server'` or `'text'` | function argument | `'server'` | Use the types the server reports, or return everything as `VARCHAR`. |
| `names := 'short'` or `'full'` | function argument | `'short'` | Shorten column names, or keep the server's. |
| `max_response_mb=N` | connection string | 1024 | Largest single response accepted. Was fixed at 64. |
| `timeout=N` | connection string | 600 | Seconds to wait for the server. Was 30. Connecting is still capped at 30. |

Connection-string options go beside the secret name: `'secret=ssas max_response_mb=4096'`.

## What was changed in the extension, and why

### 1. Speed

The upstream extension did two things whose cost grew with the square of the response size, both on the path `xmla_execute` and `xmla_discover` use:

- After every network read it decoded the whole message again from the start (`MessageStream::ReceiveMessage`, `src/xmla/transport.cpp`).
- It handed the whole document to a parser that removes the consumed part from the front of its buffer before every row (`ParseRowset`, `src/xmla/rowset.cpp`).

The fix reads one record at a time and feeds the parser in 64 KiB slices. On the dev machine with made-up input: receiving 40 MB went from 45 s to 0.05 s, and parsing 106 MB from 30 s to 0.26 s. On the real server: 100.7 s to 13.7 s. `patched/README.md` has the full tables.

### 2. Limits

A response over 64 MiB was refused, and a query the server took more than 30 seconds to answer timed out. Both are now options with larger defaults (table above).

### 3. Types, order and names

A response starts with a schema block that lists every column in order. It gives a type for each column except MDX measures, whose values each carry their own type marker. The extension now reads both.

- **Order.** Columns follow the server's order, and a column with no values still appears. Before, columns came out in the order a value was first seen.
- **Types.** Declared type if there is one, otherwise the type the column's values carry. Nothing is guessed from the values. Conversion is DuckDB's own cast, so E notation is handled. A value that does not convert is an error naming the column.
- **Names.** `[Dim].[Hierarchy].[Level].[MEMBER_CAPTION]` becomes `Level`; `[Measures].[Name]` becomes `Name`; `Table[Column]` becomes `Column`. Collisions are prefixed (`Dim_Level`), then numbered.

**Attribute columns stay text in an MDX result**, because the server declares them as strings. That keeps leading zeros on code columns, and it means an attribute that is really a number or date needs a cast in SQL.

Full reference: `website/docs/reference/functions.md` and `options.md` in the fork.

### A diagnostic that was added

Set `XMLA_DEBUG_SHAPE=/out/shape.xml` on the container and the extension appends what each response looks like: the schema block and the first row's tags, with values removed. It holds column and measure names. This is how the type design was settled.

## What was checked, and how

| Check | Result |
|---|---|
| Fork's unit tests (protocol code, no DuckDB or server needed) | 152 pass: upstream's 140 plus 12 added |
| `check`, `discover`, `run`, `report` on `:patched` against the real server | All ran |
| Typed result against raw result, same MDX query | Same row count; same sum in every numeric column |
| Types and names on the 30-column MDX result | 12 text attribute columns, 18 `DOUBLE` measures, no name collisions |
| DAX rewrite of the MDX query | Same row count once the filter matched |

Not checked:

- The typed or raw numbers against a Windows client's output for the same query.
- DAX values against MDX values (row counts only).
- The SQL tests added to the fork (`test/sql/xmla_surface.test`); they need a full extension build to run.
- `max_response_mb` and `timeout` in use. They compile and are documented; no query has needed them yet.

## Things learned along the way

- **MDX ranges.** A member range `a:b` includes whatever the model sorts between the two ends. The test query's range of two values picked up a third, which accounted for a third of the rows. Worth checking whether that was intended in the original query.
- **MDX to DAX.** `SUMMARIZECOLUMNS` with the same group-by columns, one `FILTER(ALL(column), ...)` per restriction, and the measures as name/expression pairs gave the same rows. It drops rows where every measure is blank, which matches `NON EMPTY` on rows. Filter values must match the column's type: DAX refuses to compare a number with text.
- **DAX is faster here.** On a Tabular model the server translates MDX before running it.
- **Client tools on Windows.** The Analysis Services option in newer SSMS needs the Business Intelligence workload, which needs an admin install. A standalone MDX client connected with Windows authentication was used for the timing comparison.

## Still open

- **The interface for a wrapping tool is in `TOOL-INTERFACE.md`.** Streaming and the run log have been run against the server (24 periods, peak memory 688 MiB against 850 MiB before). Skip-on-error works there too. Cancel-by-id is refused by the server for an ordinary account, so closing the connection is the only stop; that file lists what has and has not been run.
- **Errors inside a response were being read as empty results.** Fixed in the fork (tenth commit). Any earlier "zero rows" result from the upstream extension or an older image could have been a hidden server error.
- **Chunked queries work against the server** for MDX with the `{{chunk}}` placeholder (explicit values and discovered values between bounds) and for DAX with the automatic wrapper. The MDX automatic wrapper fails on a large cross join. `timeout_after`, splitting a chunk stopped at that limit, and `chunk_parallel` (three workers) all worked against the server. Unchecked: that a stopped query really ends on the server, and a dropped connection. Details in `patched/README.md`. See "Chunked queries" in `patched/README.md`. The five checks to run are in `docs/plans/2026-12-17-ssas-chunked-queries-plan.md`, Task 6.
- **Memory.** `xmla_execute` holds the whole response several times over while it is unsealed and parsed. Fine at 100 MB; unknown at several GB.
- **A larger result.** Only one size has been timed.
- **Kerberos**, **a Multidimensional database**, and **`ATTACH ... (TYPE xmla)`** are untested. Tables reached through `ATTACH` are still all text.
- **One login per call.** Each `xmla_execute` or `xmla_discover` opens a new connection and logs in again.
- **No compression.** The extension asks for plain XML only.
- **The query runs when it is planned, not when it is executed**, so `EXPLAIN` or `DESCRIBE` of a query runs it against the server.
- **`ssas-test` cannot pass connection-string options**; use `sql` or `shell`.
- **Upstream.** The speed fix is a plain bug fix and could be offered to the extension's authors. Not done.
- **Exact server version** was never captured. The `report` command's lookup was fixed after the first run; check the "Server" section of the latest `out/report.md`.
- **An idea, not started:** a function that builds the `SUMMARIZECOLUMNS` query from lists of columns, measures and filters, so DAX need not be written by hand.

## Changing the extension

Protocol code (`src/xmla/`) can be tested without DuckDB in under a minute, from the fork's root:

```bash
g++ -O2 -std=c++17 -w -Isrc/include -Itest/cpp test/cpp/*.cpp $(ls src/xmla/*.cpp | grep -v gss_context) -o /tmp/xmla_test && /tmp/xmla_test
```

To publish a new `:patched` image: push the fork commit, set `XMLA_REF` in `patched/Dockerfile` to its full id, and push `wh2`. The build takes about two minutes while GitHub's cache of the DuckDB core is warm (unused for about a week and it is dropped; the next build is then about 15 minutes).

The DuckDB-facing code (`src/xmla_functions.cpp`, `src/xmla_connection.cpp`) can only be compile-checked without a full build, and only run against a real server.

## If this goes ahead

Point `container/Dockerfile` at the fork so there is one image, and delete `patched/`. The Go tool would need to build and ship the fork's extension itself: it is unsigned and loads only into the exact DuckDB version it was built for.

## Files

| Path | What |
|---|---|
| `README.md` | The spike's results. |
| `patched/README.md` | The fork's changes and measurements in more detail. |
| `report/README.md` | The `report` command. |
| `container/README.md` | The base image and its commands. |
| `RUNBOOK.md` | The same test by hand, without Docker. |
| `../../docs/plans/2026-12-12-feasibility-findings.md` | Where this spike sits among the others. |
