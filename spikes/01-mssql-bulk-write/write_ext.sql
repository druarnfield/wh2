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
