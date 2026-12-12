.timer on
CREATE SCHEMA IF NOT EXISTS marts;

-- Grain 1: month x category, from the model.
CREATE OR REPLACE TABLE marts.by_month_category AS
SELECT * FROM %{ sales -> by_month_category }%;

-- Grain 2: region x segment, from the same model, no joins restated.
CREATE OR REPLACE TABLE marts.by_region_segment AS
SELECT * FROM %{ sales -> by_region_segment }%;

-- Grain 3: an ad hoc query that was never declared as a view.
SELECT * FROM %{ sales -> { group_by: dates.`year`, stores.region; aggregate: revenue, avg_unit_price } }%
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
