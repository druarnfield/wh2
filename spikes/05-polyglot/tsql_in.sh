#!/usr/bin/env bash
# For each T-SQL file: show the DuckDB translation, run it on DuckDB and on SQL Server, compare.
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../env.sh"
HERE="$REPO_ROOT/spikes/05-polyglot"
mkdir -p "$HERE/out"

for f in "$HERE"/tsql/q*.sql; do
  name="$(basename "$f" .sql)"
  q="$(cat "$f")"
  echo "================ $name"

  echo "-- translation"
  ddb -cmd "INSTALL polyglot FROM community; LOAD polyglot;" -noheader -list \
    -c "SELECT polyglot_transpile(\$tsql\$${q}\$tsql\$, 'tsql');" 2>&1 | tee "$HERE/out/$name.duckdb.sql"

  echo "-- comparison"
  ddb_ms "$WH_DB" -cmd "LOAD polyglot;" -c "
    CREATE OR REPLACE TEMP TABLE a AS SELECT * FROM polyglot_query(\$tsql\$${q}\$tsql\$, 'tsql');
    CREATE OR REPLACE TEMP TABLE b AS SELECT * FROM mssql_scan('ms', \$tsql\$${q}\$tsql\$);
    SELECT '${name}' AS query,
      (SELECT count(*) FROM a) AS duck_rows,
      (SELECT count(*) FROM b) AS mssql_rows,
      (SELECT count(*) FROM (SELECT * FROM a EXCEPT SELECT * FROM b)) AS only_duck,
      (SELECT count(*) FROM (SELECT * FROM b EXCEPT SELECT * FROM a)) AS only_mssql;
    DESCRIBE a;
    DESCRIBE b;" 2>&1
done
