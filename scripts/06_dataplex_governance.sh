
#!/bin/bash

set -e

# ==========================================
# 1. GCP CONFIGURATION
# ==========================================

PROJECT_ID="bigquery-practice-lab"
REGION="us-central1"

LAKE_NAME="orders-governance-lake"

RAW_ZONE="raw-zone"
CURATED_ZONE="curated-zone"

BUCKET_NAME="bigquery-practice-lab-data-lake"

RAW_DATASET="raw"
PROCESSED_DATASET="processed"
REPORTING_DATASET="reporting"

echo "=========================================="
echo "Starting Dataplex Governance Setup"
echo "=========================================="

gcloud config set project "$PROJECT_ID"

# ==========================================
# 2. ENABLE DATAPLEX API
# ==========================================

echo "Enabling Dataplex API..."

gcloud services enable dataplex.googleapis.com \
    --project="$PROJECT_ID"

# ==========================================
# 3. CREATE DATAPLEX LAKE
# ==========================================

echo "Checking Dataplex lake..."

if ! gcloud dataplex lakes describe "$LAKE_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID" > /dev/null 2>&1; then

    echo "Creating Dataplex lake..."

    gcloud dataplex lakes create "$LAKE_NAME" \
        --location="$REGION" \
        --display-name="Orders Governance Lake" \
        --description="Dataplex lake for the order data platform" \
        --project="$PROJECT_ID"

else

    echo "Dataplex lake already exists."

fi

# ==========================================
# 4. CREATE RAW ZONE
# ==========================================

echo "Checking raw zone..."

if ! gcloud dataplex zones describe "$RAW_ZONE" \
    --lake="$LAKE_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID" > /dev/null 2>&1; then

    echo "Creating raw zone..."

    gcloud dataplex zones create "$RAW_ZONE" \
        --lake="$LAKE_NAME" \
        --location="$REGION" \
        --display-name="Raw Zone" \
        --description="Zone for incoming and unprocessed data" \
        --resource-location-type=SINGLE_REGION \
        --type=RAW \
        --discovery-enabled \
        --project="$PROJECT_ID"

else

    echo "Raw zone already exists."

fi

# ==========================================
# 5. CREATE CURATED ZONE
# ==========================================

echo "Checking curated zone..."

if ! gcloud dataplex zones describe "$CURATED_ZONE" \
    --lake="$LAKE_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID" > /dev/null 2>&1; then

    echo "Creating curated zone..."

    gcloud dataplex zones create "$CURATED_ZONE" \
        --lake="$LAKE_NAME" \
        --location="$REGION" \
        --display-name="Curated Zone" \
        --description="Zone for processed and analytics-ready data" \
        --resource-location-type=SINGLE_REGION \
        --type=CURATED \
        --discovery-enabled \
        --project="$PROJECT_ID"

else

    echo "Curated zone already exists."

fi

# ==========================================
# 6. REGISTER CLOUD STORAGE ASSET
# ==========================================

echo "Registering Cloud Storage bucket..."

if ! gcloud dataplex assets describe "orders-raw-bucket" \
    --lake="$LAKE_NAME" \
    --zone="$RAW_ZONE" \
    --location="$REGION" \
    --project="$PROJECT_ID" > /dev/null 2>&1; then

    gcloud dataplex assets create "orders-raw-bucket" \
        --lake="$LAKE_NAME" \
        --zone="$RAW_ZONE" \
        --location="$REGION" \
        --resource-type=STORAGE_BUCKET \
        --resource-name="projects/$PROJECT_ID/buckets/$BUCKET_NAME" \
        --resource-read-access-mode=DIRECT \
        --discovery-enabled \
        --project="$PROJECT_ID"

else

    echo "Cloud Storage asset already exists."

fi

# ==========================================
# 7. REGISTER RAW BIGQUERY DATASET
# ==========================================

echo "Registering raw BigQuery dataset..."

if ! gcloud dataplex assets describe "orders-raw-bq" \
    --lake="$LAKE_NAME" \
    --zone="$RAW_ZONE" \
    --location="$REGION" \
    --project="$PROJECT_ID" > /dev/null 2>&1; then

    gcloud dataplex assets create "orders-raw-bq" \
        --lake="$LAKE_NAME" \
        --zone="$RAW_ZONE" \
        --location="$REGION" \
        --resource-type=BIGQUERY_DATASET \
        --resource-name="projects/$PROJECT_ID/datasets/$RAW_DATASET" \
        --discovery-enabled \
        --project="$PROJECT_ID"

else

    echo "Raw BigQuery asset already exists."

fi

# ==========================================
# 8. REGISTER PROCESSED BIGQUERY DATASET
# ==========================================

echo "Registering processed BigQuery dataset..."

if ! gcloud dataplex assets describe "orders-processed-bq" \
    --lake="$LAKE_NAME" \
    --zone="$CURATED_ZONE" \
    --location="$REGION" \
    --project="$PROJECT_ID" > /dev/null 2>&1; then

    gcloud dataplex assets create "orders-processed-bq" \
        --lake="$LAKE_NAME" \
        --zone="$CURATED_ZONE" \
        --location="$REGION" \
        --resource-type=BIGQUERY_DATASET \
        --resource-name="projects/$PROJECT_ID/datasets/$PROCESSED_DATASET" \
        --discovery-enabled \
        --project="$PROJECT_ID"

else

    echo "Processed BigQuery asset already exists."

fi

# ==========================================
# 9. REGISTER REPORTING BIGQUERY DATASET
# ==========================================

echo "Registering reporting BigQuery dataset..."

if ! gcloud dataplex assets describe "orders-reporting-bq" \
    --lake="$LAKE_NAME" \
    --zone="$CURATED_ZONE" \
    --location="$REGION" \
    --project="$PROJECT_ID" > /dev/null 2>&1; then

    gcloud dataplex assets create "orders-reporting-bq" \
        --lake="$LAKE_NAME" \
        --zone="$CURATED_ZONE" \
        --location="$REGION" \
        --resource-type=BIGQUERY_DATASET \
        --resource-name="projects/$PROJECT_ID/datasets/$REPORTING_DATASET" \
        --discovery-enabled \
        --project="$PROJECT_ID"

else

    echo "Reporting BigQuery asset already exists."

fi

# ==========================================
# 10. VERIFY DATAPLEX RESOURCES
# ==========================================

echo "=========================================="
echo "Verifying Dataplex lake..."
echo "=========================================="

gcloud dataplex lakes describe "$LAKE_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID"

echo "Listing Dataplex zones..."

gcloud dataplex zones list \
    --lake="$LAKE_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID"

echo "Listing Dataplex assets..."

gcloud dataplex assets list \
    --lake="$LAKE_NAME" \
    --zone="$RAW_ZONE" \
    --location="$REGION" \
    --project="$PROJECT_ID"

gcloud dataplex assets list \
    --lake="$LAKE_NAME" \
    --zone="$CURATED_ZONE" \
    --location="$REGION" \
    --project="$PROJECT_ID"

echo "=========================================="
echo "DATAPLEX GOVERNANCE SETUP COMPLETED"
echo "=========================================="
