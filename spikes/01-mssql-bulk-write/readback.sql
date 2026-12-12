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
