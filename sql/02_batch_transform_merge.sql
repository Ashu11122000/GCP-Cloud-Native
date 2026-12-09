-- Step 1: Route invalid or malformed batch rows to raw.error_records
INSERT INTO `bigquery-practice-lab.raw.error_records` (
  error_id,
  pipeline_stage,
  error_reason,
  raw_payload,
  failed_at
)
SELECT
  GENERATE_UUID() AS error_id,
  'BATCH_ELT' AS pipeline_stage,
  CASE
    WHEN orderId IS NULL OR TRIM(orderId) = '' THEN 'Missing orderId'
    WHEN custEmail IS NULL OR custEmail NOT LIKE '%@%.%' THEN CONCAT('Invalid email: ', COALESCE(custEmail, 'NULL'))
    WHEN quantity <= 0 OR unitPrice <= 0 THEN 'Non-positive quantity or unitPrice'
    WHEN SAFE.PARSE_TIMESTAMP('%Y-%m-%dT%H:%M:%E*S%Ez', orderTs) IS NULL THEN CONCAT('Invalid timestamp: ', COALESCE(orderTs, 'NULL'))
    ELSE 'Validation failure'
  END AS error_reason,
  TO_JSON_STRING(t) AS raw_payload,
  CURRENT_TIMESTAMP() AS failed_at
FROM `bigquery-practice-lab.raw.orders_batch_staging` AS t
WHERE
  orderId IS NULL
  OR TRIM(orderId) = ''
  OR custEmail IS NULL
  OR custEmail NOT LIKE '%@%.%'
  OR quantity <= 0
  OR unitPrice <= 0
  OR SAFE.PARSE_TIMESTAMP('%Y-%m-%dT%H:%M:%E*S%Ez', orderTs) IS NULL;

-- Step 2: Deduplicate valid batch rows and idempotently MERGE into processed.orders
MERGE `bigquery-practice-lab.processed.orders` AS target
USING (
  SELECT
    TRIM(orderId) AS order_id,
    LOWER(TRIM(custEmail)) AS customer_email,
    UPPER(TRIM(region)) AS region,
    TRIM(productName) AS product_name,
    quantity,
    unitPrice AS unit_price,
    ROUND(quantity * unitPrice, 2) AS total_amount,
    IF(ROUND(quantity * unitPrice, 2) >= 100.0, 'HIGH', 'STANDARD') AS order_tier,
    SAFE.PARSE_TIMESTAMP('%Y-%m-%dT%H:%M:%E*S%Ez', orderTs) AS order_timestamp,
    DATE(SAFE.PARSE_TIMESTAMP('%Y-%m-%dT%H:%M:%E*S%Ez', orderTs)) AS order_date,
    CONCAT('BATCH_', UPPER(TRIM(sourceFormat))) AS ingestion_mode,
    FALSE AS is_late_arrival,
    CURRENT_TIMESTAMP() AS ingested_at
  FROM `bigquery-practice-lab.raw.orders_batch_staging`
  WHERE
    orderId IS NOT NULL
    AND TRIM(orderId) != ''
    AND custEmail IS NOT NULL
    AND custEmail LIKE '%@%.%'
    AND quantity > 0
    AND unitPrice > 0
    AND SAFE.PARSE_TIMESTAMP('%Y-%m-%dT%H:%M:%E*S%Ez', orderTs) IS NOT NULL
  QUALIFY ROW_NUMBER() OVER (PARTITION BY TRIM(orderId) ORDER BY orderTs DESC) = 1
) AS source
ON target.order_id = source.order_id
WHEN MATCHED THEN
  UPDATE SET
    target.total_amount = source.total_amount,
    target.order_tier = source.order_tier,
    target.ingested_at = source.ingested_at
WHEN NOT MATCHED THEN
  INSERT (
    order_id,
    customer_email,
    region,
    product_name,
    quantity,
    unit_price,
    total_amount,
    order_tier,
    order_timestamp,
    order_date,
    ingestion_mode,
    is_late_arrival,
    ingested_at
  )
  VALUES (
    source.order_id,
    source.customer_email,
    source.region,
    source.product_name,
    source.quantity,
    source.unit_price,
    source.total_amount,
    source.order_tier,
    source.order_timestamp,
    source.order_date,
    source.ingestion_mode,
    source.is_late_arrival,
    source.ingested_at
  );
