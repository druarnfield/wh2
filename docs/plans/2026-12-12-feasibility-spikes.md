# Feasibility Spikes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Establish which planned capabilities of the DuckDB-based data engineering tool are achievable with DuckDB v2.0.1 and its community extensions against SQL Server 2019 and Oracle, before any Go is written.

**Architecture:** Each unknown is a spike: a folder of SQL and bash scripts run through the DuckDB CLI, ending in a `README.md` with measurements and a verdict. Spikes share one helper file (`spikes/env.sh`) and one local database (`data/wh.duckdb`). Nothing here is production code.

**Tech Stack:** DuckDB CLI v2.0.1; community extensions `mssql`, `oracle_scanner`, `malloy`, `polyglot`, `xmla`; SQL Server 2019 and Oracle Free in Docker; bash; `uv` and dbt-duckdb for one sub-spike.

**Design:** `docs/plans/2026-12-12-feasibility-spikes-design.md`

---

## Read this first

**This is spike work, not feature work.** There are no unit tests. Each task's "test" is: run the script, compare the output with the stated expectation, and write down what happened. A spike that fails is a valid result. Record the exact error text and move on; do not spend more than about 30 minutes trying to force one route to work.

**Verdicts.** Every spike `README.md` ends with exactly one of: **works**, **works with caveats**, **doesn't work**.

**Extension syntax comes from docs read on 2026-12-12 and has not been run.** These extensions are young and their APIs change. If a statement in this plan errors because the syntax moved, open the doc linked in that task, correct the script, and note the difference in the spike README. That correction is part of the finding.

**Facts established before writing this plan:**

