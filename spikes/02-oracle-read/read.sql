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
