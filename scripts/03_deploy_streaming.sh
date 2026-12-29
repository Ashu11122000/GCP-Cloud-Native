
#!/bin/bash

# ============================================================
# FILE: scripts/03_deploy_streaming.sh
# PROJECT: GCP Cloud-Native Data Platform
#
# PURPOSE:
# 1. Configure Linux PATH and Docker credential helper.
# 2. Verify GCP authentication and project configuration.
# 3. Verify Cloud Storage and BigQuery resources.
# 4. Create or verify the Pub/Sub Avro schema.
# 5. Create or verify the schema-bound Pub/Sub topic.
# 6. Create or verify the Pub/Sub subscription.
# 7. Create or verify the Artifact Registry repository.
# 8. Build and push the Cloud Run Docker image.
# 9. Deploy the Cloud Run ingestion API.
# 10. Start the Apache Beam streaming pipeline on Dataflow.
#
# ARCHITECTURE:
#
# Local Producer
#       |
#       v
# Cloud Run FastAPI
#       |
#       v
# Pub/Sub Avro Schema
#       |
#       v
# Schema-bound Pub/Sub Topic
#       |
#       v
# Pub/Sub Subscription
#       |
#       v
# Apache Beam / Dataflow
#       |
#       +-------------------+
#       |                   |
#       v                   v
# BigQuery Staging     BigQuery Error Table
#
# IMPORTANT:
# This script deploys billable GCP resources.
# Review the configuration before executing it.
# ============================================================


# ============================================================
# 0. CONFIGURE LINUX PATH AND DOCKER CREDENTIAL HELPER
# ============================================================

# Add the native Linux Google Cloud SDK directory.
# Keep standard Linux directories in PATH as well.

export PATH="/snap/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"

# Verify Docker credential helper.
if ! command -v docker-credential-gcloud >/dev/null 2>&1; then
    echo "ERROR: Docker credential helper was not found."
    echo "Expected: /snap/bin/docker-credential-gcloud"
    exit 1
fi

echo "Docker credential helper: $(command -v docker-credential-gcloud)"


# ============================================================
# 1. ENABLE SCRIPT SAFETY SETTINGS
# ============================================================

# -e: Stop when an eligible command fails.
# -E: Allow ERR trap inheritance.
# -u: Stop when an undefined variable is used.
# pipefail: Fail a pipeline if any command in it fails.

set -Eeuo pipefail

# Display useful information if an unexpected command fails.
trap 'STATUS=$?; echo "ERROR: Script failed near line $LINENO."; echo "Failed command: $BASH_COMMAND"; exit "$STATUS"' ERR


# ============================================================
# 2. RESOLVE PROJECT DIRECTORY
# ============================================================

# Get the directory containing this script.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

# Move one level up from scripts to the project root.
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"

# Change to the project root.
cd "$PROJECT_ROOT"

echo "Project directory: $PROJECT_ROOT"


# ============================================================
# 3. CONFIGURE GOOGLE CLOUD AUTHENTICATION
# ============================================================

# Use the existing Windows Google Cloud configuration from WSL.

WINDOWS_GCLOUD_CONFIG="/mnt/c/Users/Ashish/AppData/Roaming/gcloud"

if [[ -d "$WINDOWS_GCLOUD_CONFIG" ]]; then

    export CLOUDSDK_CONFIG="$WINDOWS_GCLOUD_CONFIG"

    echo "Using Windows Google Cloud authentication configuration."

elif [[ -n "${CLOUDSDK_CONFIG:-}" ]]; then

    echo "Using existing CLOUDSDK_CONFIG: $CLOUDSDK_CONFIG"

else

    echo "Using default Google Cloud CLI configuration."

fi


# ============================================================
# 4. DEFINE GCP PROJECT CONFIGURATION
# ============================================================

PROJECT_ID="bigquery-practice-lab"
REGION="us-central1"

BUCKET_NAME="bigquery-practice-lab-data-lake"

# Cloud Run configuration.
SERVICE_NAME="orders-ingestion-api"

