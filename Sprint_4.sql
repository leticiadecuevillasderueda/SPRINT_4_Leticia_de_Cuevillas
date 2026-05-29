-- NIVIEL 1
-- Ejercicio 1
SELECT *
FROM `sprint3-analytics-leticia.sprint3_silver.transactions_clean` t
JOIN `sprint3-analytics-leticia.sprint3_silver.companies_clean` c
  ON t.business_id = c.business_id
WHERE c.country = 'Germany' 
  AND DATE(t.timestamp) = '2022-03-12' 
  AND declined = 0;

-- Ejercicio 2
-- Creación nueva tabla con fechas actuales. Capa Silver
CREATE OR REPLACE TABLE `sprint3-analytics-leticia.sprint3_silver.transactions_recent` AS
  SELECT * EXCEPT (timestamp), 
  TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL CAST(RAND()* 50 AS INT64)DAY) AS fechas_actuales 
	-- Dejo que el tipo de dato sea timestamp en la tabla origen para que se vean los datos puros por si mas adelante hay que utilizarlos
  FROM `sprint3-analytics-leticia.sprint3_silver.transactions_clean`;

-- Creación tabla particionada y agrupada. Capa Gold
CREATE OR REPLACE TABLE `sprint3-analytics-leticia.sprint3_gold.fact_transactions_optimized`
  PARTITION BY DATE(fechas_actuales) 
  CLUSTER BY business_id 
  OPTIONS (
  partition_expiration_days = 60,
  require_partition_filter  = TRUE
  ) AS 
  SELECT * 
  FROM `sprint3-analytics-leticia.sprint3_silver.transactions_recent`;

-- Ejercicio 3
-- Colnsulta tabla transactions_recent
SELECT *
FROM `sprint3-analytics-leticia.sprint3_silver.transactions_recent`
WHERE fechas_actuales >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 30 DAY); 

-- Consulta tabla fact_transactions_optimazed
SELECT *
FROM `sprint3-analytics-leticia.sprint3_gold.fact_transactions_optimized`
WHERE fechas_actuales >= TIMESTAMP_SUB(CURRENT_TIMESTAMP(), INTERVAL 30 DAY);

-- Ejercicio 4 
CREATE OR REPLACE MATERIALIZED VIEW `sprint3-analytics-leticia.sprint3_gold.mv_daily_sales`
PARTITION BY DATE(fecha) 
OPTIONS (
    enable_refresh = TRUE, -- Se actualiza automaticamente  
    refresh_interval_minutes = 1440 -- Se actualizara cada dia. 
) AS 
SELECT  
  fechas_actuales AS fecha,
  COUNT(transaction_id) AS operaciones_dia,
  SUM(amount) AS ventas_totales_dia,
  AVG(amount) AS media_ventas_dia,
  MAX(amount) AS venta_max_dia,
  MIN(amount) AS venta_min_dia
FROM `sprint3-analytics-leticia.sprint3_gold.fact_transactions_optimized`
WHERE declined = 0
GROUP BY fecha; 
-- Si la vista esta particionada, la tabla de origen tambien. 
-- Si esta tiene obligatoriedad de poner filtro para la particion, hace que la vista tambien lo tenga. Herencia.

-- Consulta de la vista
SELECT *
FROM `sprint3-analytics-leticia.sprint3_gold.mv_daily_sales`
WHERE DATE(fecha) <= CURRENT_DATE(); -- Para ver todas las transacciones, en un periodo de tiempo o de un dia especifico.
-- NIVEL 2

-- Ejercicio 1
WITH VIP_Stats AS (
  SELECT user_id, 
    ROUND(SUM(amount),2) AS gasto_total,
    COUNT(business_id) AS transacciones_totales,
    ROUND(AVG(amount), 2) AS tiket_medio,
    MAX(amount) AS compra_maxima
    FROM `sprint3-analytics-leticia.sprint3_gold.fact_transactions_optimized`
    WHERE declined = 0 
      AND fechas_actuales <= CURRENT_TIMESTAMP()
    GROUP BY user_id
    HAVING gasto_total > 500
)
SELECT u.user_id,
  CONCAT(u.name, ' ', u.surname) AS nombre_completo,
  u.email,
  v.transacciones_totales,
  v.tiket_medio,
  v.compra_maxima,
  v.gasto_total
FROM `sprint3-analytics-leticia.sprint3_silver.users_combined` AS u
JOIN VIP_Stats AS v
  ON u.user_id = v.user_id
ORDER BY v.gasto_total DESC;

--Ejercicio 2.
WITH comparacion AS (
  SELECT 
  DATE(fecha) AS fecha,
  ROUND(ventas_totales_dia, 2) AS ventas_totales_dia,
  ROUND(LAG(ventas_totales_dia) OVER (ORDER BY fecha ASC),2) AS ventas_dia_anterior
  FROM `sprint3-analytics-leticia.sprint3_gold.mv_daily_sales`
  WHERE fecha <= CURRENT_TIMESTAMP()
) -- Creo CTE para que se pueda realizar la funcion ventana sobre los datos agrupados
SELECT 
  fecha,
  ventas_totales_dia, 
  ventas_dia_anterior,
  ROUND(((ventas_totales_dia - ventas_dia_anterior)/ventas_dia_anterior)*100, 2) AS diff_porcentual
FROM comparacion 
ORDER BY fecha DESC;

