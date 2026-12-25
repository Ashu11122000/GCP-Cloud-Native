
#!/bin/bash

# PURPOSE:
# This script deploys the streaming ingestion application and starts
# the Apache Beam streaming pipeline on Google Cloud Dataflow.

# Stop the script if a command fails.
set -Eeuo pipefail

# Display an error message if an unexpected command fails.
trap 'echo "ERROR: Script failed near line $LINENO. Check the command above."' ERR


# ============================================================
# 1. GCP CONFIGURATION
# ============================================================

# Store the GCP project ID.
PROJECT_ID="bigquery-practice-lab"

# Store the GCP region used by Cloud Run, Artifact Registry and Dataflow.
REGION="us-central1"

# Store the existing Google Cloud Storage bucket name.
BUCKET_NAME="bigquery-practice-lab-data-lake"

# Store the Cloud Run service name.
SERVICE_NAME="orders-ingestion-api"

# Store the Pub/Sub topic name.
TOPIC_NAME="orders-stream-topic"

# Store the Pub/Sub subscription name.
SUBSCRIPTION_NAME="orders-stream-sub"

# Store the Pub/Sub Avro schema ID.
SCHEMA_NAME="orders-event-schema"

# Store the local Avro schema definition file.
SCHEMA_FILE="schemas/order_event.avsc"

# Store the Artifact Registry repository name.
REPOSITORY_NAME="orders-platform-repo"

# Store the Docker image name.
IMAGE_NAME="orders-ingestion-api"

# Store the BigQuery dataset name.
DATASET_NAME="raw"

# Store the BigQuery streaming staging table name.
OUTPUT_TABLE="orders_stream_staging"

# Store the BigQuery error table name.
ERROR_TABLE="error_records"

# Construct the complete BigQuery table identifiers.
BQ_OUTPUT_TABLE="$PROJECT_ID:$DATASET_NAME.$OUTPUT_TABLE"
BQ_ERROR_TABLE="$PROJECT_ID:$DATASET_NAME.$ERROR_TABLE"

# Display the beginning of the deployment process.
echo "================================================"
echo "Starting streaming deployment..."
echo "================================================"


# ============================================================
# 2. CHECK REQUIRED LOCAL COMMANDS
# ============================================================

# Check whether Google Cloud CLI is installed and accessible.
if ! command -v gcloud >/dev/null 2>&1; then
    echo "ERROR: Google Cloud CLI (gcloud) is not installed."
    exit 1
fi

# Check whether Docker is installed and accessible.
if ! command -v docker >/dev/null 2>&1; then
    echo "ERROR: Docker is not installed."
    exit 1
fi

# Check whether Python is installed and accessible.
if ! command -v python >/dev/null 2>&1; then
    echo "ERROR: Python is not installed or not available in PATH."
    exit 1
fi

# Check whether the BigQuery command-line tool is installed.
if ! command -v bq >/dev/null 2>&1; then
    echo "ERROR: BigQuery CLI (bq) is not installed."
    exit 1
fi

# Display a message when all required commands are available.
echo "All required local commands are available."


# ============================================================
# 3. CHECK REQUIRED LOCAL PROJECT FILES
# ============================================================

# Check whether the root dependency file exists.
if [[ ! -f "requirements.txt" ]]; then
    echo "ERROR: Root requirements.txt not found."
    exit 1
fi

# Check whether the Cloud Run application exists.
if [[ ! -f "src/cloud_run_producer/main.py" ]]; then
    echo "ERROR: Cloud Run main.py not found."
    exit 1
fi

# Check whether the Cloud Run Dockerfile exists.
if [[ ! -f "src/cloud_run_producer/Dockerfile" ]]; then
    echo "ERROR: Cloud Run Dockerfile not found."
    exit 1
fi

# Check whether the Dataflow pipeline exists.
if [[ ! -f "src/dataflow_pipeline/pipeline.py" ]]; then
    echo "ERROR: Dataflow pipeline.py not found."
    exit 1
fi

