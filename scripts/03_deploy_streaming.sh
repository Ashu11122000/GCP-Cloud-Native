
#!/bin/bash

set -e

# ==========================================
# 1. GCP CONFIGURATION
# ==========================================

PROJECT_ID="bigquery-practice-lab"
REGION="us-central1"

BUCKET_NAME="bigquery-practice-lab-data-lake"

SERVICE_NAME="orders-ingestion-api"
TOPIC_NAME="orders-stream-topic"
SUBSCRIPTION_NAME="orders-stream-sub"

REPOSITORY_NAME="orders-platform-repo"
IMAGE_NAME="orders-ingestion-api"

DATASET_NAME="raw"
OUTPUT_TABLE="orders_stream_staging"
ERROR_TABLE="error_records"

echo "Starting streaming deployment..."

gcloud config set project "$PROJECT_ID"

# ==========================================
# 2. CHECK REQUIRED FILES
# ==========================================

if [ ! -f "requirements.txt" ]; then
    echo "ERROR: Root requirements.txt not found."
    exit 1
fi

if [ ! -f "src/cloud_run_producer/main.py" ]; then
    echo "ERROR: Cloud Run main.py not found."
    exit 1
fi

if [ ! -f "src/cloud_run_producer/Dockerfile" ]; then
    echo "ERROR: Dockerfile not found."
    exit 1
fi

if [ ! -f "src/dataflow_pipeline/pipeline.py" ]; then
    echo "ERROR: Dataflow pipeline.py not found."
    exit 1
fi

# ==========================================
# 3. CHECK PUB/SUB TOPIC AND SUBSCRIPTION
# ==========================================

echo "Checking Pub/Sub topic..."

if ! gcloud pubsub topics describe "$TOPIC_NAME" \
    --project="$PROJECT_ID" > /dev/null 2>&1; then

    gcloud pubsub topics create "$TOPIC_NAME" \
        --project="$PROJECT_ID"
fi

echo "Checking Pub/Sub subscription..."

if ! gcloud pubsub subscriptions describe "$SUBSCRIPTION_NAME" \
    --project="$PROJECT_ID" > /dev/null 2>&1; then

    gcloud pubsub subscriptions create "$SUBSCRIPTION_NAME" \
        --topic="$TOPIC_NAME" \
        --project="$PROJECT_ID"
fi

# ==========================================
# 4. CREATE ARTIFACT REGISTRY REPOSITORY
# ==========================================

echo "Checking Artifact Registry repository..."

if ! gcloud artifacts repositories describe "$REPOSITORY_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID" > /dev/null 2>&1; then

    gcloud artifacts repositories create "$REPOSITORY_NAME" \
        --repository-format=docker \
        --location="$REGION" \
        --description="Repository for order ingestion API" \
        --project="$PROJECT_ID"
fi

# ==========================================
# 5. BUILD CLOUD RUN DOCKER IMAGE
# ==========================================

echo "Configuring Docker authentication..."

gcloud auth configure-docker \
    "$REGION-docker.pkg.dev" --quiet

IMAGE_URI="$REGION-docker.pkg.dev/$PROJECT_ID/$REPOSITORY_NAME/$IMAGE_NAME:latest"

echo "Building Docker image..."

docker build \
    -f src/cloud_run_producer/Dockerfile \
    -t "$IMAGE_URI" \
    .

# ==========================================
# 6. PUSH IMAGE TO ARTIFACT REGISTRY
# ==========================================

echo "Pushing Docker image..."

docker push "$IMAGE_URI"

# ==========================================
# 7. DEPLOY CLOUD RUN SERVICE
# ==========================================

echo "Deploying Cloud Run producer..."

gcloud run deploy "$SERVICE_NAME" \
    --image="$IMAGE_URI" \
    --region="$REGION" \
    --project="$PROJECT_ID" \
    --platform=managed \
    --allow-unauthenticated \
    --set-env-vars="GCP_PROJECT_ID=$PROJECT_ID,PUBSUB_TOPIC_ID=$TOPIC_NAME,ENABLE_PUBSUB=true" \
    --max-instances=3

# ==========================================
# 8. GET CLOUD RUN SERVICE URL
# ==========================================

echo "Getting Cloud Run service URL..."

SERVICE_URL=$(gcloud run services describe "$SERVICE_NAME" \
    --region="$REGION" \
    --project="$PROJECT_ID" \
    --format="value(status.url)")

echo "Cloud Run URL: $SERVICE_URL"

# ==========================================
# 9. START DATAFLOW STREAMING PIPELINE
# ==========================================

echo "Starting Dataflow streaming pipeline..."

JOB_NAME="orders-streaming-pipeline-$(date +%Y%m%d-%H%M%S)"

python src/dataflow_pipeline/pipeline.py \
    --mode cloud \
    --subscription="projects/$PROJECT_ID/subscriptions/$SUBSCRIPTION_NAME" \
    --output-table="$PROJECT_ID:$DATASET_NAME.$OUTPUT_TABLE" \
    --error-table="$PROJECT_ID:$DATASET_NAME.$ERROR_TABLE" \
    --runner=DataflowRunner \
    --project="$PROJECT_ID" \
    --region="$REGION" \
    --job_name="$JOB_NAME" \
    --temp_location="gs://$BUCKET_NAME/dataflow/temp" \
    --staging_location="gs://$BUCKET_NAME/dataflow/staging" \
    --requirements_file="requirements.txt"

echo "=========================================="
echo "STREAMING DEPLOYMENT COMPLETED"
echo "=========================================="

echo "Cloud Run URL: $SERVICE_URL"
echo "Pub/Sub Topic: $TOPIC_NAME"
echo "Pub/Sub Subscription: $SUBSCRIPTION_NAME"
echo "Dataflow Job: $JOB_NAME"
