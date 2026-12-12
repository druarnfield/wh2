#!/usr/bin/env bash
# Shared helpers for the spikes. Use: source spikes/env.sh
# Requires bash (uses process substitution).

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export REPO_ROOT
export DUCKDB="$REPO_ROOT/bin/duckdb"
export WH_DB="$REPO_ROOT/data/wh.duckdb"
export MSSQL_DB="wh_spike"
export ORA_USER="wh_spike"

# Read values literally, the same way docker's env_file does (no quote processing).
# Not exported: only the helper functions below need them, so child processes do not inherit them.
MSSQL_SA_PASSWORD="$(sed -n 's/^MSSQL_SA_PASSWORD=//p' "$HOME/mssql/.env")"
ORACLE_PWD="$(sed -n 's/^ORACLE_PWD=//p' "$HOME/oracle/.env")"

# Escape a value for use inside a single-quoted SQL string.
_sq() { printf '%s' "$1" | sed "s/'/''/g"; }

_ms_sql() {
  cat <<SQL
INSTALL mssql FROM community;
LOAD mssql;
CREATE OR REPLACE SECRET ms_secret (
  TYPE mssql, host '127.0.0.1', port 1433, database '${MSSQL_DB}',
  user 'sa', password '$(_sq "$MSSQL_SA_PASSWORD")', trust_server_certificate true);
ATTACH '' AS ms (TYPE mssql, SECRET ms_secret);
SQL
}

_ora_sql() {
  cat <<SQL
INSTALL oracle_scanner FROM community;
LOAD oracle_scanner;
CREATE OR REPLACE SECRET ora (
  TYPE oracle, HOST '127.0.0.1', PORT 1521, SERVICE_NAME 'FREEPDB1',
  USER '${ORA_USER}', PASSWORD '$(_sq "$ORACLE_PWD")');
ATTACH 'ora' AS o (TYPE oracle_scanner);
SQL
}

# -no-agent: the CLI switches to an agent output mode when AI_AGENT is set; keep plain output.
# DuckDB with no connections.
ddb() { "$DUCKDB" -no-agent "$@"; }
# DuckDB with SQL Server attached as `ms`.
ddb_ms() { "$DUCKDB" -no-agent -init <(_ms_sql) "$@"; }
# DuckDB with SQL Server attached as `ms` and Oracle attached as `o`.
ddb_all() { "$DUCKDB" -no-agent -init <(_ms_sql; _ora_sql) "$@"; }

# sqlcmd inside the mssql container. Usage: mssql_q -d wh_spike -Q "SELECT 1"
# The password is read from the container's own environment and handed to sqlcmd through
# SQLCMDPASSWORD, so it never appears on a command line.
mssql_q() {
  docker exec -i mssql sh -c \
    'SQLCMDPASSWORD="$MSSQL_SA_PASSWORD" /opt/mssql-tools18/bin/sqlcmd -C -S localhost -U sa -b "$@"' sh "$@"
}

# sqlplus inside the oracle container as SYSTEM on FREEPDB1. SQL is read from stdin.
# The CONNECT line is sent on stdin, so the password never appears on a command line.
ora_q() {
  docker exec -i oracle sh -c \
    '{ printf "CONNECT system/\"%s\"@//localhost:1521/FREEPDB1\n" "$ORACLE_PWD"; cat; } | sqlplus -s -L /nolog'
}