-- Ejercicio 3
SELECT 
    DATE(fecha) AS fecha,
    ROUND(ventas_totales_dia, 2) AS ventas_totales_dia,
    ROUND(SUM(ventas_totales_dia) 
        OVER (PARTITION BY EXTRACT (YEAR FROM fecha) 
        ORDER BY fecha ASC ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW), 2) AS ventas_acumuladas 
FROM `sprint3-analytics-leticia.sprint3_gold.mv_daily_sales`
WHERE fecha <= CURRENT_TIMESTAMP()
ORDER BY fecha DESC;

-- Ejercicio 4. 
-- Para optimizar la busqueda de la query soliicitada creo una nueva tabla de transacciones donde el valor de la agrupacion (cluster)
-- sea declined (para que solo tome el grupo de transacciones realizadas y no lea el resto). 
-- No particiono la tabla pues pide las tres primeras compras del cliente y estas han podido ejecutarse en rangos de tiempo diversos.

CREATE OR REPLACE TABLE `sprint3-analytics-leticia.sprint3_gold.transactions_optimized_by_user`
CLUSTER BY declined AS-- nuevo campo por el que se filtra la tabla  
SELECT * 
FROM `sprint3-analytics-leticia.sprint3_silver.transactions_recent`;

-- consulta solicitada:
WITH ranking AS (
  SELECT 
  tu.user_id,
  tu.amount,
  DATE(tu.fechas_actuales) AS fecha
  FROM `sprint3-analytics-leticia.sprint3_gold.transactions_optimized_by_user` AS tu
  WHERE tu.declined = 0
  QUALIFY ROW_NUMBER() OVER (PARTITION BY tu.user_id ORDER BY tu.fechas_actuales ASC) <= 3  
),-- cte para extraer la informacion de las 3 primeras compras realizadas por cada usuario.
tercera_compra AS (
  SELECT *
  FROM ranking AS r
  QUALIFY ROW_NUMBER() OVER (PARTITION BY r.user_id ORDER BY r.fecha ASC) = 3
) -- CTE para extraer solo la informacion de la 3ª compra
SELECT r.user_id,
CONCAT(uc.name, ' ', uc.surname) AS nombre_completo,
uc.email,
tc.fecha AS fecha_tcra_compra,
tc.amount AS import_tcra_compra,
ROUND(AVG(r.amount),2) AS avg_3ventas
FROM ranking AS r
JOIN tercera_compra AS tc
  ON r.user_id = tc.user_id
JOIN `sprint3-analytics-leticia.sprint3_silver.users_combined` AS uc
  ON r.user_id = uc.user_id
GROUP BY 
  user_id,
  nombre_completo,
  email,
  fecha_tcra_compra,
  import_tcra_compra;

-- NIVEL 3
-- Ejercicio 1. Desanidamiento y aplanamiento de datos
CREATE OR REPLACE TABLE `sprint3-analytics-leticia.sprint3_gold.dim_transactions_flat` 
CLUSTER BY product_id -- Agrupo tabla por product_id porque me da la impresión de que puede tener mas utilidad que nada.
AS
SELECT 
  tr.transaction_id,
  tr.fechas_actuales AS timestamp,
  tr.amount AS total_ticket_global,
  CAST(product_id AS INT64) AS product_id, -- Confirmo que el tipo de dato resultante de aplanar el array sea un int. 
  pr.name AS product_name,
  pr.price AS product_price 
FROM `sprint3-analytics-leticia.sprint3_gold.transactions_optimized_by_user` AS tr -- Aprovecho agrupacion tabla para que solo lea tra.cobradas.
CROSS JOIN UNNEST (tr.product_ids) AS product_id
JOIN `sprint3-analytics-leticia.sprint3_silver.products_clean` AS pr
ON CAST(product_id AS INT64) = pr.product_id
WHERE declined = 0;

-- Ejercicio 2.
SELECT 
  product_id,
  product_name, 
  COUNT(product_id) AS total_productos
FROM `sprint3-analytics-leticia.sprint3_gold.dim_transactions_flat`
GROUP BY 
  product_id,
  product_name
ORDER BY total_productos DESC 
LIMIT 5;

-- Ejercicio 3
-- Creacion de la UDF:
CREATE OR REPLACE FUNCTION `sprint3-analytics-leticia.sprint3_gold.calculate_tax`(product_price FLOAT64, tax FLOAT64)
RETURNS FLOAT64
OPTIONS (description = 'Calcula precio producto con iva, se escoge tipo de iva en el calculo')
AS (product_price * (1 + tax));

-- Reescritura tabla ejercicio 1
CREATE OR REPLACE TABLE `sprint3-analytics-leticia.sprint3_gold.dim_transactions_flat` 
CLUSTER BY product_id
AS
SELECT 
    tr.transaction_id,
    tr.fechas_actuales AS timestamp,
    tr.amount AS total_ticket_global,
    CAST(product_id AS INT64) AS product_id, 
    pr.name AS product_name,
    pr.price AS product_price,
    ROUND(`sprint3-analytics-leticia.sprint3_gold.calculate_tax` (pr.price, 0.21),2) AS product_price_tax_inc 
FROM `sprint3-analytics-leticia.sprint3_gold.transactions_optimized_by_user` AS tr 
CROSS JOIN UNNEST (tr.product_ids) AS product_id
JOIN `sprint3-analytics-leticia.sprint3_silver.products_clean` AS pr
    ON CAST(product_id AS INT64) = pr.product_id
WHERE declined = 0;

