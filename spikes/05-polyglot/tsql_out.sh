#!/usr/bin/env bash
# DuckDB SQL (from Malloy) -> T-SQL -> run in SQL Server -> compare with the DuckDB mart.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../env.sh"
HERE="$REPO_ROOT/spikes/05-polyglot"
SRC="$REPO_ROOT/spikes/04-malloy-metrics/out/by_month_category.duckdb.sql"
OUT="$HERE/out/by_month_category.tsql.sql"
mkdir -p "$HERE/out"

echo "== translate DuckDB SQL to T-SQL"
ddb -cmd "LOAD polyglot;" -noheader -list \
  -c "SELECT polyglot_transpile(content, 'duckdb', 'tsql') FROM read_text('$SRC');" > "$OUT"

echo "== point table names at SQL Server"
sed -i -E 's/\bmirror\./dbo./g; s/"mirror"\./dbo./g' "$OUT"
cat "$OUT"

echo "== run in SQL Server and compare with the DuckDB mart"
tsql="$(cat "$OUT")"
ddb_ms "$WH_DB" -c "
  CREATE OR REPLACE TEMP TABLE from_mssql AS SELECT * FROM mssql_scan('ms', \$tsql\$${tsql}\$tsql\$);
  DESCRIBE from_mssql;
  SELECT
    (SELECT count(*) FROM from_mssql) AS mssql_rows,
    (SELECT count(*) FROM marts.by_month_category) AS duck_rows,
    (SELECT count(*) FROM (
       SELECT year_month, category, round(CAST(revenue AS DOUBLE), 2), CAST(units AS BIGINT), round(CAST(avg_unit_price AS DOUBLE), 4) FROM from_mssql
       EXCEPT
       SELECT year_month, category, round(CAST(revenue AS DOUBLE), 2), CAST(units AS BIGINT), round(CAST(avg_unit_price AS DOUBLE), 4) FROM marts.by_month_category)) AS only_mssql,
    (SELECT count(*) FROM (
       SELECT year_month, category, round(CAST(revenue AS DOUBLE), 2), CAST(units AS BIGINT), round(CAST(avg_unit_price AS DOUBLE), 4) FROM marts.by_month_category
       EXCEPT
       SELECT year_month, category, round(CAST(revenue AS DOUBLE), 2), CAST(units AS BIGINT), round(CAST(avg_unit_price AS DOUBLE), 4) FROM from_mssql)) AS only_duck;"
