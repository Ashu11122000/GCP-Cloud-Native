
#!/bin/bash

set -e

# ==========================================
# 1. GCP CONFIGURATION
# ==========================================

PROJECT_ID="bigquery-practice-lab"
REGION="us-central1"

BUCKET_NAME="bigquery-practice-lab-data-lake"
DATASET_NAME="raw"
TABLE_NAME="orders_batch_staging"

echo "Starting batch data ingestion..."

# Set active GCP project
gcloud config set project "$PROJECT_ID"

# ==========================================
# 2. CHECK LOCAL FILES
# ==========================================

PARQUET_FILE="data/orders_batch.parquet"
AVRO_FILE="data/orders_batch.avro"

if [ ! -f "$PARQUET_FILE" ]; then
    echo "ERROR: Parquet file not found: $PARQUET_FILE"
    exit 1
fi

if [ ! -f "$AVRO_FILE" ]; then
    echo "ERROR: Avro file not found: $AVRO_FILE"
    exit 1
fi

echo "Both batch files found."

# ==========================================
# 3. CHECK CLOUD STORAGE BUCKET
# ==========================================

if ! gcloud storage buckets describe \
    "gs://$BUCKET_NAME" > /dev/null 2>&1; then

    echo "ERROR: Cloud Storage bucket does not exist."
    echo "Please check the bucket name."
    exit 1
fi

echo "Cloud Storage bucket verified."

# ==========================================
# 4. UPLOAD PARQUET AND AVRO FILES
# ==========================================

echo "Uploading Parquet file..."

gcloud storage cp \
    "$PARQUET_FILE" \
    "gs://$BUCKET_NAME/batch/"

echo "Uploading Avro file..."

gcloud storage cp \
    "$AVRO_FILE" \
    "gs://$BUCKET_NAME/batch/"

echo "Batch files uploaded successfully."

# ==========================================
# 5. CREATE BIGQUERY DATASET IF REQUIRED
# ==========================================

if ! bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show "$DATASET_NAME" > /dev/null 2>&1; then

    echo "Creating BigQuery dataset..."

    bq --project_id="$PROJECT_ID" \
        --location="$REGION" \
        mk --dataset "$PROJECT_ID:$DATASET_NAME"
fi

# ==========================================
# 6. LOAD PARQUET FILE INTO BIGQUERY
# ==========================================

echo "Loading Parquet data into BigQuery..."

bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    load \
    --source_format=PARQUET \
    --autodetect \
    --write_disposition=WRITE_TRUNCATE \
    "$PROJECT_ID:$DATASET_NAME.$TABLE_NAME" \
    "gs://$BUCKET_NAME/batch/orders_batch.parquet"

# ==========================================
# 7. APPEND AVRO FILE INTO BIGQUERY
# ==========================================

echo "Loading Avro data into BigQuery..."

bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    load \
    --source_format=AVRO \
    --write_disposition=WRITE_APPEND \
    "$PROJECT_ID:$DATASET_NAME.$TABLE_NAME" \
    "gs://$BUCKET_NAME/batch/orders_batch.avro"

# ==========================================
# 8. VERIFY BIGQUERY TABLE
# ==========================================

echo "Checking BigQuery staging table..."

bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show "$PROJECT_ID:$DATASET_NAME.$TABLE_NAME"

echo "Batch ingestion completed successfully!"
