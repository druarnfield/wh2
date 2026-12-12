# 03 SSAS via xmla

**Question.** Can DuckDB on Linux query SSAS over XMLA?

**Status: pending.** No SSAS server is reachable from the dev machine. Two ways to run the test at work:

- `container/`: a Docker image with DuckDB, the extension, and the NTLM libraries, plus a command that runs your own MDX or DAX files. This is the intended route.
- `RUNBOOK.md`: the same test by hand, for a machine without Docker.

## What was done here (2026-12-12)

- The `xmla` extension is not published in the community repository for DuckDB v2.0.1, v2.0.0, or v1.5.6 (HTTP 404).
- It was built from source (commit `c6112da`) against the DuckDB v2.0.1 tag with `build/build.sh`, in a container, in about 15 minutes on 16 cores.
- The result, `bin/xmla.duckdb_extension` (SHA256 `227c9c6f2bc23b347f89219387958b6dbd8d1378fe876d0f9b566e264c597946`), loads into the official v2.0.1 CLI when started with `-unsigned`, and reports version 0.0.1.
- `xmla_discover`, `xmla_execute`, and `CREATE SECRET (TYPE xmla ...)` are present.
- A discovery call with NTLM fails locally with `xmla: no usable credential for the requested mechanism`, which is expected: the NTLM plugin (`gss-ntlmssp`) is not installed on this machine.

The source's DuckDB submodule pins a commit that is not the v2.0.1 release, so the build script checks out the release tag first. Without that the extension would not load into the released binary.

## Verdict

**pending** until the runbook is run.
