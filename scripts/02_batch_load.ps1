$PROJECT_ID = "bigquery-practice-lab"
$BUCKET_NAME = "$PROJECT_ID-data-lake"

# Refresh synthetic timestamps before batch upload
python src/generate_data.py

# Upload both Parquet and Avro files to GCS
gcloud storage cp data/orders_batch.parquet "gs://$BUCKET_NAME/batch/parquet/orders_batch.parquet"
gcloud storage cp data/orders_batch.avro "gs://$BUCKET_NAME/batch/avro/orders_batch.avro"

# Load Parquet and Avro into BigQuery raw.orders_batch_staging
bq load --source_format=PARQUET "${PROJECT_ID}:raw.orders_batch_staging" "gs://$BUCKET_NAME/batch/parquet/orders_batch.parquet"
bq load --source_format=AVRO "${PROJECT_ID}:raw.orders_batch_staging" "gs://$BUCKET_NAME/batch/avro/orders_batch.avro"

# Run batch validation, dead-letter routing, and idempotent MERGE into processed.orders
Get-Content sql/02_batch_transform_merge.sql -Raw | bq query --use_legacy_sql=false

# Verify batch results in processed.orders and raw.error_records
bq query --use_legacy_sql=false "SELECT order_id, ingestion_mode, total_amount, order_tier FROM \`$PROJECT_ID.processed.orders\` ORDER BY order_id"
bq query --use_legacy_sql=false "SELECT pipeline_stage, error_reason FROM \`$PROJECT_ID.raw.error_records\`"
