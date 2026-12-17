# 03 SSAS via xmla

**Question.** Can DuckDB on Linux query SSAS over XMLA?

**Status: works with caveats.** Run against a real SSAS server on 2026-12-17, from the `container/` image. Names of the server, database, cubes, columns and measures are left out of this file on purpose.

For the current state, including the fork of the extension and everything done after the first test, read `HANDOVER.md`.

Ways to run it:

- `container/`: a Docker image with DuckDB, the extension, and the NTLM libraries, plus a command that runs your own MDX or DAX files.
- `report/`: the same image with a `report` command added, which writes a summary holding no data values. The results below come from it.
- `RUNBOOK.md`: the same test by hand, for a machine without Docker.

## Results against a real server (2026-12-17)

Server: a named SSAS instance on a non-default port. The test database is Tabular at compatibility level 1500 (`DBSCHEMA_CATALOGS` reports `TYPE` 3), which means SQL Server 2019 or later. The exact server version was not captured; see "Still open".

| Check | Result |
|---|---|
| TCP port reachable from Linux | Yes, once the instance's own port was used |
| NTLM login from the Linux container | Yes |
| `DBSCHEMA_CATALOGS`, `MDSCHEMA_CUBES`, `MDSCHEMA_MEASURES` | All return rows: 2 databases visible, 20 cubes and 866 measures in the test database |
| DAX query (`EVALUATE` of a small dimension table) | Ran: 12 rows, 3 columns, 0.2 s |
| MDX query (12 attribute columns, 18 measures) | Ran: 12,864 rows, 30 columns, 74.5 s |
| Save to CSV and Parquet | Yes |
| Cast the text columns to real types in DuckDB | Yes, see below |

Timings include connecting and logging in. Each is a single run.

### What comes back

- **Every column is `VARCHAR`**, in both DAX and MDX results: 33 of 33 columns.
- **Measures arrive partly in E notation.** All 18 measure columns in the MDX result had some values written like `1.2345E3`, between 20% and 75% of the non-null values depending on the column. The rest were plain decimals or integers.
- **All of it casts cleanly.** Every non-null value in all 18 measure columns cast to `DOUBLE` with `TRY_CAST`, E notation included. Two attribute columns were all integers and cast to `BIGINT`. Applying the casts kept all 12,864 rows.
- **Four code columns are digits with leading zeros.** They cast to integers but must stay text, or the zeros are lost. A typing rule cannot be "cast whatever casts".
- **MDX column names are unique names**, such as `[Dim].[Attr].[Attr].[MEMBER_CAPTION]` and `[Measures].[Name]`. Taking the part before `[MEMBER_CAPTION]`, or the last part for measures, gave 30 distinct short names with no clashes.
- **DAX column names are `Table[Column]`.** Taking the column part gave distinct names.
- **Empty cells are NULL**, not empty text: no empty strings in any column.

### What it took beyond the image

- **Named instance.** The extension has no instance lookup, so `SSAS_HOST` is the bare hostname and `SSAS_PORT` is the instance's own port, not 2383. The port was read from a Windows PC with a client already connected, by listing that client's open TCP connections (`Get-NetTCPConnection` in PowerShell). If the instance uses a dynamic port it can change when the service restarts.
- **Output folder.** The container runs as uid 1000 and could not write to the mounted `out` folder. Adding `--user "$(id -u):$(id -g)"` to `docker run` fixed it.

### Caveats

- **The MDX query was slow**: about 170 rows per second. It is not known whether the time went on the server computing 18 measures or on the extension receiving the result. The same query has not been timed in SSMS.
- Types and names have to be fixed after the query. The `report` command generates the `SELECT` that does it, but its type choice is drawn from the rows returned and can be wrong for other data.
- No filter pushdown: the MDX or DAX has to do the filtering.
- The extension is unsigned, version 0.0.1, and has to be built and shipped by us.

### Still open

- Exact server version. The first `report` run asked `DISCOVER_PROPERTIES` for a column that does not exist; that is fixed, but not re-run.
- Whether the numbers match the same queries run in SSMS.
- How a larger result behaves. The 74.5 s was traced to the extension, not the server: a Windows MDX client ran the same query in 11 s, and the `:patched` image (see `patched/`) ran it in 13.7 s.
- Kerberos, and `ATTACH ... (TYPE xmla)`.
- A Multidimensional database. Only a Tabular one was tested, with both DAX and MDX.

## What was done on the dev machine (2026-12-12)

- The `xmla` extension is not published in the community repository for DuckDB v2.0.1, v2.0.0, or v1.5.6 (HTTP 404).
- It was built from source (commit `c6112da`) against the DuckDB v2.0.1 tag with `build/build.sh`, in a container, in about 15 minutes on 16 cores.
- The result, `bin/xmla.duckdb_extension` (SHA256 `227c9c6f2bc23b347f89219387958b6dbd8d1378fe876d0f9b566e264c597946`), loads into the official v2.0.1 CLI when started with `-unsigned`, and reports version 0.0.1.
- `xmla_discover`, `xmla_execute`, and `CREATE SECRET (TYPE xmla ...)` are present.
- A discovery call with NTLM fails locally with `xmla: no usable credential for the requested mechanism`, which is expected: the NTLM plugin (`gss-ntlmssp`) is not installed on this machine.

The source's DuckDB submodule pins a commit that is not the v2.0.1 release, so the build script checks out the release tag first. Without that the extension would not load into the released binary.

## Verdict

**works with caveats**

DuckDB on Linux can log in to SSAS with NTLM and run both DAX and MDX, with no Windows machine or gateway in between. The result needs typing and renaming, which the fork of the extension now does as options (measures come back as `DOUBLE` with short names; attribute columns stay text because the server declares them as strings). Speed on the wide MDX result is within about 25% of a Windows client once the fork's fix is in.
