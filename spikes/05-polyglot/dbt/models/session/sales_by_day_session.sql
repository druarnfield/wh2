SELECT sale_date,
       COUNT(*) AS n,
       SUM(IIF(discount > 0, 1, 0)) AS discounted,
       SUM(net_amount) AS revenue
FROM {{ ref('stg_sales_session') }}
GROUP BY sale_date
