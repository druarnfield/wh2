SELECT DATEFROMPARTS(YEAR(sold_at), MONTH(sold_at), 1) AS month_start,
       EOMONTH(sold_at) AS month_end,
       DATEDIFF(day, '2023-01-01', MAX(sold_at)) AS days_in,
       COUNT(*) AS n
FROM dbo.fact_sales
GROUP BY DATEFROMPARTS(YEAR(sold_at), MONTH(sold_at), 1), EOMONTH(sold_at)
