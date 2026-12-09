-- Deduplicate streaming staging records and idempotently MERGE into processed.orders
MERGE `bigquery-practice-lab.processed.orders` AS target
USING (
  SELECT *
  FROM `bigquery-practice-lab.raw.orders_stream_staging`
  QUALIFY ROW_NUMBER() OVER (PARTITION BY order_id ORDER BY ingested_at DESC) = 1
) AS source
ON target.order_id = source.order_id
WHEN MATCHED THEN
  UPDATE SET
    target.is_late_arrival = source.is_late_arrival,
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
