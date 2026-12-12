SELECT region,
       STRING_AGG(store_name, ',') WITHIN GROUP (ORDER BY store_name) AS stores
FROM dbo.dim_store
WHERE store_key <= 20
GROUP BY region
