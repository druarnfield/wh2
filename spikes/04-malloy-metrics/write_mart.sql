-- Write one Malloy-computed mart back to SQL Server and show what arrived.
.timer on
DROP TABLE IF EXISTS ms.dbo.mart_by_month_category;
CREATE TABLE ms.dbo.mart_by_month_category AS SELECT * FROM marts.by_month_category;
.timer off
SELECT 'duckdb' AS side, count(*) AS n, round(sum(revenue), 2) AS revenue FROM marts.by_month_category
UNION ALL
SELECT 'sqlserver', count(*), round(sum(revenue), 2) FROM ms.dbo.mart_by_month_category;
DESCRIBE ms.dbo.mart_by_month_category;
