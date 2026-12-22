
#!/bin/bash

set -e

# ==========================================
# 1. GCP CONFIGURATION
# ==========================================

PROJECT_ID="bigquery-practice-lab"
REGION="us-central1"

SERVICE_NAME="orders-ingestion-api"
TOPIC_NAME="orders-stream-topic"
SUBSCRIPTION_NAME="orders-stream-sub"
REPOSITORY_NAME="orders-platform-repo"
BUCKET_NAME="bigquery-practice-lab-data-lake"

echo "=========================================="
echo "Starting GCP resource cleanup..."
echo "=========================================="

gcloud config set project "$PROJECT_ID"

# ==========================================
# 2. STOP DATAFLOW STREAMING JOBS
# ==========================================

echo "Checking Dataflow jobs..."

JOB_IDS=$(gcloud dataflow jobs list \
    --project="$PROJECT_ID" \
    --region="$REGION" \
    --status=active \
    --format="value(id)")

if [ -n "$JOB_IDS" ]; then

    while IFS= read -r JOB_ID; do

        if [ -n "$JOB_ID" ]; then

            echo "Stopping Dataflow job: $JOB_ID"

            gcloud dataflow jobs cancel "$JOB_ID" \
                --project="$PROJECT_ID" \
                --region="$REGION"

        fi

    done <<< "$JOB_IDS"

else

    echo "No active Dataflow jobs found."

fi

# ==========================================
# 3. DELETE CLOUD RUN SERVICE
# ==========================================

echo "Deleting Cloud Run service..."

if gcloud run services describe "$SERVICE_NAME" \
    --region="$REGION" \
    --project="$PROJECT_ID" > /dev/null 2>&1; then

    gcloud run services delete "$SERVICE_NAME" \
        --region="$REGION" \
        --project="$PROJECT_ID" \
        --quiet

else

    echo "Cloud Run service does not exist."

fi

# ==========================================
# 4. DELETE PUB/SUB SUBSCRIPTION
# ==========================================

echo "Deleting Pub/Sub subscription..."

if gcloud pubsub subscriptions describe "$SUBSCRIPTION_NAME" \
    --project="$PROJECT_ID" > /dev/null 2>&1; then

    gcloud pubsub subscriptions delete "$SUBSCRIPTION_NAME" \
        --project="$PROJECT_ID" \
        --quiet

else

    echo "Pub/Sub subscription does not exist."

fi

# ==========================================
# 5. DELETE PUB/SUB TOPIC
# ==========================================

echo "Deleting Pub/Sub topic..."

if gcloud pubsub topics describe "$TOPIC_NAME" \
    --project="$PROJECT_ID" > /dev/null 2>&1; then

    gcloud pubsub topics delete "$TOPIC_NAME" \
        --project="$PROJECT_ID" \
        --quiet

else

    echo "Pub/Sub topic does not exist."

fi

# ==========================================
# 6. DELETE ARTIFACT REGISTRY REPOSITORY
# ==========================================

echo "Deleting Artifact Registry repository..."

if gcloud artifacts repositories describe "$REPOSITORY_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID" > /dev/null 2>&1; then

    gcloud artifacts repositories delete "$REPOSITORY_NAME" \
        --location="$REGION" \
        --project="$PROJECT_ID" \
        --quiet

else

    echo "Artifact Registry repository does not exist."

fi

# ==========================================
# 7. OPTIONAL: DELETE CLOUD STORAGE BUCKET
# ==========================================

echo "Cloud Storage bucket cleanup is optional."

read -r -p "Do you want to delete the GCS bucket and ALL its contents? (yes/no): " DELETE_BUCKET

if [ "$DELETE_BUCKET" = "yes" ]; then

    if gcloud storage buckets describe \
        "gs://$BUCKET_NAME" > /dev/null 2>&1; then

        gcloud storage rm \
            --recursive \
            "gs://$BUCKET_NAME/**"

        gcloud storage buckets delete \
            "gs://$BUCKET_NAME"

        echo "Cloud Storage bucket deleted."

    else

        echo "Cloud Storage bucket does not exist."

    fi

else

    echo "Cloud Storage bucket retained."

fi

# ==========================================
# 8. CLEANUP COMPLETION
# ==========================================

echo "=========================================="
echo "GCP CLEANUP PROCESS COMPLETED"
echo "=========================================="

echo "Dataflow active jobs checked."
echo "Cloud Run service checked."
echo "Pub/Sub resources checked."
echo "Artifact Registry repository checked."
echo "Cloud Storage bucket handled according to your choice."

echo "BigQuery and Dataplex resources were retained."