# Pub/Sub configuration.
TOPIC_NAME="orders-stream-topic"
SUBSCRIPTION_NAME="orders-stream-sub"
SCHEMA_NAME="orders-event-schema"
SCHEMA_FILE="schemas/order_event.avsc"

# Artifact Registry configuration.
REPOSITORY_NAME="orders-platform-repo"
IMAGE_NAME="orders-ingestion-api"

# Cloud Run application files.
DOCKERFILE="src/cloud_run_producer/Dockerfile"
CLOUD_RUN_MAIN="main.py"
CLOUD_RUN_REQUIREMENTS="requirements-cloud-run.txt"

# Dataflow configuration.
PIPELINE_FILE="src/dataflow_pipeline/pipeline.py"
DATAFLOW_REQUIREMENTS="requirements-dataflow.txt"

# BigQuery configuration.
DATASET_NAME="raw"
OUTPUT_TABLE="orders_stream_staging"
ERROR_TABLE="error_records"

# Complete BigQuery table identifiers.
BQ_OUTPUT_TABLE="$PROJECT_ID:$DATASET_NAME.$OUTPUT_TABLE"
BQ_ERROR_TABLE="$PROJECT_ID:$DATASET_NAME.$ERROR_TABLE"

# Cloud Storage temporary and staging locations.
TEMP_LOCATION="gs://$BUCKET_NAME/dataflow/temp"
STAGING_LOCATION="gs://$BUCKET_NAME/dataflow/staging"

# Cloud Run public access setting.
# true  = allow unauthenticated HTTP requests.
# false = require authentication.

ALLOW_UNAUTHENTICATED="true"


# ============================================================
# 5. DISPLAY DEPLOYMENT CONFIGURATION
# ============================================================

echo ""
echo "============================================================"
echo "STARTING STREAMING DEPLOYMENT"
echo "============================================================"

echo "Project:              $PROJECT_ID"
echo "Region:               $REGION"
echo "Bucket:               $BUCKET_NAME"
echo "Cloud Run service:    $SERVICE_NAME"
echo "Pub/Sub topic:        $TOPIC_NAME"
echo "Pub/Sub subscription: $SUBSCRIPTION_NAME"
echo "Pub/Sub schema:       $SCHEMA_NAME"
echo "BigQuery output:      $BQ_OUTPUT_TABLE"
echo "BigQuery errors:      $BQ_ERROR_TABLE"


# ============================================================
# 6. VERIFY REQUIRED LOCAL COMMANDS AND PYTHON ENVIRONMENT
# ============================================================

# Check Google Cloud CLI.
if ! command -v gcloud >/dev/null 2>&1; then
    echo "ERROR: Google Cloud CLI (gcloud) is not installed."
    exit 1
fi

# Check BigQuery CLI.
if ! command -v bq >/dev/null 2>&1; then
    echo "ERROR: BigQuery CLI (bq) is not installed."
    exit 1
fi

# Check Docker.
if ! command -v docker >/dev/null 2>&1; then
    echo "ERROR: Docker is not installed."
    exit 1
fi

# ------------------------------------------------------------
# Select the Python interpreter.
#
# Priority:
# 1. Existing WSL virtual environment.
# 2. Python 3 available in PATH.
# 3. Python available in PATH.
#
# The WSL virtual environment already contains Apache Beam
# 2.78.0, so use it instead of system Python.
# ------------------------------------------------------------

if [[ -x "$PROJECT_ROOT/.venv-wsl/bin/python" ]]; then

    PYTHON_CMD="$PROJECT_ROOT/.venv-wsl/bin/python"

    echo "Using existing WSL virtual environment."

elif command -v python3 >/dev/null 2>&1; then

    PYTHON_CMD="$(command -v python3)"

elif command -v python >/dev/null 2>&1; then

    PYTHON_CMD="$(command -v python)"

else

    echo "ERROR: Python or Python 3 is not available in PATH."
    exit 1

fi

# Verify that the selected Python interpreter works.
if ! "$PYTHON_CMD" --version >/dev/null 2>&1; then

    echo "ERROR: Selected Python interpreter is not working."
    echo "Python command: $PYTHON_CMD"
    exit 1

fi

