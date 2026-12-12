# 00 Setup

DuckDB v2.0.1 CLI in `bin/`, synthetic star schema in `data/wh.duckdb` (schema `star`), and an empty `wh_spike` database in SQL Server.

Regenerate the data with:

    source spikes/env.sh && ddb "$WH_DB" -f spikes/00-setup/generate_star.sql

## Extension install results (DuckDB v2.0.1, linux_amd64, 2026-12-12)

| Extension | Version or error |
|---|---|
| mssql | v0.3.0 |
| oracle_scanner | 0.9.0 |
| malloy | 01c8a26684 (a commit hash; no release version) |
| polyglot | v0.7.0 |
| xmla | Not published: HTTP 404 for v2.0.1, v2.0.0 and v1.5.6. Built from source instead, see `spikes/03-ssas-xmla/build/`. |

All four published extensions load into the same v2.0.1 binary.
