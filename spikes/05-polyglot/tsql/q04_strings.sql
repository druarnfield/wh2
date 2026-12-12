SELECT TOP 20 customer_key,
       LEN(customer_name) AS name_len,
       CHARINDEX(' ', customer_name) AS first_space,
       LEFT(customer_name, 3) + '-' + CONVERT(varchar(10), customer_key) AS tag
FROM dbo.dim_customer
ORDER BY customer_key
