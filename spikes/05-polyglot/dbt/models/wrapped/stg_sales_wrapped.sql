{% call tsql() %}
SELECT TOP 1000
       [sale_id],
       CAST(sold_at AS date) AS sale_date,
       ISNULL([discount], 0) AS discount,
       [net_amount]
FROM {{ source('mirror', 'fact_sales') }}
ORDER BY [sale_id]
{% endcall %}