# Verify that Apache Beam is installed in the selected environment.
if ! "$PYTHON_CMD" -c "import apache_beam" >/dev/null 2>&1; then

    echo "ERROR: Apache Beam is not installed in the selected Python environment."
    echo "Python command: $PYTHON_CMD"
    echo "Expected version: 2.78.0"
    echo "Check requirements-dataflow.txt."
    exit 1

fi

# Display the Python and Apache Beam versions.
echo "Using Python command: $PYTHON_CMD"

"$PYTHON_CMD" --version

"$PYTHON_CMD" -c \
    "import apache_beam; print('Apache Beam version:', apache_beam.__version__)"

# Check date command.
if ! command -v date >/dev/null 2>&1; then
    echo "ERROR: date command is unavailable."
    exit 1
fi

echo "Using gcloud: $(command -v gcloud)"
echo "Using bq: $(command -v bq)"
echo "Using Docker: $(command -v docker)"
echo "All required local commands are available."


# ============================================================
# 7. VERIFY LOCAL PROJECT FILES
# ============================================================

REQUIRED_FILES=(
    "$CLOUD_RUN_MAIN"
    "$DOCKERFILE"
    "$CLOUD_RUN_REQUIREMENTS"
    "$PIPELINE_FILE"
    "$DATAFLOW_REQUIREMENTS"
    "$SCHEMA_FILE"
)

for FILE in "${REQUIRED_FILES[@]}"; do

    if [[ ! -f "$FILE" ]]; then
        echo "ERROR: Required project file not found: $FILE"
        exit 1
    fi

    echo "Verified: $FILE"

done

echo "All required project files are available."


# ============================================================
# 8. VERIFY GOOGLE CLOUD AUTHENTICATION
# ============================================================

# Retrieve the active Google Cloud account.
ACTIVE_ACCOUNT="$(
    gcloud auth list \
        --filter="status:ACTIVE" \
        --format="value(account)"
)"

# Check whether an account is authenticated.
if [[ -z "$ACTIVE_ACCOUNT" ]]; then
    echo "ERROR: No active Google Cloud account found."
    echo "Run: gcloud auth login"
    exit 1
fi

# Verify that the account can generate an access token.
if ! gcloud auth print-access-token >/dev/null 2>&1; then
    echo "ERROR: Google Cloud authentication is not valid."
    echo "Run: gcloud auth login"
    exit 1
fi

echo "Google Cloud authentication verified."
echo "Active account: $ACTIVE_ACCOUNT"


# ============================================================
# 9. VERIFY GCP PROJECT ACCESS AND CONFIGURATION
# ============================================================

# Verify that the authenticated account can access the project.
gcloud projects describe "$PROJECT_ID" \
    --project="$PROJECT_ID" \
    >/dev/null

# Configure the active project.
gcloud config set project "$PROJECT_ID" --quiet

# Configure the default Compute region.
gcloud config set compute/region "$REGION" --quiet

# Configure the default Cloud Run region.
gcloud config set run/region "$REGION" --quiet

# Verify the active project.
ACTIVE_PROJECT="$(gcloud config get-value project 2>/dev/null)"

if [[ "$ACTIVE_PROJECT" != "$PROJECT_ID" ]]; then
    echo "ERROR: Active GCP project does not match the expected project."
    exit 1
fi

echo "GCP project access verified."
echo "Active project: $ACTIVE_PROJECT"


# ============================================================
# 10. VERIFY CLOUD STORAGE BUCKET
# ============================================================

# Check whether the existing Data Lake bucket is accessible.
if ! gcloud storage buckets describe \
    "gs://$BUCKET_NAME" \
    --project="$PROJECT_ID" \
    >/dev/null 2>&1; then

    echo "ERROR: GCS bucket does not exist or is inaccessible."
    echo "Expected bucket: gs://$BUCKET_NAME"
    exit 1

fi

echo "Cloud Storage bucket verified."


# ============================================================
# 11. VERIFY BIGQUERY DATASET AND TABLES
# ============================================================

# Verify the raw BigQuery dataset.
if ! bq \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show --dataset "$PROJECT_ID:$DATASET_NAME" \
    >/dev/null 2>&1; then

    echo "ERROR: BigQuery dataset $DATASET_NAME does not exist."
    echo "Run the BigQuery DDL setup before deployment."
    exit 1