# Check whether the Pub/Sub Avro schema file exists.
if [[ ! -f "$SCHEMA_FILE" ]]; then
    echo "ERROR: Pub/Sub Avro schema file not found: $SCHEMA_FILE"
    exit 1
fi

# Display a message when all required project files exist.
echo "All required project files are available."


# ============================================================
# 4. CHECK GCP AUTHENTICATION AND PROJECT ACCESS
# ============================================================

# Get the currently active Google Cloud authenticated account.
ACTIVE_ACCOUNT=$(gcloud auth list --filter="status:ACTIVE" --format="value(account)")

# Stop if no Google account is currently authenticated.
if [[ -z "$ACTIVE_ACCOUNT" ]]; then
    echo "ERROR: No active GCP account found."
    echo "Run: gcloud auth login"
    exit 1
fi

# Verify that the authenticated account can access the GCP project.
gcloud projects describe "$PROJECT_ID" >/dev/null

# Set the active GCP project for subsequent commands.
gcloud config set project "$PROJECT_ID"

# Set the default Compute region.
gcloud config set compute/region "$REGION"

# Set the default Cloud Run region.
gcloud config set run/region "$REGION"

# Display the project configuration.
echo "Active GCP account: $ACTIVE_ACCOUNT"
echo "Active GCP project: $PROJECT_ID"
echo "Active GCP region: $REGION"


# ============================================================
# 5. CHECK CLOUD STORAGE BUCKET
# ============================================================

# Verify that the existing Data Lake bucket is accessible.
if ! gcloud storage buckets describe "gs://$BUCKET_NAME" --project="$PROJECT_ID" >/dev/null 2>&1; then
    echo "ERROR: GCS bucket gs://$BUCKET_NAME does not exist or is inaccessible."
    exit 1
fi

# Display a message when the bucket is available.
echo "Cloud Storage bucket is available."


# ============================================================
# 6. CHECK BIGQUERY DATASET AND TABLES
# ============================================================

# Verify that the raw BigQuery dataset exists.
if ! bq --project_id="$PROJECT_ID" --location="$REGION" show --dataset "$PROJECT_ID:$DATASET_NAME" >/dev/null 2>&1; then
    echo "ERROR: BigQuery dataset $DATASET_NAME does not exist."
    echo "Run the BigQuery DDL setup before deploying streaming."
    exit 1
fi

# Verify that the streaming staging table exists.
if ! bq --project_id="$PROJECT_ID" show "$BQ_OUTPUT_TABLE" >/dev/null 2>&1; then
    echo "ERROR: BigQuery table $BQ_OUTPUT_TABLE does not exist."
    exit 1
fi

# Verify that the error table exists.
if ! bq --project_id="$PROJECT_ID" show "$BQ_ERROR_TABLE" >/dev/null 2>&1; then
    echo "ERROR: BigQuery table $BQ_ERROR_TABLE does not exist."
    exit 1
fi

# Display a message when the required BigQuery tables exist.
echo "BigQuery dataset and streaming tables are available."


# ============================================================
# 7. CREATE OR VERIFY PUB/SUB AVRO SCHEMA
# ============================================================

# Check whether the Pub/Sub schema already exists.
if ! gcloud pubsub schemas describe "$SCHEMA_NAME" --project="$PROJECT_ID" >/dev/null 2>&1; then

    # Create an Avro schema using the local .avsc definition file.
    gcloud pubsub schemas create "$SCHEMA_NAME" \
        --type=avro \
        --definition-file="$SCHEMA_FILE" \
        --project="$PROJECT_ID"

    # Display a message after schema creation.
    echo "Pub/Sub Avro schema created."

else

    # Display a message when the schema already exists.
    echo "Pub/Sub Avro schema already exists."

    # Note that an existing schema is not automatically replaced.
    echo "Check that the existing schema definition matches $SCHEMA_FILE."
fi


# ============================================================
# 8. CREATE OR VERIFY PUB/SUB TOPIC
# ============================================================

