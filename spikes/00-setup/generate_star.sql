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