fi

# Verify the streaming staging table.
if ! bq \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show "$BQ_OUTPUT_TABLE" \
    >/dev/null 2>&1; then

    echo "ERROR: BigQuery output table does not exist."
    echo "Expected table: $BQ_OUTPUT_TABLE"
    exit 1

fi

# Verify the error table.
if ! bq \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show "$BQ_ERROR_TABLE" \
    >/dev/null 2>&1; then

    echo "ERROR: BigQuery error table does not exist."
    echo "Expected table: $BQ_ERROR_TABLE"
    exit 1

fi

echo "BigQuery dataset and tables verified."


# ============================================================
# 12. CREATE OR VERIFY PUB/SUB AVRO SCHEMA
# ============================================================

# Check whether the Avro schema already exists.
if ! gcloud pubsub schemas describe "$SCHEMA_NAME" \
    --project="$PROJECT_ID" \
    >/dev/null 2>&1; then

    echo "Creating Pub/Sub Avro schema..."

    # Create the schema using the local Avro definition.
    gcloud pubsub schemas create "$SCHEMA_NAME" \
        --type=avro \
        --definition-file="$SCHEMA_FILE" \
        --project="$PROJECT_ID"

    echo "Pub/Sub Avro schema created."

else

    echo "Pub/Sub Avro schema already exists."

    # Existing schema is not automatically replaced.
    echo "Confirm that the existing schema matches:"
    echo "$SCHEMA_FILE"

fi


# ============================================================
# 13. CREATE OR VERIFY PUB/SUB TOPIC
# ============================================================

# Check whether the topic already exists.
if ! gcloud pubsub topics describe "$TOPIC_NAME" \
    --project="$PROJECT_ID" \
    >/dev/null 2>&1; then

    echo "Creating schema-bound Pub/Sub topic..."

    # Create topic and attach the Avro schema.
    # JSON encoding means publishers send JSON-formatted messages.
    gcloud pubsub topics create "$TOPIC_NAME" \
        --schema="$SCHEMA_NAME" \
        --message-encoding=JSON \
        --project="$PROJECT_ID"

    echo "Pub/Sub topic created."

else

    echo "Pub/Sub topic already exists."

fi

# Retrieve the schema attached to the topic.
TOPIC_SCHEMA="$(
    gcloud pubsub topics describe "$TOPIC_NAME" \
        --project="$PROJECT_ID" \
        --format="value(schemaSettings.schema)"
)"

# Verify the expected schema is attached.
if [[ "$TOPIC_SCHEMA" != *"/schemas/$SCHEMA_NAME" ]]; then

    echo "ERROR: Topic is not attached to $SCHEMA_NAME."
    echo "Existing schema: $TOPIC_SCHEMA"
    exit 1

fi

# Retrieve the configured message encoding.
TOPIC_ENCODING="$(
    gcloud pubsub topics describe "$TOPIC_NAME" \
        --project="$PROJECT_ID" \
        --format="value(schemaSettings.encoding)"
)"

# Verify JSON message encoding.
if [[ "${TOPIC_ENCODING^^}" != "JSON" ]]; then

    echo "ERROR: Existing topic does not use JSON encoding."
    echo "Existing encoding: $TOPIC_ENCODING"
    exit 1

fi

echo "Pub/Sub topic schema and encoding verified."


# ============================================================
# 14. CREATE OR VERIFY PUB/SUB SUBSCRIPTION
# ============================================================

# Check whether the subscription already exists.
if ! gcloud pubsub subscriptions describe "$SUBSCRIPTION_NAME" \
    --project="$PROJECT_ID" \
    >/dev/null 2>&1; then

    echo "Creating Pub/Sub subscription..."

    # Connect the subscription to the expected topic.
    gcloud pubsub subscriptions create "$SUBSCRIPTION_NAME" \
        --topic="$TOPIC_NAME" \
        --project="$PROJECT_ID"

    echo "Pub/Sub subscription created."

else

    echo "Pub/Sub subscription already exists."

fi

