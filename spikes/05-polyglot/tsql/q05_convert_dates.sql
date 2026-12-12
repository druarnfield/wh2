SELECT TOP 20 sale_id,
       CONVERT(varchar(10), sold_at, 23) AS iso_date,
       CAST(sold_at AS date) AS d,
       DATEADD(month, 1, sold_at) AS plus_month
FROM dbo.fact_sales
ORDER BY sale_id
