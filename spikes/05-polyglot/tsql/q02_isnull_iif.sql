SELECT c.segment,
       SUM(IIF(f.quantity > 6, 1, 0)) AS big_lines,
       ISNULL(MAX(f.discount), 0) AS max_discount
FROM dbo.fact_sales f
JOIN dbo.dim_customer c ON c.customer_key = f.customer_key
GROUP BY c.segment
