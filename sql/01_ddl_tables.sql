-- Raw Batch Staging Table (loaded from Parquet and Avro files in GCS)
CREATE TABLE IF NOT EXISTS `bigquery-practice-lab.raw.orders_batch_staging` (
  orderId STRING,
  custEmail STRING,
  region STRING,
  productName STRING,
  quantity INT64,
  unitPrice FLOAT64,
  orderTs STRING,
  sourceFormat STRING
);

-- Raw Streaming Staging Table (populated by Dataflow streaming pipeline)
CREATE TABLE IF NOT EXISTS `bigquery-practice-lab.raw.orders_stream_staging` (
  order_id STRING,
  customer_email STRING,
  region STRING,
  product_name STRING,
  quantity INT64,
  unit_price FLOAT64,
  total_amount FLOAT64,
  order_tier STRING,
  order_timestamp TIMESTAMP,
  order_date DATE,
  ingestion_mode STRING,
  is_late_arrival BOOL,
  ingested_at TIMESTAMP
);

-- Dead-Letter Error Table (captures invalid records from both Batch & Streaming)
CREATE TABLE IF NOT EXISTS `bigquery-practice-lab.raw.error_records` (
  error_id STRING,
  pipeline_stage STRING,
  error_reason STRING,
  raw_payload STRING,
  failed_at TIMESTAMP
);

-- Processed Curated Table (Medallion Silver Layer: Partitioned & Clustered)
CREATE TABLE IF NOT EXISTS `bigquery-practice-lab.processed.orders` (
  order_id STRING NOT NULL,
  customer_email STRING,
  region STRING,
  product_name STRING,
  quantity INT64,
  unit_price FLOAT64,
  total_amount FLOAT64,
  order_tier STRING,
  order_timestamp TIMESTAMP,
  order_date DATE,
  ingestion_mode STRING,
  is_late_arrival BOOL,
  ingested_at TIMESTAMP
)
PARTITION BY order_date
CLUSTER BY region, ingestion_mode;
