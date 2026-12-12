DECLARE @from date = '2025-01-01';
SELECT COUNT(*) AS n FROM dbo.fact_sales WHERE sold_at >= @from
