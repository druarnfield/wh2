SELECT TOP 10 [sale_id], [net_amount]
FROM dbo.fact_sales
ORDER BY [net_amount] DESC, [sale_id]
