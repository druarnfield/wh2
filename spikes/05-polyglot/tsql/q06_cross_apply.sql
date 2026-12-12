SELECT c.customer_key, t.sale_id, t.net_amount
FROM (SELECT TOP 5 customer_key FROM dbo.dim_customer ORDER BY customer_key) c
CROSS APPLY (
  SELECT TOP 2 sale_id, net_amount
  FROM dbo.fact_sales f
  WHERE f.customer_key = c.customer_key
  ORDER BY net_amount DESC, sale_id
) t
