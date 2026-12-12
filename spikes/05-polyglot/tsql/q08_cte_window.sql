WITH m AS (
  SELECT d.year_month, SUM(f.net_amount) AS revenue
  FROM dbo.fact_sales f
  JOIN dbo.dim_date d ON d.date_key = f.date_key
  GROUP BY d.year_month
)
SELECT year_month, revenue,
       SUM(revenue) OVER (ORDER BY year_month ROWS UNBOUNDED PRECEDING) AS running
FROM m
