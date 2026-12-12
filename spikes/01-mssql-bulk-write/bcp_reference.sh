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

# bcp has no password environment variable, so -P puts the password on bcp's command line
# inside the container for the length of the load. Acceptable for a local throwaway dev server only.
echo "== bcp in"
time docker exec mssql sh -c \
  '/opt/mssql-tools18/bin/bcp dbo.fact_sales_bcp in /tmp/fact_sales.csv -S localhost -d wh_spike -U sa -P "$MSSQL_SA_PASSWORD" -u -c -t "|" -b 100000 -h TABLOCK' | tail -4

echo "== clean up"
docker exec -u root mssql rm -f /tmp/fact_sales.csv
rm -f "$CSV"
