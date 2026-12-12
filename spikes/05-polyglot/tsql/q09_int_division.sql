SELECT TOP 10 sale_id,
       quantity / 5 AS int_div,
       quantity % 5 AS modulo,
       TRY_CAST('abc' AS int) AS bad_cast
FROM dbo.fact_sales
ORDER BY sale_id