| Fact | Source |
|---|---|
| Machine is Linux x86_64. Installed DuckDB is v1.1.3 (snap); leave it alone. | checked locally |
| DuckDB v2.0.1 CLI: `https://install.duckdb.org/v2.0.1/duckdb-cli-linux-amd64.tar.gz`, SHA256 `b676268be4d39e4e41a904442c9796c9914e645cc085c7505f048f2c992b5eca` | duckdb.org install page |
| SQL Server: container `mssql`, `127.0.0.1:1433`, user `sa`, password in `~/mssql/.env` as `MSSQL_SA_PASSWORD`. `sqlcmd` and `bcp` are at `/opt/mssql-tools18/bin/` inside the container. | checked locally |
| Oracle: container `oracle`, `127.0.0.1:1521`, service `FREEPDB1`, user `system`, password in `~/oracle/.env` as `ORACLE_PWD`. `sqlplus` is inside the container. | checked locally |
| No ODBC driver manager is installed on the host, and the `nanodbc` extension is not published for v2.0.1. The ODBC route in the design is therefore dropped. | community extension list |
| `mssql` extension: native TDS, no driver needed, writes via the BCP protocol. Marked experimental. | [repo](https://github.com/hugr-lab/mssql-extension), [docs](https://hugr-lab.github.io/mssql-extension/) |
| `oracle_scanner` extension: no Oracle client needed, v0.9.0 targets DuckDB v2.0.1. | [repo](https://github.com/krokozyab/quack-oracle) |
| `malloy` extension: built and tested against DuckDB v2.0.0. A build loads only into the exact DuckDB version it was built for. v2.0.1 availability is unconfirmed. | [repo](https://github.com/lloydtabb/malloy-duckdb) |
| `polyglot` extension: loads only into DuckDB v2.0.1. | [docs](https://github.com/tobilg/duckdb-polyglot/blob/main/docs/input-dialects.md) |
| `xmla` extension: `INSTALL xmla FROM community` per its README, but its community page returned 404. Native XMLA over TCP, not HTTP. | [repo](https://github.com/hugr-lab/xmla-extention), [docs](https://hugr-lab.github.io/xmla-extention/) |

**Credentials.** Never write a password into a file in this repo, a commit, or a README. `spikes/env.sh` reads the two `.env` files at run time and passes secrets to DuckDB through a process substitution, so they never touch disk or the process argument list.

**Run every command from the repo root** (`/home/dru/dev/wh`) in bash, after `source spikes/env.sh`.

## File structure

```
.gitignore
bin/duckdb                                  v2.0.1 CLI (git-ignored)
data/wh.duckdb                              local database (git-ignored)
spikes/
  env.sh                                    shared helpers: paths, credentials, ddb/mssql_q/ora_q
  00-setup/
    generate_star.sql                       synthetic star schema in schema `star`
    README.md
  01-mssql-bulk-write/
    write_ext.sql                           CTAS / INSERT / COPY through the mssql extension
    bcp_reference.sh                        CSV export + bcp, the speed reference
    readback.sql                            SQL Server -> DuckDB schema `mirror`
    verify.sql                              row counts, sums, type fidelity
    README.md
  02-oracle-read/
    oracle_setup.sh                         test user and tables in Oracle
    read.sql                                types, pushdown, timing
    copy_through.sql                        Oracle -> SQL Server
    README.md
  03-ssas-xmla/
    RUNBOOK.md                              standalone, for the work machine
  04-malloy-metrics/
    sales.malloy                            joins and measures declared once
    run.sql                                 two grains, check against hand-written SQL, write mart
    README.md
  05-polyglot/
    tsql/q01..q10.sql                       representative T-SQL
    tsql_in.sh                              run each on DuckDB and SQL Server, compare
    dbt/                                    minimal dbt-duckdb project
    tsql_out.sh                             Malloy SQL -> T-SQL -> SQL Server, compare
    README.md
docs/plans/2026-12-12-feasibility-findings.md
```

---

### Task 0: Scaffolding, DuckDB v2.0.1, shared helpers

**Files:**
- Create: `.gitignore`
- Create: `spikes/env.sh`
- Create: `bin/duckdb` (downloaded, not committed)

- [ ] **Step 1: Create `.gitignore`**

```gitignore
bin/
data/
out/
.venv/
target/
logs/
*.duckdb
*.duckdb.wal
```

- [ ] **Step 2: Download and verify DuckDB v2.0.1**

```bash
mkdir -p bin data
curl -fsSL https://install.duckdb.org/v2.0.1/duckdb-cli-linux-amd64.tar.gz -o bin/duckdb-cli.tar.gz
echo "b676268be4d39e4e41a904442c9796c9914e645cc085c7505f048f2c992b5eca  bin/duckdb-cli.tar.gz" | sha256sum -c -
tar -xzf bin/duckdb-cli.tar.gz -C bin && rm bin/duckdb-cli.tar.gz
bin/duckdb --version
```

Expected: `bin/duckdb-cli.tar.gz: OK`, then a version line starting `v2.0.1`. If the checksum fails, stop and report; do not run the binary.

- [ ] **Step 3: Create `spikes/env.sh`**

```bash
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
MSSQL_SA_PASSWORD="$(sed -n 's/^MSSQL_SA_PASSWORD=//p' "$HOME/mssql/.env")"
ORACLE_PWD="$(sed -n 's/^ORACLE_PWD=//p' "$HOME/oracle/.env")"
export MSSQL_SA_PASSWORD ORACLE_PWD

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

# DuckDB with no connections.
ddb() { "$DUCKDB" "$@"; }
# DuckDB with SQL Server attached as `ms`.
ddb_ms() { "$DUCKDB" -init <(_ms_sql) "$@"; }
# DuckDB with SQL Server attached as `ms` and Oracle attached as `o`.
ddb_all() { "$DUCKDB" -init <(_ms_sql; _ora_sql) "$@"; }

# sqlcmd inside the mssql container. Usage: mssql_q -d wh_spike -Q "SELECT 1"
mssql_q() {
  docker exec -i mssql sh -c \
    '/opt/mssql-tools18/bin/sqlcmd -C -S localhost -U sa -P "$MSSQL_SA_PASSWORD" -b "$@"' sh "$@"
}

# sqlplus inside the oracle container as SYSTEM on FREEPDB1. SQL is read from stdin.
ora_q() {
  docker exec -i oracle sh -c \
    'sqlplus -s -L system/"$ORACLE_PWD"@//localhost:1521/FREEPDB1'
}
```

- [ ] **Step 4: Verify the helpers reach both servers**

```bash
source spikes/env.sh
ddb -c "SELECT version();"
mssql_q -Q "SELECT @@VERSION" | head -2
echo "SELECT banner FROM v\$version;" | ora_q
```

Expected: `v2.0.1`; a line containing `Microsoft SQL Server 2019`; a line containing `Oracle Database`.

- [ ] **Step 5: Confirm each extension installs into v2.0.1**

```bash
for e in mssql oracle_scanner malloy polyglot xmla; do
  echo "== $e"
  ddb -c "INSTALL $e FROM community; LOAD $e; SELECT extension_name, extension_version FROM duckdb_extensions() WHERE extension_name = '$e';" 2>&1 | tail -6
done
```

Expected: a row with a version for each. Write down, per extension, either the version or the exact error. A failure here does not stop the plan:
- `malloy` failing is handled in Task 6.
- `xmla` failing is recorded in the Task 5 runbook.
- `mssql` or `polyglot` failing means the affected spike's verdict is **doesn't work**; record it and skip that spike's remaining steps.
- `oracle_scanner` failing: try `oracle` (cofin) in Task 4, which needs Oracle Instant Client.

- [ ] **Step 6: Commit**

```bash
git add .gitignore spikes/env.sh
git commit -m "Add spike scaffolding and shared helpers"
```

---

### Task 1: Synthetic star schema and SQL Server database

**Files:**
- Create: `spikes/00-setup/generate_star.sql`
- Create: `spikes/00-setup/README.md`

The data is deterministic (derived from `hash()` of a row number), so results are repeatable. `dim_customer` deliberately holds non-ASCII names. `type_probe` holds edge values for the type-fidelity check.

- [ ] **Step 1: Create `spikes/00-setup/generate_star.sql`**

```sql
CREATE SCHEMA IF NOT EXISTS star;

CREATE OR REPLACE TABLE star.dim_date AS
SELECT
  CAST(strftime(d, '%Y%m%d') AS INTEGER) AS date_key,
  CAST(d AS DATE)                        AS full_date,
  CAST(year(d) AS INTEGER)               AS year,
  CAST(month(d) AS INTEGER)              AS month,
  strftime(d, '%Y-%m')                   AS year_month,
  CAST(quarter(d) AS INTEGER)            AS quarter,
  dayname(d)                             AS day_name
FROM generate_series(TIMESTAMP '2023-01-01', TIMESTAMP '2025-12-31', INTERVAL 1 DAY) AS t(d);

CREATE OR REPLACE TABLE star.dim_customer AS
SELECT
  CAST(i AS INTEGER) AS customer_key,
  CASE i % 5
    WHEN 0 THEN 'Zoë Müller '
    WHEN 1 THEN '山田 太郎 '
    WHEN 2 THEN 'Łukasz Żółć '
    WHEN 3 THEN 'Ana Conceição '
    ELSE 'John Smith '
  END || CAST(i AS VARCHAR) AS customer_name,
  ['Consumer', 'Corporate', 'Home Office', 'Public Sector'][1 + i % 4] AS segment,
  ['AU', 'NZ', 'GB', 'US', 'DE', 'JP'][1 + i % 6] AS country
FROM range(1, 50001) AS t(i);

CREATE OR REPLACE TABLE star.dim_product AS
SELECT
  CAST(i AS INTEGER) AS product_key,
  'Product ' || CAST(i AS VARCHAR) AS product_name,
  ['Bikes', 'Helmets', 'Lights', 'Locks', 'Tyres', 'Tools', 'Clothing', 'Racks'][1 + i % 8] AS category,
  CAST(5 + (hash(i) % 49500) / 100.0 AS DECIMAL(12, 2)) AS list_price
FROM range(1, 2001) AS t(i);

CREATE OR REPLACE TABLE star.dim_store AS
SELECT
  CAST(i AS INTEGER) AS store_key,
  'Store ' || lpad(CAST(i AS VARCHAR), 3, '0') AS store_name,
  ['North', 'South', 'East', 'West', 'Central'][1 + i % 5] AS region
FROM range(1, 201) AS t(i);

CREATE OR REPLACE TABLE star.fact_sales AS
WITH base AS (
  SELECT i AS sale_id,
         hash(i)              AS h1,
         hash(i + 1000000007) AS h2,
         hash(i + 2000000011) AS h3
  FROM range(1, 5000001) AS t(i)
),
shaped AS (
  SELECT
    CAST(sale_id AS BIGINT) AS sale_id,
    DATE '2023-01-01' + CAST(h1 % 1096 AS INTEGER)                     AS d,
    CAST(1 + h2 % 50000 AS INTEGER)                                    AS customer_key,
    CAST(1 + h3 % 2000 AS INTEGER)                                     AS product_key,
    CAST(1 + (h1 >> 20) % 200 AS INTEGER)                              AS store_key,
    CAST(1 + (h2 >> 20) % 12 AS INTEGER)                               AS quantity,
    CAST(1 + ((h3 >> 20) % 49900) / 100.0 AS DECIMAL(12, 2))           AS unit_price,
    CAST(((h1 >> 40) % 30) / 100.0 AS DECIMAL(5, 4))                   AS discount,
    CAST((h2 >> 30) % 86400 AS BIGINT)                                 AS sec_of_day
  FROM base
)
SELECT
  sale_id,
  CAST(strftime(d, '%Y%m%d') AS INTEGER)                               AS date_key,
  customer_key, product_key, store_key, quantity, unit_price, discount,
  CAST(quantity * unit_price * (1 - discount) AS DECIMAL(18, 4))       AS net_amount,
  CAST(d AS TIMESTAMP) + to_seconds(sec_of_day)                        AS sold_at
FROM shaped;

CREATE OR REPLACE TABLE star.type_probe AS
SELECT * FROM (VALUES
  (1, CAST('12345678901234567890.1234567890' AS DECIMAL(38, 10)), DATE '0001-01-01',
      TIMESTAMP '2024-02-29 23:59:59.123456', 'plain ascii', 9223372036854775807, true),
  (2, CAST('-0.0000000001' AS DECIMAL(38, 10)), DATE '9999-12-31',
      TIMESTAMP '1753-01-01 00:00:00', 'Zoë 山田 Łukasz 🦆', -9223372036854775808, false),
  (3, NULL, NULL, NULL, '', NULL, NULL),
  (4, CAST('0' AS DECIMAL(38, 10)), DATE '2024-12-31',
      TIMESTAMP '2024-12-31 00:00:00', NULL, 0, true)
) AS t(id, dec_val, date_val, ts_val, str_val, big_val, bool_val);

SELECT 'dim_date' AS tbl, count(*) AS n FROM star.dim_date
UNION ALL SELECT 'dim_customer', count(*) FROM star.dim_customer
UNION ALL SELECT 'dim_product', count(*) FROM star.dim_product
UNION ALL SELECT 'dim_store', count(*) FROM star.dim_store
UNION ALL SELECT 'fact_sales', count(*) FROM star.fact_sales
UNION ALL SELECT 'type_probe', count(*) FROM star.type_probe;
```

- [ ] **Step 2: Run it**

```bash
source spikes/env.sh
ddb "$WH_DB" -f spikes/00-setup/generate_star.sql
```

Expected row counts: `dim_date` 1096, `dim_customer` 50000, `dim_product` 2000, `dim_store` 200, `fact_sales` 5000000, `type_probe` 4.

- [ ] **Step 3: Check that every fact key joins to a dimension**

```bash
ddb "$WH_DB" -c "
SELECT count(*) AS orphans FROM star.fact_sales f
LEFT JOIN star.dim_date d USING (date_key)
LEFT JOIN star.dim_customer c USING (customer_key)
LEFT JOIN star.dim_product p USING (product_key)
LEFT JOIN star.dim_store s USING (store_key)
WHERE d.date_key IS NULL OR c.customer_key IS NULL OR p.product_key IS NULL OR s.store_key IS NULL;"
```

Expected: `orphans` = 0.

- [ ] **Step 4: Create the SQL Server database**

```bash
mssql_q -Q "IF DB_ID('wh_spike') IS NULL CREATE DATABASE wh_spike; ALTER DATABASE wh_spike SET RECOVERY SIMPLE;"
mssql_q -Q "SELECT name, recovery_model_desc FROM sys.databases WHERE name = 'wh_spike'"
```

Expected: one row, `wh_spike`, `SIMPLE`. Simple recovery lets bulk loads be minimally logged, which is how a real warehouse load would run.

- [ ] **Step 5: Confirm DuckDB can attach it**

```bash
ddb_ms "$WH_DB" -c "SELECT count(*) AS tables_in_wh_spike FROM duckdb_tables() WHERE database_name = 'ms';"
```

Expected: a single row with `0` and no error. If `-init <(...)` fails with a file error, change `ddb_ms` and `ddb_all` in `spikes/env.sh` to write the init SQL to a `mktemp` file under `$XDG_RUNTIME_DIR` with mode 600, pass that path to `-init`, and delete it afterwards.

- [ ] **Step 6: Write `spikes/00-setup/README.md`**

```markdown
# 00 Setup

DuckDB v2.0.1 CLI in `bin/`, synthetic star schema in `data/wh.duckdb` (schema `star`), and an empty `wh_spike` database in SQL Server.

Regenerate the data with:

    source spikes/env.sh && ddb "$WH_DB" -f spikes/00-setup/generate_star.sql

## Extension install results (DuckDB v2.0.1, linux_amd64)

| Extension | Version or error |
|---|---|
| mssql | |
| oracle_scanner | |
| malloy | |
| polyglot | |
| xmla | |
```

Fill the table from Task 0 Step 5.

- [ ] **Step 7: Commit**

```bash
git add spikes/00-setup
git commit -m "Add synthetic star schema generator"
```

---

### Task 2: Spike 1a, bulk write through the mssql extension

**Files:**
- Create: `spikes/01-mssql-bulk-write/write_ext.sql`

Docs: https://hugr-lab.github.io/mssql-extension/ (writing and settings pages). Relevant settings: `mssql_copy_parallel_writers` (0 = derive from threads, capped at 8), `mssql_copy_flush_rows` (default 102400), `mssql_ctas_use_bcp` (default true), `mssql_insert_use_bcp` (default true).

- [ ] **Step 1: Create `spikes/01-mssql-bulk-write/write_ext.sql`**

```sql
.timer on

-- Dimensions and the type probe (small; not timed for the verdict).
DROP TABLE IF EXISTS ms.dbo.dim_date;
CREATE TABLE ms.dbo.dim_date AS SELECT * FROM star.dim_date;
DROP TABLE IF EXISTS ms.dbo.dim_customer;
CREATE TABLE ms.dbo.dim_customer AS SELECT * FROM star.dim_customer;
DROP TABLE IF EXISTS ms.dbo.dim_product;
CREATE TABLE ms.dbo.dim_product AS SELECT * FROM star.dim_product;
DROP TABLE IF EXISTS ms.dbo.dim_store;
CREATE TABLE ms.dbo.dim_store AS SELECT * FROM star.dim_store;
DROP TABLE IF EXISTS ms.dbo.type_probe;
CREATE TABLE ms.dbo.type_probe AS SELECT * FROM star.type_probe;

-- Route A: CTAS, default parallel writers.
.print 'ROUTE A: CTAS, default writers'
DROP TABLE IF EXISTS ms.dbo.fact_sales;
CREATE TABLE ms.dbo.fact_sales AS SELECT * FROM star.fact_sales;

-- Route B: CTAS, one writer.
.print 'ROUTE B: CTAS, 1 writer'
SET mssql_copy_parallel_writers = 1;
DROP TABLE IF EXISTS ms.dbo.fact_sales_w1;
CREATE TABLE ms.dbo.fact_sales_w1 AS SELECT * FROM star.fact_sales;
RESET mssql_copy_parallel_writers;

-- Route C: INSERT ... SELECT into an existing empty table.
.print 'ROUTE C: INSERT SELECT into existing table'
DROP TABLE IF EXISTS ms.dbo.fact_sales_ins;
CREATE TABLE ms.dbo.fact_sales_ins AS SELECT * FROM star.fact_sales LIMIT 0;
INSERT INTO ms.dbo.fact_sales_ins SELECT * FROM star.fact_sales;

-- Route D: COPY with the bcp format.
.print 'ROUTE D: COPY (FORMAT bcp)'
DROP TABLE IF EXISTS ms.dbo.fact_sales_copy;
CREATE TABLE ms.dbo.fact_sales_copy AS SELECT * FROM star.fact_sales LIMIT 0;
COPY star.fact_sales TO 'ms.dbo.fact_sales_copy' (FORMAT 'bcp');
```

- [ ] **Step 2: Run it and capture the output**

```bash
source spikes/env.sh
mkdir -p spikes/01-mssql-bulk-write/out
ddb_ms "$WH_DB" -f spikes/01-mssql-bulk-write/write_ext.sql 2>&1 | tee spikes/01-mssql-bulk-write/out/write_ext.log
```

Expected: after each `ROUTE` line, a `Run Time (s): real N` line for the DROP and one for the load. If a route errors, the script continues to the next; note the error. `out/` is git-ignored.

- [ ] **Step 3: Confirm row counts in SQL Server**

```bash
mssql_q -d wh_spike -Q "SET NOCOUNT ON; SELECT t.name, SUM(p.rows) AS row_count FROM sys.tables t JOIN sys.partitions p ON p.object_id = t.object_id AND p.index_id IN (0,1) GROUP BY t.name ORDER BY t.name"
```

Expected: `fact_sales`, `fact_sales_w1`, `fact_sales_ins`, `fact_sales_copy` each 5000000 (for the routes that succeeded); `dim_customer` 50000; `dim_date` 1096; `dim_product` 2000; `dim_store` 200; `type_probe` 4.

- [ ] **Step 4: Record the column types SQL Server ended up with**

```bash
mssql_q -d wh_spike -Q "SET NOCOUNT ON; SELECT TABLE_NAME, COLUMN_NAME, DATA_TYPE, CHARACTER_MAXIMUM_LENGTH AS len, NUMERIC_PRECISION AS p, NUMERIC_SCALE AS s, DATETIME_PRECISION AS dtp FROM INFORMATION_SCHEMA.COLUMNS WHERE TABLE_NAME IN ('fact_sales','dim_customer','type_probe') ORDER BY TABLE_NAME, ORDINAL_POSITION" | tee spikes/01-mssql-bulk-write/out/column_types.txt
```

Things to look for and write down: are strings `nvarchar(max)` or sized? Is `sold_at` `datetime2`, and with what precision? Do decimals keep their precision and scale? `nvarchar(max)` columns matter because they cannot be indexed and slow down joins.

- [ ] **Step 5: Commit**

```bash
git add spikes/01-mssql-bulk-write/write_ext.sql
git commit -m "Spike 1: bulk write routes through mssql extension"
```

---

### Task 3: Spike 1b, bcp reference, read back, verify, verdict

**Files:**
- Create: `spikes/01-mssql-bulk-write/bcp_reference.sh`
- Create: `spikes/01-mssql-bulk-write/readback.sql`
- Create: `spikes/01-mssql-bulk-write/verify.sql`
- Create: `spikes/01-mssql-bulk-write/README.md`

- [ ] **Step 1: Create `spikes/01-mssql-bulk-write/bcp_reference.sh`**

This is the speed reference: export to CSV, copy the file into the container, load with Microsoft's `bcp`. `fact_sales` has no text columns, so character mode is safe.

```bash
#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../env.sh"

CSV="$REPO_ROOT/data/fact_sales.csv"

echo "== export CSV from DuckDB"
time ddb "$WH_DB" -c "COPY star.fact_sales TO '$CSV' (FORMAT csv, HEADER false, DELIMITER '|');"
ls -lh "$CSV"

echo "== create target table"
mssql_q -d "$MSSQL_DB" -Q "
IF OBJECT_ID('dbo.fact_sales_bcp') IS NOT NULL DROP TABLE dbo.fact_sales_bcp;
CREATE TABLE dbo.fact_sales_bcp (
  sale_id bigint, date_key int, customer_key int, product_key int, store_key int,
  quantity int, unit_price decimal(12,2), discount decimal(5,4),
  net_amount decimal(18,4), sold_at datetime2(6));"

echo "== copy file into container"
time docker cp "$CSV" mssql:/tmp/fact_sales.csv

echo "== bcp in"
time docker exec mssql sh -c \
  '/opt/mssql-tools18/bin/bcp dbo.fact_sales_bcp in /tmp/fact_sales.csv -S localhost -d wh_spike -U sa -P "$MSSQL_SA_PASSWORD" -u -c -t "|" -b 100000 -h TABLOCK' | tail -4

echo "== clean up"
docker exec -u root mssql rm -f /tmp/fact_sales.csv
rm -f "$CSV"
```

- [ ] **Step 2: Run it**

```bash
chmod +x spikes/01-mssql-bulk-write/bcp_reference.sh
spikes/01-mssql-bulk-write/bcp_reference.sh 2>&1 | tee spikes/01-mssql-bulk-write/out/bcp_reference.log
```

Expected: bcp ends with `5000000 rows copied.` and a `Clock Time (ms.) Total` line. The reference time is export + copy + bcp added together, because a real pipeline would pay all three.

- [ ] **Step 3: Create `spikes/01-mssql-bulk-write/readback.sql`**

```sql
.timer on
CREATE SCHEMA IF NOT EXISTS mirror;

CREATE OR REPLACE TABLE mirror.dim_date     AS SELECT * FROM ms.dbo.dim_date;
CREATE OR REPLACE TABLE mirror.dim_customer AS SELECT * FROM ms.dbo.dim_customer;
CREATE OR REPLACE TABLE mirror.dim_product  AS SELECT * FROM ms.dbo.dim_product;
CREATE OR REPLACE TABLE mirror.dim_store    AS SELECT * FROM ms.dbo.dim_store;
CREATE OR REPLACE TABLE mirror.type_probe   AS SELECT * FROM ms.dbo.type_probe;

.print 'READBACK: fact_sales full table'
CREATE OR REPLACE TABLE mirror.fact_sales AS SELECT * FROM ms.dbo.fact_sales;

.print 'READBACK: filtered (pushdown check)'
EXPLAIN ANALYZE
SELECT count(*), sum(net_amount) FROM ms.dbo.fact_sales
WHERE date_key BETWEEN 20250101 AND 20250131 AND store_key = 7;
```

- [ ] **Step 4: Run it**

```bash
ddb_ms "$WH_DB" -f spikes/01-mssql-bulk-write/readback.sql 2>&1 | tee spikes/01-mssql-bulk-write/out/readback.log
```

Expected: a run time after `READBACK: fact_sales full table`. In the `EXPLAIN ANALYZE` output, look for the T-SQL sent to SQL Server and note whether the `WHERE` clause (and ideally the aggregate) appears in it. If the plan shows 5,000,000 rows coming out of the scan, pushdown did not happen.

- [ ] **Step 5: Create `spikes/01-mssql-bulk-write/verify.sql`**

```sql
-- 1. Fact round trip: counts and sums must match exactly.
SELECT 'star' AS side, count(*) AS n, sum(net_amount) AS net, sum(quantity) AS qty,
       min(sold_at) AS min_ts, max(sold_at) AS max_ts FROM star.fact_sales
UNION ALL
SELECT 'mirror', count(*), sum(net_amount), sum(quantity), min(sold_at), max(sold_at) FROM mirror.fact_sales;

-- 2. Row-level difference on the fact table, both directions. Expect 0 and 0.
SELECT
  (SELECT count(*) FROM (SELECT * FROM star.fact_sales EXCEPT SELECT * FROM mirror.fact_sales))   AS only_in_star,
  (SELECT count(*) FROM (SELECT * FROM mirror.fact_sales EXCEPT SELECT * FROM star.fact_sales))   AS only_in_mirror;

-- 3. Unicode round trip on customer names. Expect 0 and 0.
SELECT
  (SELECT count(*) FROM (SELECT * FROM star.dim_customer EXCEPT SELECT * FROM mirror.dim_customer)) AS only_in_star,
  (SELECT count(*) FROM (SELECT * FROM mirror.dim_customer EXCEPT SELECT * FROM star.dim_customer)) AS only_in_mirror;

-- 4. Type probe, side by side, for reading by eye.
DESCRIBE star.type_probe;
DESCRIBE mirror.type_probe;
SELECT 'star' AS side, * FROM star.type_probe
UNION ALL BY NAME
SELECT 'mirror' AS side, * FROM mirror.type_probe
ORDER BY id, side;
```

- [ ] **Step 6: Run it**

```bash
ddb "$WH_DB" -f spikes/01-mssql-bulk-write/verify.sql 2>&1 | tee spikes/01-mssql-bulk-write/out/verify.log
```

Expected: check 1 rows identical; checks 2 and 3 all zeros. For check 4, compare each probe value: the 38-digit decimal, the year-0001 and year-9999 dates, microseconds on the timestamp, the emoji string, the empty string versus NULL (row 3 has an empty string, row 4 has NULL; they must stay distinct), and the boolean. If check 4's `UNION ALL BY NAME` errors because types differ between sides, that difference is itself the finding: record both `DESCRIBE` outputs and run the two `SELECT`s separately.

- [ ] **Step 7: Write `spikes/01-mssql-bulk-write/README.md`**

Compute rows per second as 5,000,000 divided by the load's `real` seconds. Fill every cell; write the error text where a route failed.

```markdown
# 01 Bulk write to SQL Server

**Question.** Can DuckDB land a few million rows in SQL Server fast enough to be the daily path?

Setup: 5,000,000-row `fact_sales` (10 columns), SQL Server 2019 in Docker on the same host, database in SIMPLE recovery, `mssql` extension version ____.

## Write speed

| Route | Seconds | Rows/sec | Notes |
|---|---|---|---|
| A. CTAS, default writers | | | |
| B. CTAS, 1 writer | | | |
| C. INSERT SELECT, existing table | | | |
| D. COPY (FORMAT bcp) | | | |
| Reference: CSV export + docker cp + bcp | | | export __ s, cp __ s, bcp __ s |

## Read speed

| Operation | Seconds | Rows/sec |
|---|---|---|
| Full read of fact_sales into DuckDB | | |

Filter pushdown: ____ (quote the T-SQL from EXPLAIN ANALYZE)

## Fidelity

| Check | Result |
|---|---|
| Fact counts and sums match | |
| Fact row-level EXCEPT, both directions | |
| Unicode customer names round trip | |
| DECIMAL(38,10) extremes | |
| DATE 0001-01-01 and 9999-12-31 | |
| TIMESTAMP microseconds | |
| Empty string stays distinct from NULL | |
| BOOLEAN | |

Column types created in SQL Server: (paste from `out/column_types.txt`, noting any `nvarchar(max)`)

## Syntax differences from the plan

## Verdict

**works | works with caveats | doesn't work**

One paragraph: is the extension's best route within roughly 2x of the bcp reference? If not, the Go tool needs its own bulk loader.
```

- [ ] **Step 8: Commit**

```bash
git add spikes/01-mssql-bulk-write
git commit -m "Spike 1: bcp reference, read back, verification and verdict"
```

---

### Task 4: Spike 2, read Oracle

**Files:**
- Create: `spikes/02-oracle-read/oracle_setup.sh`
- Create: `spikes/02-oracle-read/read.sql`
- Create: `spikes/02-oracle-read/copy_through.sql`
- Create: `spikes/02-oracle-read/README.md`

Docs: https://github.com/krokozyab/quack-oracle. Relevant settings: `oracle_unconstrained_number` (`'varchar'` default, `'double'`, or `'decimal(p,s)'`), `oracle_filter_pushdown`, `oracle_aggregate_pushdown`, `oracle_fetch_rows` (default 16384).

- [ ] **Step 1: Create `spikes/02-oracle-read/oracle_setup.sh`**

The test user reuses the `ORACLE_PWD` value as its own password so no new credential is introduced. Non-ASCII text is inserted with `UNISTR` so the result does not depend on the client's character set.

```bash
#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../env.sh"

ora_q <<SQL
WHENEVER SQLERROR CONTINUE
DROP USER wh_spike CASCADE;
WHENEVER SQLERROR EXIT FAILURE
CREATE USER wh_spike IDENTIFIED BY "${ORACLE_PWD}" QUOTA UNLIMITED ON USERS;
GRANT CREATE SESSION, CREATE TABLE TO wh_spike;

CREATE TABLE wh_spike.t_types (
  id      NUMBER(10) PRIMARY KEY,
  n_plain NUMBER,
  n_int   NUMBER(18),
  n_dec   NUMBER(18,4),
  d       DATE,
  ts      TIMESTAMP(6),
  v       VARCHAR2(200),
  nv      NVARCHAR2(200),
  c       CLOB
);
INSERT INTO wh_spike.t_types VALUES (1, 123456789.123456789, 123456789012345678, 12345678901234.5678,
  TO_DATE('2024-02-29 13:14:15', 'YYYY-MM-DD HH24:MI:SS'),
  TO_TIMESTAMP('2024-02-29 23:59:59.123456', 'YYYY-MM-DD HH24:MI:SS.FF6'),
  'plain ascii', N'plain ascii', RPAD('x', 4000, 'x') || RPAD('y', 4000, 'y'));
INSERT INTO wh_spike.t_types VALUES (2, -0.000001, -1, -0.0001,
  DATE '0001-01-01', TIMESTAMP '9999-12-31 23:59:59.999999',
  UNISTR('Zo\00EB \5C71\7530 \0141ukasz'), UNISTR('Zo\00EB \5C71\7530 \0141ukasz'),
  TO_CLOB(UNISTR('\5C71\7530')));
INSERT INTO wh_spike.t_types VALUES (3, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL);
COMMIT;

CREATE TABLE wh_spike.t_orders AS
SELECT
  CAST(ROWNUM AS NUMBER(12))                             AS id,
  CAST(MOD(ROWNUM, 50000) + 1 AS NUMBER(10))             AS customer_id,
  DATE '2023-01-01' + MOD(ROWNUM, 1096)                  AS order_date,
  CAST(MOD(ROWNUM * 7919, 50000) / 100 AS NUMBER(12,2))  AS amount,
  CAST(CASE MOD(ROWNUM, 4) WHEN 0 THEN 'NEW' WHEN 1 THEN 'PAID' WHEN 2 THEN 'SHIPPED' ELSE 'CLOSED' END AS VARCHAR2(10)) AS status
FROM (SELECT 1 FROM dual CONNECT BY LEVEL <= 1000) a
CROSS JOIN (SELECT 1 FROM dual CONNECT BY LEVEL <= 1000) b;

SELECT 't_types' AS tbl, COUNT(*) AS n FROM wh_spike.t_types
UNION ALL SELECT 't_orders', COUNT(*) FROM wh_spike.t_orders;
EXIT
SQL
```

- [ ] **Step 2: Run it**

```bash
chmod +x spikes/02-oracle-read/oracle_setup.sh
source spikes/env.sh
spikes/02-oracle-read/oracle_setup.sh
```

Expected: `t_types` 3 and `t_orders` 1000000. The first run prints an `ORA-01918` error for the `DROP USER`; that is expected and ignored.

- [ ] **Step 3: Create `spikes/02-oracle-read/read.sql`**

```sql
.timer on

.print 'CATALOG: how Oracle tables are exposed'
SELECT database_name, schema_name, table_name FROM duckdb_tables() WHERE database_name = 'o';

.print 'TYPES: default mapping'
DESCRIBE o.T_TYPES;
SELECT id, n_plain, n_int, n_dec, d, ts, v, nv, length(c) AS clob_len FROM o.T_TYPES ORDER BY id;

.print 'TYPES: unconstrained NUMBER as decimal'
SET oracle_unconstrained_number = 'decimal(38,10)';
DESCRIBE o.T_TYPES;
SELECT id, n_plain FROM o.T_TYPES ORDER BY id;
RESET oracle_unconstrained_number;

.print 'PUSHDOWN: filter + aggregate'
EXPLAIN ANALYZE
SELECT count(*), sum(AMOUNT) FROM o.T_ORDERS
WHERE ORDER_DATE >= DATE '2025-01-01' AND CUSTOMER_ID = 42;

.print 'READ: full table into DuckDB'
CREATE SCHEMA IF NOT EXISTS mirror;
CREATE OR REPLACE TABLE mirror.ora_orders AS SELECT * FROM o.T_ORDERS;
SELECT count(*) AS n, sum(AMOUNT) AS total, min(ORDER_DATE) AS min_d, max(ORDER_DATE) AS max_d FROM mirror.ora_orders;
```

- [ ] **Step 4: Run it**

```bash
mkdir -p spikes/02-oracle-read/out
ddb_all "$WH_DB" -f spikes/02-oracle-read/read.sql 2>&1 | tee spikes/02-oracle-read/out/read.log
```

Expected and what to record:
- `CATALOG` shows `T_TYPES` and `T_ORDERS`. If they sit under a schema (for example `o.WH_SPIKE.T_ORDERS`), fix the table references in `read.sql` and `copy_through.sql` and note it.
- `TYPES`: `clob_len` for id 1 is 8000. Row 2's `v` and `nv` show `Zoë 山田 Łukasz`. Oracle `DATE` carries a time, so `d` for id 1 should show `13:14:15`. Note the DuckDB type chosen for each column, and what `n_plain` looks like under each setting.
- `PUSHDOWN`: note the Oracle SQL shown and whether the `WHERE` and the aggregate are in it.
- `READ`: `n` = 1000000. Record the run time.

Cross-check the total in Oracle:

```bash
echo "SELECT COUNT(*), SUM(amount) FROM wh_spike.t_orders;" | ora_q
```

Expected: the same count and sum as `mirror.ora_orders`.

- [ ] **Step 5: Create `spikes/02-oracle-read/copy_through.sql`**

This is the linked-server replacement case: Oracle to SQL Server in one statement, with DuckDB in the middle and nothing stored locally.

```sql
.timer on
.print 'COPY THROUGH: Oracle -> SQL Server'
DROP TABLE IF EXISTS ms.dbo.ora_orders;
CREATE TABLE ms.dbo.ora_orders AS SELECT * FROM o.T_ORDERS;

DROP TABLE IF EXISTS ms.dbo.ora_types;
CREATE TABLE ms.dbo.ora_types AS SELECT * FROM o.T_TYPES;
```

- [ ] **Step 6: Run it and check the result in SQL Server**

```bash
ddb_all "$WH_DB" -f spikes/02-oracle-read/copy_through.sql 2>&1 | tee spikes/02-oracle-read/out/copy_through.log
mssql_q -d wh_spike -Q "SET NOCOUNT ON; SELECT COUNT(*) AS n, SUM(AMOUNT) AS total FROM dbo.ora_orders; SELECT COLUMN_NAME, DATA_TYPE, NUMERIC_PRECISION, NUMERIC_SCALE, CHARACTER_MAXIMUM_LENGTH FROM INFORMATION_SCHEMA.COLUMNS WHERE TABLE_NAME IN ('ora_orders','ora_types') ORDER BY TABLE_NAME, ORDINAL_POSITION; SELECT id, v, nv, LEN(c) AS clob_len FROM dbo.ora_types ORDER BY id"
```

Expected: `n` = 1000000 with the same total as Oracle; `clob_len` 8000 for id 1; non-ASCII text intact for id 2.

- [ ] **Step 7: If `oracle_scanner` did not work, try `oracle` (cofin)**

Skip this step when Steps 3 to 6 succeeded.

The `oracle` extension needs Oracle Instant Client Basic on the host. Download the Basic Light zip for Linux x86-64 from https://www.oracle.com/database/technologies/instant-client/linux-x86-64-downloads.html into `bin/instantclient/`, unzip it, then:

```bash
export LD_LIBRARY_PATH="$REPO_ROOT/bin/instantclient/$(ls bin/instantclient | head -1):${LD_LIBRARY_PATH:-}"
ddb -c "
INSTALL oracle FROM community; LOAD oracle;
CREATE SECRET ora2 (TYPE oracle, HOST '127.0.0.1', PORT 1521, SERVICE 'FREEPDB1', USER 'wh_spike', PASSWORD getenv('ORACLE_PWD'));
ATTACH '' AS o2 (TYPE oracle, SECRET ora2);
SELECT count(*) FROM o2.WH_SPIKE.T_ORDERS;"
```

If `getenv` is refused inside `CREATE SECRET`, pass the SQL through `-init <(...)` the way `_ora_sql` does in `spikes/env.sh`. Record the outcome. Note in the README that this route adds a client-library dependency the tool would have to ship or document.

- [ ] **Step 8: Write `spikes/02-oracle-read/README.md`**

```markdown
# 02 Read Oracle

**Question.** Can DuckDB read Oracle tables with correct types, and does it push filters down?

Setup: Oracle Free in Docker on the same host, `oracle_scanner` extension version ____, no Oracle client installed.

## Type mapping

| Oracle type | DuckDB type | Value correct? | Notes |
|---|---|---|---|
| NUMBER (unconstrained), default setting | | | |
| NUMBER (unconstrained), `decimal(38,10)` setting | | | |
| NUMBER(18) | | | |
| NUMBER(18,4) | | | |
| DATE (with time part) | | | |
| TIMESTAMP(6) | | | |
| VARCHAR2 with non-ASCII | | | |
| NVARCHAR2 with non-ASCII | | | |
| CLOB (8000 chars) | | | |

## Pushdown

Filter pushed down: ____  Aggregate pushed down: ____

Oracle SQL observed:

## Speed (1,000,000 rows, 5 columns)

| Operation | Seconds | Rows/sec |
|---|---|---|
| Oracle -> DuckDB | | |
| Oracle -> SQL Server (copy through) | | |

## Copy-through fidelity in SQL Server

Counts and sums match: ____  Column types created: ____

## Syntax differences from the plan

## Verdict

**works | works with caveats | doesn't work**
```

- [ ] **Step 9: Commit**

```bash
git add spikes/02-oracle-read
git commit -m "Spike 2: Oracle read, pushdown and copy-through"
```

---

### Task 5: Spike 3, SSAS runbook

**Files:**
- Create: `spikes/03-ssas-xmla/RUNBOOK.md`

This spike is not run here. The deliverable is a document someone can follow on a Linux machine at work with no access to this repo.

- [ ] **Step 1: Create `spikes/03-ssas-xmla/RUNBOOK.md`**

Before writing, replace the one line marked `LOCAL RESULT` with what Task 0 Step 5 showed for `xmla` on this machine (the version, or the exact error).

````markdown
# Runbook: query SSAS from DuckDB on Linux

**Purpose.** Find out whether DuckDB on Linux can read SQL Server Analysis Services using the `xmla` community extension. Takes about 30 to 45 minutes.

**You need:**
- A Linux x86_64 machine on the work network, with `curl`, `tar`, and permission to install packages.
- The SSAS server's hostname and TCP port. The default instance listens on 2383. A named instance uses a different port, set in its `msmdsrv.ini`; ask the SSAS admin. The extension has no instance lookup, so the port is required.
- A Windows domain account with read access to at least one SSAS database.
- To know whether each test database is Tabular or Multidimensional.

**Background.** The extension speaks the native XMLA protocol over TCP. It does not use HTTP, IIS, or `msmdpump.dll`. Its docs are at https://hugr-lab.github.io/xmla-extention/ and the source is https://github.com/hugr-lab/xmla-extention. As of 2026-12-12 its docs say NTLM was verified against SQL Server 2022 and Kerberos was not verified against a live server. Every column comes back as text, and filters are not pushed down.

Keep a text file open and paste in the output of each step. The form at the end summarises it.

## 1. Check the port is reachable

```bash
SSAS_HOST=your-ssas-hostname
SSAS_PORT=2383
timeout 5 bash -c "</dev/tcp/$SSAS_HOST/$SSAS_PORT" && echo "port open" || echo "port closed or filtered"
```

If the port is closed, stop here. Record it and ask the network or SSAS admin about a firewall rule.

## 2. Install DuckDB v2.0.1

```bash
mkdir -p ~/ssas-spike && cd ~/ssas-spike
curl -fsSL https://install.duckdb.org/v2.0.1/duckdb-cli-linux-amd64.tar.gz -o duckdb-cli.tar.gz
echo "b676268be4d39e4e41a904442c9796c9914e645cc085c7505f048f2c992b5eca  duckdb-cli.tar.gz" | sha256sum -c -
tar -xzf duckdb-cli.tar.gz && rm duckdb-cli.tar.gz
./duckdb --version
```

Expected: `duckdb-cli.tar.gz: OK` and a version starting `v2.0.1`. If the checksum fails, do not run the binary.

## 3. Install the authentication libraries

Debian or Ubuntu:

```bash
sudo apt-get update && sudo apt-get install -y libkrb5-3 libgssapi-krb5-2 gss-ntlmssp krb5-user
```

RHEL or Fedora:

```bash
sudo dnf install -y krb5-libs krb5-workstation gssntlmssp
```

The extension's docs name MIT Kerberos as its only native dependency and `gss-ntlmssp` as required for NTLM, without giving package names. The names above are the usual ones. If a later step reports a missing library, record the message.

## 4. Install the extension

```bash
./duckdb -c "INSTALL xmla FROM community; LOAD xmla; SELECT extension_name, extension_version FROM duckdb_extensions() WHERE extension_name = 'xmla';"
```

Expected: one row with a version.

LOCAL RESULT on the dev machine, 2026-12-12: ____

If `INSTALL` fails with a 404 or "not found", the extension is not published for DuckDB v2.0.1 on this platform. Record the exact error, check https://github.com/hugr-lab/xmla-extention/releases for a prebuilt file and which DuckDB version it targets, and stop. That is a complete result for this runbook.

## 5. Connect with NTLM

The password is read without echo and passed to DuckDB through a pipe, so it does not land in shell history or a file.

```bash
read -p "Domain user (DOMAIN\\user or user@domain): " SSAS_USER
read -s -p "Password: " SSAS_PASS; echo
SSAS_CATALOG="name of one SSAS database"

q() { printf '%s' "$1" | sed "s/'/''/g"; }
ssas() {
  ./duckdb -init <(cat <<SQL
LOAD xmla;
CREATE SECRET ssas (TYPE xmla, HOST '$(q "$SSAS_HOST")', PORT $SSAS_PORT,
  MECHANISM 'ntlm', USER '$(q "$SSAS_USER")', PASSWORD '$(q "$SSAS_PASS")');
SQL
) "$@"
}

ssas -c "SELECT * FROM xmla_discover('secret=ssas', 'DBSCHEMA_CATALOGS');"
```

Expected: one row per SSAS database you can see. Record how many rows and the column names.

If authentication fails, record the exact error, then try Kerberos (step 5b). If both fail, stop and fill in the form.

### 5b. Kerberos, only if NTLM failed

```bash
kinit your-user@YOUR.REALM
klist
./duckdb -c "LOAD xmla; SELECT * FROM xmla_discover('host=$SSAS_HOST port=$SSAS_PORT mechanism=kerberos', 'DBSCHEMA_CATALOGS');"
```

If this works and NTLM did not, replace the body of the `ssas` function with the connection string form for the remaining steps, using `'host=... port=... mechanism=kerberos'` wherever `'secret=ssas'` appears.

## 6. Discover what is in a database

```bash
ssas -c "SELECT * FROM xmla_discover('secret=ssas', 'MDSCHEMA_CUBES', catalog := '$SSAS_CATALOG');"
ssas -c "SELECT * FROM xmla_discover('secret=ssas', 'MDSCHEMA_MEASURES', catalog := '$SSAS_CATALOG') LIMIT 20;"
ssas -c "SELECT * FROM xmla_discover('secret=ssas', 'MDSCHEMA_DIMENSIONS', catalog := '$SSAS_CATALOG') LIMIT 20;"
ssas -c "SELECT * FROM xmla_discover('secret=ssas', 'DBSCHEMA_TABLES', catalog := '$SSAS_CATALOG') LIMIT 20;"
```

Record: does each return rows? Pick one table name (Tabular) or cube name (Multidimensional) and one measure name for the next steps.

## 7. Run a DAX query (Tabular databases)

Replace `Sales` with a real table name from step 6.

```bash
ssas -c ".timer on" -c "SELECT * FROM xmla_execute('secret=ssas', 'EVALUATE TOPN(10, Sales)', catalog := '$SSAS_CATALOG');"
ssas -c ".timer on" -c "CREATE TABLE t AS SELECT * FROM xmla_execute('secret=ssas', 'EVALUATE Sales', catalog := '$SSAS_CATALOG'); SELECT count(*) FROM t; DESCRIBE t;"
```

Record: the row count, the run time for the full-table query, and the column names and types that `DESCRIBE` shows.

Then one aggregate, replacing the column and measure names:

```bash
ssas -c "SELECT * FROM xmla_execute('secret=ssas', 'EVALUATE SUMMARIZECOLUMNS(''Date''[Year], \"Total\", [Your Measure])', catalog := '$SSAS_CATALOG');"
```

## 8. Run an MDX query (Multidimensional databases)

Replace the cube, measure, and hierarchy names.

```bash
ssas -c ".timer on" -c "SELECT * FROM xmla_execute('secret=ssas', 'SELECT {[Measures].[Your Measure]} ON COLUMNS, [Date].[Calendar Year].MEMBERS ON ROWS FROM [Your Cube]', catalog := '$SSAS_CATALOG');"
```

Record: whether rows come back, and what the column names look like. The docs say MDX columns keep MDX unique names such as `[Date].[Calendar Year].[Calendar Year].[MEMBER_CAPTION]`.

## 9. Attach as a database (Tabular only)

```bash
ssas -c "ATTACH 'secret=ssas' AS aw (TYPE xmla, CATALOG '$SSAS_CATALOG'); SHOW ALL TABLES; "
```

Then, with a real table name from the output:

```bash
ssas -c "ATTACH 'secret=ssas' AS aw (TYPE xmla, CATALOG '$SSAS_CATALOG'); SELECT * FROM aw.\"$SSAS_CATALOG\".\"Sales\" LIMIT 5;"
```

If the `ATTACH` syntax is refused, see https://hugr-lab.github.io/xmla-extention/connecting/ and record what worked.

## 10. Save a result to Parquet

This checks the path the tool would use to land SSAS data elsewhere.

```bash
ssas -c "COPY (SELECT * FROM xmla_execute('secret=ssas', 'EVALUATE TOPN(1000, Sales)', catalog := '$SSAS_CATALOG')) TO 'ssas_sample.parquet' (FORMAT parquet); SELECT count(*) FROM 'ssas_sample.parquet';"
```

Expected: 1000 (or the table's row count if smaller). Delete `ssas_sample.parquet` afterwards if it holds real data.

## 11. Clean up

```bash
unset SSAS_PASS
kdestroy 2>/dev/null || true
```

## Results form

Fill this in and bring it back. Write the exact error text wherever something failed.

| Item | Result |
|---|---|
| Date run | |
| Linux distribution and version | |
| SSAS version, and Tabular or Multidimensional | |
| Step 1: port reachable | |
| Step 4: extension version, or install error | |
| Step 5: NTLM connects | |
| Step 5b: Kerberos connects (if tried) | |
| Step 6: discovery returns cubes / measures / tables | |
| Step 7: DAX TOPN works | |
| Step 7: full-table DAX, rows and seconds | |
| Step 7: column types from DESCRIBE | |
| Step 8: MDX works, column naming | |
| Step 9: ATTACH and SELECT work | |
| Step 10: Parquet export works | |
| Anything surprising | |

**Verdict:** works | works with caveats | doesn't work
````

- [ ] **Step 2: Check the runbook stands alone**

Read it top to bottom and confirm that every command uses only variables defined in the runbook (`SSAS_HOST`, `SSAS_PORT`, `SSAS_USER`, `SSAS_PASS`, `SSAS_CATALOG`), that it refers to no file in this repo, and that the `LOCAL RESULT` line is filled in.

```bash
grep -n "spikes/\|env.sh\|WH_DB\|____" spikes/03-ssas-xmla/RUNBOOK.md
```

Expected: no matches. A match on `____` means the `LOCAL RESULT` line is still unfilled.

- [ ] **Step 3: Commit**

```bash
git add spikes/03-ssas-xmla
git commit -m "Spike 3: SSAS xmla runbook for the work machine"
```

---

### Task 6: Spike 4, Malloy over the mirror

**Files:**
- Create: `spikes/04-malloy-metrics/sales.malloy`
- Create: `spikes/04-malloy-metrics/run.sql`
- Create: `spikes/04-malloy-metrics/README.md`

Docs: https://github.com/lloydtabb/malloy-duckdb and its `docs/malloy-in-duckdb.md`. Two documented quirks: a Malloy statement in the same script as the `LOAD malloy` before it is a syntax error, so the `LOAD` goes in `-cmd`; and relative file paths resolve from the directory DuckDB runs in, so run from the repo root.

This spike depends on schema `mirror` from Task 3. If Task 3's read back failed, change `mirror.` to `star.` in `sales.malloy` and `run.sql` and say so in the README.

- [ ] **Step 1: Settle which DuckDB binary runs Malloy**

```bash
source spikes/env.sh
ddb -c "INSTALL malloy FROM community;" && ddb -cmd "LOAD malloy" -c "SELECT * FROM malloy_version();"
```

If this prints a version, use `bin/duckdb` and set `MALLOY_DUCKDB="$DUCKDB"`.

If it fails because no build exists for v2.0.1, fetch a v2.0.0 binary next to the main one:

```bash
mkdir -p bin/v2.0.0
curl -fsSL https://install.duckdb.org/v2.0.0/duckdb-cli-linux-amd64.tar.gz -o bin/v2.0.0/duckdb-cli.tar.gz
tar -xzf bin/v2.0.0/duckdb-cli.tar.gz -C bin/v2.0.0 && rm bin/v2.0.0/duckdb-cli.tar.gz
bin/v2.0.0/duckdb --version
bin/v2.0.0/duckdb -c "INSTALL malloy FROM community;" && bin/v2.0.0/duckdb -cmd "LOAD malloy" -c "SELECT * FROM malloy_version();"
export MALLOY_DUCKDB="$REPO_ROOT/bin/v2.0.0/duckdb"
```

Before running that binary, compare its SHA256 with the value shown for v2.0.0 on https://duckdb.org/docs/2.0/installation.html. Record this as a finding: Malloy and polyglot cannot currently load into the same DuckDB version, so one process cannot use both. Also confirm the v2.0.0 binary can open `data/wh.duckdb`, which v2.0.1 wrote:

```bash
"$MALLOY_DUCKDB" "$WH_DB" -c "SELECT count(*) FROM mirror.fact_sales;"
```

If that fails, export the mirror to Parquet with `bin/duckdb` (`EXPORT DATABASE 'data/export' (FORMAT parquet);`), import it into `data/wh_v200.duckdb` with the v2.0.0 binary (`IMPORT DATABASE 'data/export';`), and use that file as the database for this spike.

If Malloy loads into neither version, the verdict is **doesn't work**; write the README with the errors and skip to Step 8.

- [ ] **Step 2: Create `spikes/04-malloy-metrics/sales.malloy`**

The joins are declared once, in `sales`. Measures are declared once. The two views differ only in what they group by.

```malloy
source: dates is duckdb.table('mirror.dim_date') extend {
  primary_key: date_key
}

source: customers is duckdb.table('mirror.dim_customer') extend {
  primary_key: customer_key
}

source: products is duckdb.table('mirror.dim_product') extend {
  primary_key: product_key
}

source: stores is duckdb.table('mirror.dim_store') extend {
  primary_key: store_key
}

source: sales is duckdb.table('mirror.fact_sales') extend {
  join_one: dates with date_key
  join_one: customers with customer_key
  join_one: products with product_key
  join_one: stores with store_key

  measure:
    order_lines is count()
    revenue is net_amount.sum()
    units is quantity.sum()
    avg_unit_price is revenue / units
    customers_buying is count(customer_key)

  view: by_month_category is {
    group_by: dates.year_month, products.category
    aggregate: revenue, units, avg_unit_price
  }

  view: by_region_segment is {
    group_by: stores.region, customers.segment
    aggregate: revenue, order_lines, customers_buying
  }
}
```

In Malloy, `count(customer_key)` is a distinct count.

- [ ] **Step 3: Install the model and list what it exposes**

```bash
mkdir -p spikes/04-malloy-metrics/out
"$MALLOY_DUCKDB" "$WH_DB" -cmd "LOAD malloy" -c "malloy install 'spikes/04-malloy-metrics/sales.malloy';"
"$MALLOY_DUCKDB" "$WH_DB" -cmd "LOAD malloy" -c "SELECT * FROM malloy_sources();" -c "SELECT * FROM malloy_describe('sales');"
"$MALLOY_DUCKDB" -cmd "LOAD malloy" -c "SELECT function_name, function_type, parameters FROM duckdb_functions() WHERE function_name LIKE 'malloy%' ORDER BY 1;" | tee spikes/04-malloy-metrics/out/functions.txt
```

Expected: `sales` and the four dimension sources are listed; `malloy_describe('sales')` shows the five measures and two views. The third command records the real function signatures, which the docs do not give.

If `duckdb.table('mirror.dim_date')` is rejected because of the schema prefix, create views in the default schema (`CREATE VIEW dim_date AS SELECT * FROM mirror.dim_date;` and so on for all five tables), drop the `mirror.` prefix in `sales.malloy`, reinstall, and record it.

- [ ] **Step 4: Create `spikes/04-malloy-metrics/run.sql`**

```sql
.timer on
CREATE SCHEMA IF NOT EXISTS marts;

-- Grain 1: month x category, from the model.
CREATE OR REPLACE TABLE marts.by_month_category AS
SELECT * FROM %{ sales -> by_month_category }%;

-- Grain 2: region x segment, from the same model, no joins restated.
CREATE OR REPLACE TABLE marts.by_region_segment AS
SELECT * FROM %{ sales -> by_region_segment }%;

-- Grain 3: an ad hoc query that was never declared as a view.
SELECT * FROM %{ sales -> { group_by: dates.year, stores.region; aggregate: revenue, avg_unit_price } }%
ORDER BY 1, 2;

-- The same two grains written by hand, as the answer key.
CREATE OR REPLACE TABLE marts.check_by_month_category AS
SELECT d.year_month, p.category,
       sum(f.net_amount) AS revenue, sum(f.quantity) AS units,
       sum(f.net_amount) / sum(f.quantity) AS avg_unit_price
FROM mirror.fact_sales f
JOIN mirror.dim_date d ON d.date_key = f.date_key
JOIN mirror.dim_product p ON p.product_key = f.product_key
GROUP BY ALL;

CREATE OR REPLACE TABLE marts.check_by_region_segment AS
SELECT s.region, c.segment,
       sum(f.net_amount) AS revenue, count(*) AS order_lines,
       count(DISTINCT f.customer_key) AS customers_buying
FROM mirror.fact_sales f
JOIN mirror.dim_store s ON s.store_key = f.store_key
JOIN mirror.dim_customer c ON c.customer_key = f.customer_key
GROUP BY ALL;

.timer off
DESCRIBE marts.by_month_category;
DESCRIBE marts.by_region_segment;

-- Differences against the answer key. Expect all zeros.
SELECT
  (SELECT count(*) FROM marts.by_month_category) AS malloy_rows_1,
  (SELECT count(*) FROM marts.check_by_month_category) AS check_rows_1,
  (SELECT count(*) FROM (
     SELECT year_month, category, round(revenue, 2), units, round(avg_unit_price, 4) FROM marts.by_month_category
     EXCEPT
     SELECT year_month, category, round(revenue, 2), units, round(avg_unit_price, 4) FROM marts.check_by_month_category)) AS diff_1,
  (SELECT count(*) FROM marts.by_region_segment) AS malloy_rows_2,
  (SELECT count(*) FROM marts.check_by_region_segment) AS check_rows_2,
  (SELECT count(*) FROM (
     SELECT region, segment, round(revenue, 2), order_lines, customers_buying FROM marts.by_region_segment
     EXCEPT
     SELECT region, segment, round(revenue, 2), order_lines, customers_buying FROM marts.check_by_region_segment)) AS diff_2;
```

- [ ] **Step 5: Run it**

```bash
"$MALLOY_DUCKDB" "$WH_DB" -cmd "LOAD malloy" -f spikes/04-malloy-metrics/run.sql 2>&1 | tee spikes/04-malloy-metrics/out/run.log
```

Expected: `malloy_rows_1` = `check_rows_1` = 288 (36 months x 8 categories); `malloy_rows_2` = `check_rows_2` = 20 (5 regions x 4 segments); `diff_1` and `diff_2` = 0. Record the run time of each Malloy query next to its hand-written twin. If a `DESCRIBE` shows column names that differ from the ones in the comparison (for example a prefixed name), adjust the comparison and note the naming rule.

- [ ] **Step 6: Capture the SQL Malloy generates**

Task 9 needs this text.

```bash
"$MALLOY_DUCKDB" "$WH_DB" -cmd "LOAD malloy" -c "malloy sql SELECT * FROM %{ sales -> by_month_category }%;" | tee spikes/04-malloy-metrics/out/by_month_category.raw.txt
```

Open the file. Copy only the SQL statement, without any table borders or headers the CLI added, into `spikes/04-malloy-metrics/out/by_month_category.duckdb.sql`. Confirm it runs on its own:

```bash
ddb "$WH_DB" -f spikes/04-malloy-metrics/out/by_month_category.duckdb.sql | tail -5
```

Expected: rows of month, category, and three numbers. Note in the README how readable the generated SQL is, since people will have to debug it.

- [ ] **Step 7: Write one mart back to SQL Server**

```bash
ddb_ms "$WH_DB" -c "
DROP TABLE IF EXISTS ms.dbo.mart_by_month_category;
CREATE TABLE ms.dbo.mart_by_month_category AS SELECT * FROM marts.by_month_category;"
mssql_q -d wh_spike -Q "SET NOCOUNT ON; SELECT COUNT(*) AS n, CAST(SUM(revenue) AS decimal(20,2)) AS revenue FROM dbo.mart_by_month_category"
ddb "$WH_DB" -c "SELECT count(*) AS n, round(sum(revenue), 2) AS revenue FROM marts.by_month_category;"
```

Expected: both report 288 rows and the same revenue. This uses `bin/duckdb` (v2.0.1) for the write, which is fine because the mart is an ordinary table by this point.

- [ ] **Step 8: Write `spikes/04-malloy-metrics/README.md`**

```markdown
# 04 Malloy over the mirror

**Question.** Can a Malloy model declare the star schema's joins and measures once, then produce results at different grains without repeating the joins?

Setup: `malloy` extension version ____ on DuckDB ____.

## Results

| Check | Result |
|---|---|
| Extension loads into DuckDB v2.0.1 | |
| Extension loads into DuckDB v2.0.0 | |
| Model with 4 joins and 5 measures installs | |
| Month x category matches hand-written SQL | |
| Region x segment (with distinct count) matches hand-written SQL | |
| Ad hoc grain with no declared view works | |
| Generated SQL can be extracted and run on its own | |
| Mart written back to SQL Server | |

## Speed (5,000,000-row fact)

| Query | Malloy seconds | Hand-written seconds |
|---|---|---|
| Month x category | | |
| Region x segment | | |

## Observations

- Lines of Malloy for the model versus lines of SQL for the two hand-written queries:
- Readability of the generated SQL:
- Error messages when the model is wrong (try one deliberate typo and note what the error says):
- Version constraint relative to polyglot:

## Syntax differences from the plan

## Verdict

**works | works with caveats | doesn't work**
```

- [ ] **Step 9: Commit**

```bash
git add spikes/04-malloy-metrics
git commit -m "Spike 4: Malloy metrics over the mirrored star schema"
```

---

### Task 7: Spike 5a, T-SQL in

**Files:**
- Create: `spikes/05-polyglot/tsql/q01_top_brackets.sql` through `q10_variables.sql`
- Create: `spikes/05-polyglot/tsql_in.sh`

Docs: https://github.com/tobilg/duckdb-polyglot/blob/main/docs/input-dialects.md.

Each query runs twice: on DuckDB through `polyglot_query(sql, 'tsql')`, and on SQL Server through the mssql extension. The results are compared inside DuckDB. So the same text works on both, DuckDB gets a `dbo` schema of views over `mirror`.

- [ ] **Step 1: Create the `dbo` views in the local database**

```bash
source spikes/env.sh
ddb "$WH_DB" -c "
CREATE SCHEMA IF NOT EXISTS dbo;
CREATE OR REPLACE VIEW dbo.fact_sales   AS SELECT * FROM mirror.fact_sales;
CREATE OR REPLACE VIEW dbo.dim_date     AS SELECT * FROM mirror.dim_date;
CREATE OR REPLACE VIEW dbo.dim_customer AS SELECT * FROM mirror.dim_customer;
CREATE OR REPLACE VIEW dbo.dim_product  AS SELECT * FROM mirror.dim_product;
CREATE OR REPLACE VIEW dbo.dim_store    AS SELECT * FROM mirror.dim_store;
SELECT count(*) FROM dbo.fact_sales;"
```

Expected: 5000000.

- [ ] **Step 2: Create the ten T-SQL files**

Each exercises a T-SQL feature common in dbt models. No file ends with a semicolon, because the text is embedded in a function call.

`spikes/05-polyglot/tsql/q01_top_brackets.sql`
```sql
SELECT TOP 10 [sale_id], [net_amount]
FROM dbo.fact_sales
ORDER BY [net_amount] DESC, [sale_id]
```

`spikes/05-polyglot/tsql/q02_isnull_iif.sql`
```sql
SELECT c.segment,
       SUM(IIF(f.quantity > 6, 1, 0)) AS big_lines,
       ISNULL(MAX(f.discount), 0) AS max_discount
FROM dbo.fact_sales f
JOIN dbo.dim_customer c ON c.customer_key = f.customer_key
GROUP BY c.segment
```

`spikes/05-polyglot/tsql/q03_date_parts.sql`
```sql
SELECT DATEFROMPARTS(YEAR(sold_at), MONTH(sold_at), 1) AS month_start,
       EOMONTH(sold_at) AS month_end,
       DATEDIFF(day, '2023-01-01', MAX(sold_at)) AS days_in,
       COUNT(*) AS n
FROM dbo.fact_sales
GROUP BY DATEFROMPARTS(YEAR(sold_at), MONTH(sold_at), 1), EOMONTH(sold_at)
```

`spikes/05-polyglot/tsql/q04_strings.sql`
```sql
SELECT TOP 20 customer_key,
       LEN(customer_name) AS name_len,
       CHARINDEX(' ', customer_name) AS first_space,
       LEFT(customer_name, 3) + '-' + CONVERT(varchar(10), customer_key) AS tag
FROM dbo.dim_customer
ORDER BY customer_key
```

`spikes/05-polyglot/tsql/q05_convert_dates.sql`
```sql
SELECT TOP 20 sale_id,
       CONVERT(varchar(10), sold_at, 23) AS iso_date,
       CAST(sold_at AS date) AS d,
       DATEADD(month, 1, sold_at) AS plus_month
FROM dbo.fact_sales
ORDER BY sale_id
```

`spikes/05-polyglot/tsql/q06_cross_apply.sql`
```sql
SELECT c.customer_key, t.sale_id, t.net_amount
FROM (SELECT TOP 5 customer_key FROM dbo.dim_customer ORDER BY customer_key) c
CROSS APPLY (
  SELECT TOP 2 sale_id, net_amount
  FROM dbo.fact_sales f
  WHERE f.customer_key = c.customer_key
  ORDER BY net_amount DESC, sale_id
) t
```

`spikes/05-polyglot/tsql/q07_string_agg.sql`
```sql
SELECT region,
       STRING_AGG(store_name, ',') WITHIN GROUP (ORDER BY store_name) AS stores
FROM dbo.dim_store
WHERE store_key <= 20
GROUP BY region
```

`spikes/05-polyglot/tsql/q08_cte_window.sql`
```sql
WITH m AS (
  SELECT d.year_month, SUM(f.net_amount) AS revenue
  FROM dbo.fact_sales f
  JOIN dbo.dim_date d ON d.date_key = f.date_key
  GROUP BY d.year_month
)
SELECT year_month, revenue,
       SUM(revenue) OVER (ORDER BY year_month ROWS UNBOUNDED PRECEDING) AS running
FROM m
```

`spikes/05-polyglot/tsql/q09_int_division.sql`
```sql
SELECT TOP 10 sale_id,
       quantity / 5 AS int_div,
       quantity % 5 AS modulo,
       TRY_CAST('abc' AS int) AS bad_cast
FROM dbo.fact_sales
ORDER BY sale_id
```

`spikes/05-polyglot/tsql/q10_variables.sql`
```sql
DECLARE @from date = '2025-01-01';
SELECT COUNT(*) AS n FROM dbo.fact_sales WHERE sold_at >= @from
```

`q09` matters because T-SQL divides integers as integers and DuckDB does not. `q10` is expected to fail: the polyglot docs list `@variables` as unsupported. It is here to see what the failure looks like.

- [ ] **Step 3: Find the mssql extension's raw-query function**

```bash
ddb -cmd "LOAD mssql" -c "SELECT function_name, function_type, parameters FROM duckdb_functions() WHERE function_name LIKE 'mssql%' ORDER BY 1;"
```

Expected: a table function that takes an attached database name and a SQL string; the docs call it `mssql_scan`. If its name or argument order differs, change the `mssql_scan('ms', ...)` call in the next step to match.

- [ ] **Step 4: Create `spikes/05-polyglot/tsql_in.sh`**

```bash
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
```

- [ ] **Step 5: Run it**

```bash
chmod +x spikes/05-polyglot/tsql_in.sh
spikes/05-polyglot/tsql_in.sh 2>&1 | tee spikes/05-polyglot/out/tsql_in.log
```

For each query record one of:
- **same**: `only_duck` = 0 and `only_mssql` = 0.
- **different values**: non-zero counts. Look at the rows and say why. `q09` is the one to watch.
- **different types**: the `EXCEPT` errors or the two `DESCRIBE` outputs differ (for example `DECIMAL` versus `DOUBLE`). Re-run that query with both sides cast to `VARCHAR` if you need to see whether the values agree.
- **translation failed**: quote the error.

- [ ] **Step 6: Try the session dialect, which is what a client would use**

```bash
ddb "$WH_DB" -cmd "LOAD polyglot;" \
  -c "SET SESSION allow_parser_override_extension = 'strict';" \
  -c "SET SESSION polyglot_input_dialect = 'tsql';" \
  -c "SELECT TOP 3 [sale_id], ISNULL([discount], 0) AS d FROM dbo.fact_sales ORDER BY [sale_id];" \
  -c "CREATE TABLE dbo.t_ctas AS SELECT TOP 5 sale_id FROM dbo.fact_sales ORDER BY sale_id;" \
  -c "SELECT TOP 5 sale_id INTO dbo.t_into FROM dbo.fact_sales ORDER BY sale_id;" \
  -c "RESET polyglot_input_dialect;" \
  -c "SELECT table_name FROM duckdb_tables() WHERE schema_name = 'dbo';" \
  -c "DROP TABLE IF EXISTS dbo.t_ctas; DROP TABLE IF EXISTS dbo.t_into;"
```

Each `-c` is a separate batch on purpose: the docs say a batch that mixes `SET polyglot_input_dialect` with other statements is not supported. Record whether `CREATE TABLE ... AS` (DuckDB and dbt style) and `SELECT ... INTO` (T-SQL style) each work while the T-SQL dialect is selected. That answer decides what Task 8 should expect.

- [ ] **Step 7: Commit**

```bash
git add spikes/05-polyglot/tsql spikes/05-polyglot/tsql_in.sh
git commit -m "Spike 5: T-SQL in, ten representative queries compared with SQL Server"
```

---

### Task 8: Spike 5b, T-SQL models through dbt-duckdb

**Files:**
- Create: `spikes/05-polyglot/dbt/dbt_project.yml`
- Create: `spikes/05-polyglot/dbt/profiles.yml`
- Create: `spikes/05-polyglot/dbt/macros/tsql.sql`
- Create: `spikes/05-polyglot/dbt/models/sources.yml`
- Create: `spikes/05-polyglot/dbt/models/session/stg_sales_session.sql`
- Create: `spikes/05-polyglot/dbt/models/session/sales_by_day_session.sql`
- Create: `spikes/05-polyglot/dbt/models/wrapped/stg_sales_wrapped.sql`
- Create: `spikes/05-polyglot/dbt/models/wrapped/sales_by_day_wrapped.sql`

Two ways to run T-SQL model bodies on DuckDB are tested:

- **session**: the connection's input dialect is set to T-SQL, and model files hold plain T-SQL. This is the least intrusive for an existing project, but dbt-duckdb's own DDL then also has to parse as T-SQL.
- **wrapped**: the connection stays in DuckDB dialect, and each model wraps its T-SQL in a macro that calls `polyglot_query`. This needs a line added to every model.

- [ ] **Step 1: Install dbt-duckdb with DuckDB pinned to 2.0.1**

```bash
source spikes/env.sh
mkdir -p spikes/05-polyglot/dbt && cd spikes/05-polyglot/dbt
uv venv .venv
uv pip install --python .venv/bin/python dbt-duckdb "duckdb==2.0.1"
.venv/bin/python -c "import duckdb; print(duckdb.__version__)"
.venv/bin/dbt --version
cd "$REPO_ROOT"
```

Expected: `2.0.1`, then dbt's version block listing the duckdb plugin. If `uv pip install` cannot resolve because dbt-duckdb caps DuckDB below 2.0.1, record the resolver's message. Then the dbt half of this spike is **doesn't work (yet)**: skip to Step 8 and say so. polyglot only loads into 2.0.1, so there is no older version to fall back to.

- [ ] **Step 2: Create the project files**

`spikes/05-polyglot/dbt/dbt_project.yml`
```yaml
name: wh_spike
version: "1.0"
config-version: 2
profile: wh_spike
model-paths: ["models"]
macro-paths: ["macros"]
models:
  wh_spike:
    +materialized: table
```

`spikes/05-polyglot/dbt/profiles.yml`
```yaml
wh_spike:
  target: wrapped
  outputs:
    wrapped:
      type: duckdb
      path: "{{ env_var('WH_DB') }}"
      schema: dbt_wrapped
      threads: 1
      extensions:
        - name: polyglot
          repo: community
    session:
      type: duckdb
      path: "{{ env_var('WH_DB') }}"
      schema: dbt_session
      threads: 1
      extensions:
        - name: polyglot
          repo: community
      settings:
        allow_parser_override_extension: strict
        polyglot_input_dialect: tsql
```

`spikes/05-polyglot/dbt/macros/tsql.sql`
```sql
{% macro tsql() %}
select * from polyglot_query('{{ caller() | replace("'", "''") }}', 'tsql')
{% endmacro %}
```

`spikes/05-polyglot/dbt/models/sources.yml`
```yaml
version: 2
sources:
  - name: mirror
    schema: mirror
    tables:
      - name: fact_sales
      - name: dim_date
```

`spikes/05-polyglot/dbt/models/session/stg_sales_session.sql`
```sql
SELECT TOP 1000
       [sale_id],
       CAST(sold_at AS date) AS sale_date,
       ISNULL([discount], 0) AS discount,
       [net_amount]
FROM {{ source('mirror', 'fact_sales') }}
ORDER BY [sale_id]
```

`spikes/05-polyglot/dbt/models/session/sales_by_day_session.sql`
```sql
SELECT sale_date,
       COUNT(*) AS n,
       SUM(IIF(discount > 0, 1, 0)) AS discounted,
       SUM(net_amount) AS revenue
FROM {{ ref('stg_sales_session') }}
GROUP BY sale_date
```

`spikes/05-polyglot/dbt/models/wrapped/stg_sales_wrapped.sql`
```sql
{% call tsql() %}
SELECT TOP 1000
       [sale_id],
       CAST(sold_at AS date) AS sale_date,
       ISNULL([discount], 0) AS discount,
       [net_amount]
FROM {{ source('mirror', 'fact_sales') }}
ORDER BY [sale_id]
{% endcall %}
```

`spikes/05-polyglot/dbt/models/wrapped/sales_by_day_wrapped.sql`
```sql
{% call tsql() %}
SELECT sale_date,
       COUNT(*) AS n,
       SUM(IIF(discount > 0, 1, 0)) AS discounted,
       SUM(net_amount) AS revenue
FROM {{ ref('stg_sales_wrapped') }}
GROUP BY sale_date
{% endcall %}
```

- [ ] **Step 3: Check dbt can connect**

```bash
cd spikes/05-polyglot/dbt
.venv/bin/dbt debug --profiles-dir . --target wrapped 2>&1 | tail -15
```

Expected: `All checks passed!`. Stay in this directory for Steps 4 to 6.

- [ ] **Step 4: Run the wrapped models**

```bash
.venv/bin/dbt run --profiles-dir . --target wrapped --select path:models/wrapped 2>&1 | tee ../out/dbt_wrapped.log
```

Expected: two models, `PASS=2`. On failure, open `target/run/wh_spike/models/wrapped/stg_sales_wrapped.sql` to see the exact statement dbt sent and quote the error. Things that could go wrong and are worth naming if they do: how `{{ source() }}` renders its three-part quoted name inside a T-SQL string, and quote escaping in the macro.

- [ ] **Step 5: Run the session models**

```bash
.venv/bin/dbt run --profiles-dir . --target session --select path:models/session 2>&1 | tee ../out/dbt_session.log
```

There is no single expected outcome; this is the open question from the design. Record which of these happened:
- It passes: dbt-duckdb's wrapper DDL parses under the T-SQL dialect.
- It fails applying the settings (for example the setting must be `SET SESSION` and dbt-duckdb issues a plain `SET`).
- It fails on dbt-duckdb's own statements (schema creation, `create table ... as`, the rename-and-swap, catalog queries).

Quote the first failing statement from `logs/dbt.log`.

- [ ] **Step 6: Compare what the two approaches built**

```bash
cd "$REPO_ROOT"
ddb "$WH_DB" -c "
SELECT table_schema, table_name FROM information_schema.tables WHERE table_schema LIKE 'dbt_%' ORDER BY 1, 2;
SELECT count(*) AS n, sum(revenue) AS revenue FROM dbt_wrapped.sales_by_day_wrapped;"
mssql_q -d wh_spike -Q "SET NOCOUNT ON; WITH s AS (SELECT TOP 1000 sale_id, CAST(sold_at AS date) AS sale_date, ISNULL(discount,0) AS discount, net_amount FROM dbo.fact_sales ORDER BY sale_id) SELECT COUNT(*) AS n, SUM(revenue) AS revenue FROM (SELECT sale_date, SUM(net_amount) AS revenue FROM s GROUP BY sale_date) x"
```

Expected: the DuckDB and SQL Server results agree on `n` and `revenue`. If the session target built its tables too, run the same count and sum on `dbt_session.sales_by_day_session`.

- [ ] **Step 7: Drop the dbt schemas**

```bash
ddb "$WH_DB" -c "DROP SCHEMA IF EXISTS dbt_wrapped CASCADE; DROP SCHEMA IF EXISTS dbt_session CASCADE;"
```

- [ ] **Step 8: Commit**

```bash
git add spikes/05-polyglot/dbt
git status --short spikes/05-polyglot/dbt
git commit -m "Spike 5: T-SQL dbt models on DuckDB, session and wrapped approaches"
```

Before committing, confirm from `git status` that `.venv/`, `target/`, and `logs/` are not staged.

---

### Task 9: Spike 5c, T-SQL out, and the polyglot verdict

**Files:**
- Create: `spikes/05-polyglot/tsql_out.sh`
- Create: `spikes/05-polyglot/README.md`

This takes the SQL Malloy generated in Task 6, translates it to T-SQL, runs it in SQL Server against the original tables, and compares the result with the mart computed in DuckDB. If it works, a metric defined once could run in SQL Server with no data leaving it.

If Task 6 produced no generated SQL, use the hand-written query instead: put the `SELECT` from `marts.check_by_month_category` in `spikes/04-malloy-metrics/out/by_month_category.duckdb.sql` and note the substitution in the README.

- [ ] **Step 1: Create `spikes/05-polyglot/tsql_out.sh`**

```bash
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
```

- [ ] **Step 2: Run it**

```bash
chmod +x spikes/05-polyglot/tsql_out.sh
spikes/05-polyglot/tsql_out.sh 2>&1 | tee spikes/05-polyglot/out/tsql_out.log
```

Expected if it works: `mssql_rows` = `duck_rows` = 288, `only_mssql` = 0, `only_duck` = 0.

Record which stage fails if it does not:
- **Translation**: `polyglot_transpile` errors or returns text that is not T-SQL.
- **Execution**: SQL Server rejects the translated text. Quote the SQL Server error and the offending fragment. Likely suspects are DuckDB-specific functions and `GROUP BY ALL` or positional `GROUP BY`.
- **Results**: it runs but values differ. A difference only in `avg_unit_price` at the fourth decimal place is a decimal-scale difference and counts as a caveat rather than a failure; say which side is more precise.

If the translated SQL needs small manual edits to run, make them in a copy named `out/by_month_category.tsql.fixed.sql`, run the comparison against that, and list each edit in the README. The number and kind of edits is the finding.

- [ ] **Step 3: Time the pushed-down version against the round trip**

```bash
tsql="$(cat spikes/05-polyglot/out/by_month_category.tsql.sql)"
time ddb_ms "$WH_DB" -c "SELECT count(*) FROM mssql_scan('ms', \$tsql\$${tsql}\$tsql\$);"
```

Compare with the round-trip cost for the same metric, which is the full read of `fact_sales` from Task 3 plus the Malloy query time from Task 6. Put both in the README.

- [ ] **Step 4: Write `spikes/05-polyglot/README.md`**

```markdown
# 05 Polyglot, both directions

Setup: `polyglot` extension version ____ on DuckDB v2.0.1.

## T-SQL in

**Question.** Can existing T-SQL dbt models run against a local DuckDB mirror?

| Query | Feature | Result | Notes |
|---|---|---|---|
| q01 | TOP, [brackets] | | |
| q02 | ISNULL, IIF | | |
| q03 | DATEFROMPARTS, EOMONTH, DATEDIFF | | |
| q04 | LEN, CHARINDEX, LEFT, + concat, CONVERT | | |
| q05 | CONVERT style 23, CAST to date, DATEADD | | |
| q06 | CROSS APPLY | | |
| q07 | STRING_AGG WITHIN GROUP | | |
| q08 | CTE, window frame | | |
| q09 | integer division, %, TRY_CAST | | |
| q10 | DECLARE @variable | | |

Result is one of: same, different values, different types, translation failed.

Session dialect: `CREATE TABLE AS` under T-SQL ____; `SELECT INTO` under T-SQL ____.

### Through dbt-duckdb

| Approach | Result | Notes |
|---|---|---|
| dbt-duckdb installs with duckdb 2.0.1 | | |
| wrapped (macro around each model) | | |
| session (dialect set in profile) | | |

First failing statement, if any:

## T-SQL out

**Question.** Can a metric defined once run in SQL Server directly?

| Stage | Result |
|---|---|
| Translate Malloy's DuckDB SQL to T-SQL | |
| SQL Server executes it unedited | |
| Results match the DuckDB mart | |
| Manual edits needed | |

| Path | Seconds |
|---|---|
| Pushed down: translated SQL runs in SQL Server | |
| Round trip: read fact into DuckDB + Malloy query | |

## Syntax differences from the plan

## Verdict

T-SQL in: **works | works with caveats | doesn't work**

T-SQL out: **works | works with caveats | doesn't work**
```

- [ ] **Step 5: Commit**

```bash
git add spikes/05-polyglot/tsql_out.sh spikes/05-polyglot/README.md
git commit -m "Spike 5: T-SQL out and polyglot verdicts"
```

---

### Task 10: Findings summary

**Files:**
- Create: `docs/plans/2026-12-12-feasibility-findings.md`

- [ ] **Step 1: Gather the verdicts**

```bash
grep -n -A3 "^## Verdict" spikes/*/README.md
```

Expected: a verdict from spikes 00 (extension install table), 01, 02, 04, and 05. Spike 03 is pending until the runbook is run at work.

- [ ] **Step 2: Write `docs/plans/2026-12-12-feasibility-findings.md`**

Fill every cell from the spike READMEs. Use the exact verdict words. Keep each "what it means" to one or two sentences about the tool's scope.

```markdown
# Feasibility findings

Date: (date the spikes finished)

Environment: DuckDB v2.0.1, linux_amd64, SQL Server 2019 and Oracle Free in Docker on the same host.

## Summary

| # | Capability | Verdict | Key number or caveat | What it means for the tool |
|---|---|---|---|---|
| 1 | Bulk write DuckDB -> SQL Server | | best route ____ rows/sec; bcp reference ____ | |
| 1 | Read SQL Server -> DuckDB | | ____ rows/sec; pushdown ____ | |
| 2 | Read Oracle | | ____ rows/sec; pushdown ____ | |
| 2 | Oracle -> SQL Server copy-through | | ____ rows/sec | |
| 3 | SSAS via xmla | pending | runbook at `spikes/03-ssas-xmla/RUNBOOK.md` | |
| 4 | Malloy semantic layer over the mirror | | loads into DuckDB ____ | |
| 5 | T-SQL in (queries) | | ____ of 10 same | |
| 5 | T-SQL in (dbt-duckdb) | | wrapped ____; session ____ | |
| 5 | T-SQL out (metric pushed to SQL Server) | | ____ manual edits | |

## Version constraints

Which DuckDB version each extension loaded into, and whether all of them can load into one process. If Malloy and polyglot need different DuckDB versions, say what that forces: two binaries, or waiting for one extension to catch up.

## What the tool can be

Three short paragraphs, in this order:

1. **Linked-server replacement.** Whether Oracle and Excel-style sources can land in SQL Server through DuckDB at acceptable speed with correct types, and whether the Go tool needs its own bulk loader.
2. **Semantic layer.** Whether the round trip (mirror out, Malloy, marts back) works, and whether T-SQL out makes the round trip avoidable.
3. **Local dbt dev.** Whether existing T-SQL models can run on a DuckDB mirror, by which approach, and with what gaps.

## Open questions

- SSAS result (spike 3).
- Anything a spike could not settle, each with the next thing to try.

## Recommended next step

One paragraph naming the first capability to build in Go, chosen from what works.
```

- [ ] **Step 3: Check that nothing sensitive was committed**

```bash
source spikes/env.sh
git grep -n -F -- "$MSSQL_SA_PASSWORD" && echo "PASSWORD FOUND" || echo "clean: mssql"
git grep -n -F -- "$ORACLE_PWD" && echo "PASSWORD FOUND" || echo "clean: oracle"
git status --short
```

Expected: `clean: mssql`, `clean: oracle`, and nothing from `bin/`, `data/`, `out/`, `.venv/`, `target/`, or `logs/` in the status output. If a password is found, stop and report it; do not commit.

- [ ] **Step 4: Commit**

```bash
git add docs/plans/2026-12-12-feasibility-findings.md
git commit -m "Add feasibility findings summary"
```

---

## Cleanup (optional, after the findings are accepted)

The spikes leave a `wh_spike` database in SQL Server, a `wh_spike` user in Oracle, and about 1 GB under `data/`. To remove them:

```bash
source spikes/env.sh
mssql_q -Q "ALTER DATABASE wh_spike SET SINGLE_USER WITH ROLLBACK IMMEDIATE; DROP DATABASE wh_spike;"
echo "DROP USER wh_spike CASCADE;" | ora_q
rm -rf data/
```

Ask before running this; the data is useful if a spike needs repeating.