# Check whether the Pub/Sub topic already exists.
if ! gcloud pubsub topics describe "$TOPIC_NAME" --project="$PROJECT_ID" >/dev/null 2>&1; then

    # Create the topic and attach the Avro schema using JSON encoding.
    gcloud pubsub topics create "$TOPIC_NAME" \
        --schema="$SCHEMA_NAME" \
        --message-encoding=JSON \
        --project="$PROJECT_ID"

    # Display a message after topic creation.
    echo "Schema-bound Pub/Sub topic created."

else

    # Retrieve the schema attached to the existing topic.
    TOPIC_SCHEMA=$(gcloud pubsub topics describe "$TOPIC_NAME" --project="$PROJECT_ID" --format="value(schemaSettings.schema)")

    # Verify that the existing topic is attached to the expected schema.
    if [[ "$TOPIC_SCHEMA" != *"/schemas/$SCHEMA_NAME" ]]; then
        echo "ERROR: Existing Pub/Sub topic is not attached to $SCHEMA_NAME."
        echo "Review the existing topic configuration before continuing."
        exit 1
    fi

    # Retrieve the message encoding configured on the existing topic.
    TOPIC_ENCODING=$(gcloud pubsub topics describe "$TOPIC_NAME" --project="$PROJECT_ID" --format="value(schemaSettings.encoding)")

    # Verify that the topic uses JSON message encoding.
    if [[ "${TOPIC_ENCODING^^}" != "JSON" ]]; then
        echo "ERROR: Existing Pub/Sub topic does not use JSON encoding."
        exit 1
    fi

    # Display a message when the topic configuration is correct.
    echo "Existing schema-bound Pub/Sub topic is correctly configured."
fi


# ============================================================
# 9. CREATE OR VERIFY PUB/SUB SUBSCRIPTION
# ============================================================

# Check whether the Pub/Sub subscription already exists.
if ! gcloud pubsub subscriptions describe "$SUBSCRIPTION_NAME" --project="$PROJECT_ID" >/dev/null 2>&1; then

    # Create a subscription connected to the streaming topic.
    gcloud pubsub subscriptions create "$SUBSCRIPTION_NAME" \
        --topic="$TOPIC_NAME" \
        --project="$PROJECT_ID"

    # Display a message after subscription creation.
    echo "Pub/Sub subscription created."

else

    # Retrieve the topic associated with the existing subscription.
    SUBSCRIPTION_TOPIC=$(gcloud pubsub subscriptions describe "$SUBSCRIPTION_NAME" --project="$PROJECT_ID" --format="value(topic)")

    # Verify that the subscription is connected to the expected topic.
    if [[ "$SUBSCRIPTION_TOPIC" != "projects/$PROJECT_ID/topics/$TOPIC_NAME" ]]; then
        echo "ERROR: Existing subscription is connected to a different topic."
        exit 1
    fi

    # Display a message when the subscription is correctly connected.
    echo "Existing Pub/Sub subscription is correctly configured."
fi


# ============================================================
# 10. CREATE ARTIFACT REGISTRY REPOSITORY
# ============================================================

# Check whether the Docker repository already exists.
if ! gcloud artifacts repositories describe "$REPOSITORY_NAME" --location="$REGION" --project="$PROJECT_ID" >/dev/null 2>&1; then

    # Create a Docker-format repository in Artifact Registry.
    gcloud artifacts repositories create "$REPOSITORY_NAME" \
        --repository-format=docker \
        --location="$REGION" \
        --description="Repository for order ingestion API" \
        --project="$PROJECT_ID"

    # Display a message after repository creation.
    echo "Artifact Registry repository created."

else

    # Display a message when the repository already exists.
    echo "Artifact Registry repository already exists."
fi


# ============================================================
# 11. CONFIGURE DOCKER AUTHENTICATION
# ============================================================

# Configure Docker to authenticate with the regional Artifact Registry.
gcloud auth configure-docker "$REGION-docker.pkg.dev" --quiet

# Construct the complete Docker image URI.
IMAGE_URI="$REGION-docker.pkg.dev/$PROJECT_ID/$REPOSITORY_NAME/$IMAGE_NAME:latest"