# Retrieve the topic connected to the subscription.
SUBSCRIPTION_TOPIC="$(
    gcloud pubsub subscriptions describe "$SUBSCRIPTION_NAME" \
        --project="$PROJECT_ID" \
        --format="value(topic)"
)"

EXPECTED_TOPIC="projects/$PROJECT_ID/topics/$TOPIC_NAME"

# Verify the subscription is connected to the expected topic.
if [[ "$SUBSCRIPTION_TOPIC" != "$EXPECTED_TOPIC" ]]; then

    echo "ERROR: Subscription is connected to another topic."
    echo "Existing topic: $SUBSCRIPTION_TOPIC"
    exit 1

fi

echo "Pub/Sub subscription configuration verified."


# ============================================================
# 15. CREATE OR VERIFY ARTIFACT REGISTRY REPOSITORY
# ============================================================

# Check whether the Docker repository exists.
if ! gcloud artifacts repositories describe "$REPOSITORY_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID" \
    >/dev/null 2>&1; then

    echo "Creating Artifact Registry repository..."

    # Create a Docker-format repository.
    gcloud artifacts repositories create "$REPOSITORY_NAME" \
        --repository-format=docker \
        --location="$REGION" \
        --description="Repository for orders ingestion API" \
        --project="$PROJECT_ID"

    echo "Artifact Registry repository created."

else

    echo "Artifact Registry repository already exists."

fi

# Verify that the repository uses Docker format.
REPOSITORY_FORMAT="$(
    gcloud artifacts repositories describe "$REPOSITORY_NAME" \
        --location="$REGION" \
        --project="$PROJECT_ID" \
        --format="value(format)"
)"

if [[ "${REPOSITORY_FORMAT^^}" != "DOCKER" ]]; then

    echo "ERROR: Artifact Registry repository is not Docker format."
    echo "Existing format: $REPOSITORY_FORMAT"
    exit 1

fi

echo "Artifact Registry Docker repository verified."


# ============================================================
# 16. CONFIGURE DOCKER AUTHENTICATION
# ============================================================

# Configure Docker to authenticate with Artifact Registry.
gcloud auth configure-docker "$REGION-docker.pkg.dev" --quiet

# Verify the helper can retrieve Artifact Registry credentials.
echo "Testing Artifact Registry credential lookup..."

if ! printf '%s\n' "https://$REGION-docker.pkg.dev" \
    | docker-credential-gcloud get >/dev/null; then

    echo "ERROR: Artifact Registry credential lookup failed."
    exit 1

fi

echo "Artifact Registry authentication verified."

# Generate a unique image tag.
IMAGE_TAG="$(date -u +%Y%m%d%H%M%S)"

IMAGE_URI="$REGION-docker.pkg.dev/$PROJECT_ID/$REPOSITORY_NAME/$IMAGE_NAME:$IMAGE_TAG"

echo "Docker image URI: $IMAGE_URI"


# ============================================================
# 17. VERIFY DOCKER ENGINE
# ============================================================

# Check whether Docker Engine is running.
if ! docker info >/dev/null 2>&1; then

    echo "ERROR: Docker Engine is not running or accessible."
    echo "Start Docker Desktop and try again."
    exit 1

fi

echo "Docker Engine is available."


# ============================================================
# 18. BUILD CLOUD RUN DOCKER IMAGE
# ============================================================

echo ""
echo "Building Cloud Run Docker image..."

# Build using the project's Dockerfile.
# The final dot specifies the project root as the build context.
docker build \
    --file "$DOCKERFILE" \
    --tag "$IMAGE_URI" \
    .

echo "Docker image built successfully."


# ============================================================
# 19. PUSH IMAGE TO ARTIFACT REGISTRY
# ============================================================

echo ""
echo "Pushing Docker image to Artifact Registry..."

docker push "$IMAGE_URI"

echo "Docker image pushed successfully."


# ============================================================
# 20. DEPLOY CLOUD RUN INGESTION SERVICE
# ============================================================

echo ""
echo "Deploying Cloud Run ingestion service..."

