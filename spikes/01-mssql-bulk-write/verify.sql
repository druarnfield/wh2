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