# Display the Docker image location.
echo "Docker image URI: $IMAGE_URI"


# ============================================================
# 12. BUILD CLOUD RUN DOCKER IMAGE
# ============================================================

# Build the Docker image using the Cloud Run Dockerfile.
# The final dot means the project root is the Docker build context.
docker build -f src/cloud_run_producer/Dockerfile -t "$IMAGE_URI" .

# Display a message after the image is built.
echo "Docker image built successfully."


# ============================================================
# 13. PUSH IMAGE TO ARTIFACT REGISTRY
# ============================================================

# Upload the locally built Docker image to Artifact Registry.
docker push "$IMAGE_URI"

# Display a message after the image upload.
echo "Docker image pushed to Artifact Registry."


# ============================================================
# 14. DEPLOY CLOUD RUN INGESTION SERVICE
# ============================================================

# Deploy the FastAPI application as a managed Cloud Run service.
gcloud run deploy "$SERVICE_NAME" \
    --image="$IMAGE_URI" \
    --region="$REGION" \
    --project="$PROJECT_ID" \
    --platform=managed \
    --allow-unauthenticated \
    --set-env-vars="GCP_PROJECT_ID=$PROJECT_ID,PUBSUB_TOPIC_ID=$TOPIC_NAME,ENABLE_PUBSUB=true" \
    --max-instances=3

# Display a message after Cloud Run deployment.
echo "Cloud Run deployment command completed."


# ============================================================
# 15. GET CLOUD RUN SERVICE URL
# ============================================================

# Retrieve the URL of the deployed Cloud Run service.
SERVICE_URL=$(gcloud run services describe "$SERVICE_NAME" --region="$REGION" --project="$PROJECT_ID" --format="value(status.url)")

# Display the Cloud Run service URL.
echo "Cloud Run URL: $SERVICE_URL"


# ============================================================
# 16. START DATAFLOW STREAMING PIPELINE
# ============================================================

# Generate a unique Dataflow job name using the current date and time.
JOB_NAME="orders-streaming-pipeline-$(date +%Y%m%d-%H%M%S)"

# Display the Dataflow job name.
echo "Starting Dataflow streaming pipeline: $JOB_NAME"

# Launch the Apache Beam pipeline using the DataflowRunner.
# The pipeline reads from Pub/Sub and writes to the BigQuery tables.
python src/dataflow_pipeline/pipeline.py \
    --mode cloud \
    --input_subscription="projects/$PROJECT_ID/subscriptions/$SUBSCRIPTION_NAME" \
    --output_table="$BQ_OUTPUT_TABLE" \
    --error_table="$BQ_ERROR_TABLE" \
    --runner=DataflowRunner \
    --project="$PROJECT_ID" \
    --region="$REGION" \
    --job_name="$JOB_NAME" \
    --temp_location="gs://$BUCKET_NAME/dataflow/temp" \
    --staging_location="gs://$BUCKET_NAME/dataflow/staging" \
    --requirements_file="requirements.txt"

# This message appears if the Python pipeline command returns successfully.
# A streaming Dataflow job may continue running after submission.
echo "Dataflow pipeline launch command returned."


# ============================================================
# 17. DISPLAY DEPLOYMENT INFORMATION
# ============================================================

# Print a separator for easier reading.
echo "================================================"

# Display the deployment information.
echo "STREAMING DEPLOYMENT SCRIPT FINISHED"

# Print the Cloud Run service URL.
echo "Cloud Run URL: $SERVICE_URL"

# Print the Pub/Sub schema name.
echo "Pub/Sub Schema: $SCHEMA_NAME"

# Print the Pub/Sub topic name.
echo "Pub/Sub Topic: $TOPIC_NAME"

# Print the Pub/Sub subscription name.
echo "Pub/Sub Subscription: $SUBSCRIPTION_NAME"

# Print the Dataflow job name.
echo "Dataflow Job: $JOB_NAME"

# Print the final separator.
echo "================================================"