# Prepare Cloud Run deployment arguments.
CLOUD_RUN_ARGS=(
    "$SERVICE_NAME"
    "--image=$IMAGE_URI"
    "--region=$REGION"
    "--project=$PROJECT_ID"
    "--platform=managed"
    "--set-env-vars=GCP_PROJECT_ID=$PROJECT_ID,PUBSUB_TOPIC_ID=$TOPIC_NAME,ENABLE_PUBSUB=true"
    "--max-instances=3"
)

# Configure public or authenticated access.
if [[ "$ALLOW_UNAUTHENTICATED" == "true" ]]; then

    CLOUD_RUN_ARGS+=("--allow-unauthenticated")

else

    CLOUD_RUN_ARGS+=("--no-allow-unauthenticated")

fi

# Deploy the Cloud Run service.
gcloud run deploy "${CLOUD_RUN_ARGS[@]}"

echo "Cloud Run deployment completed."


# ============================================================
# 21. RETRIEVE CLOUD RUN SERVICE URL
# ============================================================

# Retrieve the deployed service URL.
SERVICE_URL="$(
    gcloud run services describe "$SERVICE_NAME" \
        --region="$REGION" \
        --project="$PROJECT_ID" \
        --format="value(status.url)"
)"

if [[ -z "$SERVICE_URL" ]]; then

    echo "ERROR: Could not retrieve the Cloud Run service URL."
    exit 1

fi

echo "Cloud Run service URL: $SERVICE_URL"


# ============================================================
# 22. GENERATE DATAFLOW JOB NAME
# ============================================================

# Generate a unique job name using UTC date and time.
JOB_NAME="orders-stream-$(date -u +%Y%m%d-%H%M%S)"

echo "Dataflow job name: $JOB_NAME"


# ============================================================
# 23. START APACHE BEAM STREAMING PIPELINE
# ============================================================

echo ""
echo "Submitting Apache Beam streaming pipeline to Dataflow..."

# The pipeline:
# 1. Reads messages from the Pub/Sub subscription.
# 2. Parses and validates JSON messages.
# 3. Applies business transformations.
# 4. Identifies late-arriving records.
# 5. Applies event-time windows.
# 6. Deduplicates records within each window.
# 7. Writes valid records to BigQuery staging.
# 8. Writes invalid records to the BigQuery error table.

"$PYTHON_CMD" "$PIPELINE_FILE" \
    --mode cloud \
    --input_subscription="projects/$PROJECT_ID/subscriptions/$SUBSCRIPTION_NAME" \
    --output_table="$BQ_OUTPUT_TABLE" \
    --error_table="$BQ_ERROR_TABLE" \
    --runner=DataflowRunner \
    --project="$PROJECT_ID" \
    --region="$REGION" \
    --job_name="$JOB_NAME" \
    --temp_location="$TEMP_LOCATION" \
    --staging_location="$STAGING_LOCATION" \
    --requirements_file="$DATAFLOW_REQUIREMENTS"

echo "Dataflow pipeline submission command returned successfully."


# ============================================================
# 24. DISPLAY FINAL DEPLOYMENT INFORMATION
# ============================================================

echo ""
echo "============================================================"
echo "STREAMING DEPLOYMENT FINISHED"
echo "============================================================"

echo "GCP Project:          $PROJECT_ID"
echo "GCP Region:           $REGION"
echo "Cloud Run Service:    $SERVICE_NAME"
echo "Cloud Run URL:        $SERVICE_URL"
echo "Pub/Sub Schema:       $SCHEMA_NAME"
echo "Pub/Sub Topic:        $TOPIC_NAME"
echo "Pub/Sub Subscription: $SUBSCRIPTION_NAME"
echo "Dataflow Job:         $JOB_NAME"
echo "BigQuery Output:      $BQ_OUTPUT_TABLE"
echo "BigQuery Error Table: $BQ_ERROR_TABLE"

echo ""
echo "IMPORTANT:"
echo "The Dataflow streaming job may continue running."
echo "Check its status in the Google Cloud Dataflow console."
echo "Remember to stop the job when testing is complete."

echo "============================================================"
echo "STREAMING DEPLOYMENT SCRIPT COMPLETED"
echo "============================================================"
