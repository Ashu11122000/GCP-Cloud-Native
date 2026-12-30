
#!/bin/bash

# ============================================================
# FILE: scripts/03_deploy_streaming.sh
# PROJECT: GCP Cloud-Native Data Platform
#
# EXECUTION:
# Windows PowerShell -> Git Bash
#
# ARCHITECTURE:
# Producer -> Cloud Run -> Pub/Sub -> Dataflow -> BigQuery
#
# IMPORTANT:
# - This script can create billable cloud resources.
# - Existing resources are verified and reused where possible.
# - Docker authentication uses the Windows Google Cloud SDK.
# - Existing active Dataflow jobs are checked before submission.
# - SUBMIT_DATAFLOW defaults to false to prevent duplicates.
# ============================================================


# ============================================================
# 1. SCRIPT SAFETY
# ============================================================

set -Eeuo pipefail

trap '
STATUS=$?
echo ""
echo "ERROR: Streaming deployment failed near line $LINENO."
echo "Exit code: $STATUS"
echo "Failed command: $BASH_COMMAND"
exit "$STATUS"
' ERR


# ============================================================
# 2. PROJECT DIRECTORY
# ============================================================

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"

cd "$PROJECT_ROOT"

echo "Project directory: $PROJECT_ROOT"


# ============================================================
# 3. GOOGLE CLOUD CONFIGURATION
# ============================================================

if [[ -n "${APPDATA:-}" ]] && command -v cygpath >/dev/null 2>&1; then

    WINDOWS_GCLOUD_CONFIG="$(cygpath -u "$APPDATA")/gcloud"

    if [[ -d "$WINDOWS_GCLOUD_CONFIG" ]]; then
        export CLOUDSDK_CONFIG="$WINDOWS_GCLOUD_CONFIG"
        echo "Using Windows Google Cloud authentication configuration."
    fi

fi

if [[ -n "${CLOUDSDK_CONFIG:-}" ]]; then
    echo "Google Cloud configuration: $CLOUDSDK_CONFIG"
else
    echo "Using default Google Cloud configuration."
fi


# ============================================================
# 4. WINDOWS GOOGLE CLOUD SDK PATH
# ============================================================

GCLOUD_SDK_BIN=""

if [[ -n "${LOCALAPPDATA:-}" ]] && command -v cygpath >/dev/null 2>&1; then

    WINDOWS_SDK_BIN="$(cygpath -u "$LOCALAPPDATA")/Google/Cloud SDK/google-cloud-sdk/bin"

    if [[ -f "$WINDOWS_SDK_BIN/docker-credential-gcloud.cmd" ]]; then
        GCLOUD_SDK_BIN="$WINDOWS_SDK_BIN"
    fi

fi

# Fallback: locate the SDK using the active gcloud command.
if [[ -z "$GCLOUD_SDK_BIN" ]]; then

    GCLOUD_PATH="$(command -v gcloud || true)"

    if [[ -n "$GCLOUD_PATH" ]]; then

        GCLOUD_DIR="$(dirname "$GCLOUD_PATH")"

        if [[ -f "$GCLOUD_DIR/docker-credential-gcloud.cmd" ]]; then
            GCLOUD_SDK_BIN="$GCLOUD_DIR"
        fi

    fi

fi

if [[ -n "$GCLOUD_SDK_BIN" ]]; then
    export PATH="$GCLOUD_SDK_BIN:$PATH"
    echo "Google Cloud SDK bin: $GCLOUD_SDK_BIN"
else
    echo "WARNING: Windows Google Cloud SDK helper directory was not found."
fi


# ============================================================
# 5. CREATE GIT BASH DOCKER CREDENTIAL WRAPPER
# ============================================================

if [[ -n "$GCLOUD_SDK_BIN" ]] &&
   [[ -f "$GCLOUD_SDK_BIN/docker-credential-gcloud.cmd" ]]; then

    HELPER_SHIM_DIR="${TMPDIR:-/tmp}/gcloud-docker-helper-${USER:-user}"

    mkdir -p "$HELPER_SHIM_DIR"

    GCLOUD_HELPER_CMD="$GCLOUD_SDK_BIN/docker-credential-gcloud.cmd"

    export GCLOUD_HELPER_CMD

    cat > "$HELPER_SHIM_DIR/docker-credential-gcloud" <<'HELPER'
#!/usr/bin/env bash

# Docker credential-helper protocol wrapper.
# Forward arguments and standard input/output to Windows gcloud helper.

set -e

GCLOUD_HELPER_CMD="${GCLOUD_HELPER_CMD:?Google Cloud helper path missing}"

exec "$GCLOUD_HELPER_CMD" "$@"
HELPER

    chmod +x "$HELPER_SHIM_DIR/docker-credential-gcloud"

    export PATH="$HELPER_SHIM_DIR:$PATH"

    hash -r

fi

if ! command -v docker-credential-gcloud >/dev/null 2>&1; then

    echo "ERROR: Docker credential helper wrapper could not be created."
    echo "Expected helper:"
    echo "$GCLOUD_SDK_BIN/docker-credential-gcloud.cmd"
    exit 1

fi

echo "Docker credential helper available:"
command -v docker-credential-gcloud


# ============================================================
# 6. SELECT WINDOWS PYTHON
# ============================================================

PYTHON_CMD=""

if [[ -n "${VIRTUAL_ENV:-}" ]] &&
   [[ -x "$VIRTUAL_ENV/Scripts/python.exe" ]]; then

    PYTHON_CMD="$VIRTUAL_ENV/Scripts/python.exe"

elif [[ -x "$PROJECT_ROOT/.venv/Scripts/python.exe" ]]; then

    PYTHON_CMD="$PROJECT_ROOT/.venv/Scripts/python.exe"

elif [[ -x "$PROJECT_ROOT/venv/Scripts/python.exe" ]]; then

    PYTHON_CMD="$PROJECT_ROOT/venv/Scripts/python.exe"

elif command -v python >/dev/null 2>&1; then

    PYTHON_CMD="$(command -v python)"

elif command -v python3 >/dev/null 2>&1; then

    PYTHON_CMD="$(command -v python3)"

else

    echo "ERROR: Compatible Python interpreter not found."
    echo "Activate your Windows Python virtual environment first."
    exit 1

fi

export CLOUDSDK_PYTHON="$PYTHON_CMD"

echo "Selected Python: $PYTHON_CMD"

"$PYTHON_CMD" --version


# ============================================================
# 7. GCP CONFIGURATION
# ============================================================

PROJECT_ID="bigquery-practice-lab"
REGION="us-central1"

BUCKET_NAME="bigquery-practice-lab-data-lake"

SERVICE_NAME="orders-ingestion-api"

TOPIC_NAME="orders-stream-topic"
SUBSCRIPTION_NAME="orders-stream-sub"
SCHEMA_NAME="orders-event-schema"
SCHEMA_FILE="schemas/order_event.avsc"

REPOSITORY_NAME="orders-platform-repo"
IMAGE_NAME="orders-ingestion-api"

DOCKERFILE="src/cloud_run_producer/Dockerfile"
CLOUD_RUN_MAIN="main.py"
CLOUD_RUN_REQUIREMENTS="requirements-cloud-run.txt"

PIPELINE_FILE="src/dataflow_pipeline/pipeline.py"
DATAFLOW_REQUIREMENTS="requirements-dataflow.txt"

DATASET_NAME="raw"
OUTPUT_TABLE="orders_stream_staging"
ERROR_TABLE="error_records"

BQ_OUTPUT_TABLE="$PROJECT_ID:$DATASET_NAME.$OUTPUT_TABLE"
BQ_ERROR_TABLE="$PROJECT_ID:$DATASET_NAME.$ERROR_TABLE"

TEMP_LOCATION="gs://$BUCKET_NAME/dataflow/temp"
STAGING_LOCATION="gs://$BUCKET_NAME/dataflow/staging"

ALLOW_UNAUTHENTICATED="true"

# Dataflow safety switch.
# false = do not submit a new Dataflow job.
# true  = submit only if no matching active job exists.
SUBMIT_DATAFLOW="${SUBMIT_DATAFLOW:-false}"


# ============================================================
# 8. DISPLAY CONFIGURATION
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
echo "Submit Dataflow:      $SUBMIT_DATAFLOW"


# ============================================================
# 9. VERIFY REQUIRED COMMANDS
# ============================================================

for COMMAND in gcloud bq docker date; do

    if ! command -v "$COMMAND" >/dev/null 2>&1; then
        echo "ERROR: Required command not found: $COMMAND"
        exit 1
    fi

done

echo "Google Cloud CLI: $(command -v gcloud)"
echo "BigQuery CLI:     $(command -v bq)"
echo "Docker:           $(command -v docker)"

echo "Required commands verified."


# ============================================================
# 10. VERIFY PYTHON AND APACHE BEAM
# ============================================================

if ! "$PYTHON_CMD" -c "import sys; print(sys.version)" >/dev/null 2>&1; then
    echo "ERROR: Python interpreter is not working."
    exit 1
fi

if ! "$PYTHON_CMD" -c "import apache_beam" >/dev/null 2>&1; then

    echo "ERROR: Apache Beam is not installed."
    echo "Selected interpreter: $PYTHON_CMD"
    echo "Install dependencies using:"
    echo "python -m pip install -r requirements-dataflow.txt"
    exit 1

fi

"$PYTHON_CMD" -c \
    "import apache_beam; print('Apache Beam version:', apache_beam.__version__)"

echo "Python and Apache Beam verified."


# ============================================================
# 11. VERIFY BIGQUERY CLI
# ============================================================

echo ""
echo "Checking BigQuery CLI..."

bq version

echo "BigQuery CLI verified."


# ============================================================
# 12. VERIFY LOCAL FILES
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
        echo "ERROR: Required file not found: $FILE"
        exit 1
    fi

    echo "Verified: $FILE"

done

echo "All required project files are available."


# ============================================================
# 13. VERIFY GOOGLE CLOUD AUTHENTICATION
# ============================================================

ACTIVE_ACCOUNT="$(
    gcloud auth list \
        --filter="status:ACTIVE" \
        --format="value(account)"
)"

if [[ -z "$ACTIVE_ACCOUNT" ]]; then
    echo "ERROR: No active Google Cloud account found."
    echo "Run: gcloud auth login"
    exit 1
fi

if ! gcloud auth print-access-token >/dev/null 2>&1; then
    echo "ERROR: Google Cloud authentication failed."
    exit 1
fi

echo "Google Cloud authentication verified."
echo "Active account: $ACTIVE_ACCOUNT"


# ============================================================
# 14. VERIFY GCP PROJECT
# ============================================================

gcloud projects describe "$PROJECT_ID" \
    --project="$PROJECT_ID" \
    >/dev/null

gcloud config set project "$PROJECT_ID" --quiet
gcloud config set compute/region "$REGION" --quiet
gcloud config set run/region "$REGION" --quiet

ACTIVE_PROJECT="$(gcloud config get-value project 2>/dev/null)"

if [[ "$ACTIVE_PROJECT" != "$PROJECT_ID" ]]; then
    echo "ERROR: Incorrect active GCP project."
    exit 1
fi

echo "GCP project verified: $ACTIVE_PROJECT"


# ============================================================
# 15. VERIFY CLOUD STORAGE
# ============================================================

if ! gcloud storage buckets describe \
    "gs://$BUCKET_NAME" \
    --project="$PROJECT_ID" \
    >/dev/null 2>&1; then

    echo "ERROR: GCS bucket is missing or inaccessible."
    exit 1

fi

echo "Cloud Storage bucket verified."


# ============================================================
# 16. VERIFY BIGQUERY DATASET AND TABLES
# ============================================================

if ! bq \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show --dataset "$PROJECT_ID:$DATASET_NAME" \
    >/dev/null 2>&1; then

    echo "ERROR: BigQuery dataset does not exist: $DATASET_NAME"
    exit 1

fi

if ! bq \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show "$BQ_OUTPUT_TABLE" \
    >/dev/null 2>&1; then

    echo "ERROR: Streaming staging table does not exist."
    echo "$BQ_OUTPUT_TABLE"
    exit 1

fi

if ! bq \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show "$BQ_ERROR_TABLE" \
    >/dev/null 2>&1; then

    echo "ERROR: Error table does not exist."
    echo "$BQ_ERROR_TABLE"
    exit 1

fi

echo "BigQuery dataset and tables verified."


# ============================================================
# 17. CREATE OR VERIFY PUB/SUB SCHEMA
# ============================================================

if ! gcloud pubsub schemas describe "$SCHEMA_NAME" \
    --project="$PROJECT_ID" \
    >/dev/null 2>&1; then

    echo "Creating Pub/Sub Avro schema..."

    gcloud pubsub schemas create "$SCHEMA_NAME" \
        --type=avro \
        --definition-file="$SCHEMA_FILE" \
        --project="$PROJECT_ID"

    echo "Pub/Sub Avro schema created."

else

    echo "Pub/Sub Avro schema already exists."

fi


# ============================================================
# 18. CREATE OR VERIFY PUB/SUB TOPIC
# ============================================================

if ! gcloud pubsub topics describe "$TOPIC_NAME" \
    --project="$PROJECT_ID" \
    >/dev/null 2>&1; then

    echo "Creating schema-bound Pub/Sub topic..."

    gcloud pubsub topics create "$TOPIC_NAME" \
        --schema="$SCHEMA_NAME" \
        --message-encoding=JSON \
        --project="$PROJECT_ID"

else

    echo "Pub/Sub topic already exists."

fi

TOPIC_SCHEMA="$(
    gcloud pubsub topics describe "$TOPIC_NAME" \
        --project="$PROJECT_ID" \
        --format="value(schemaSettings.schema)"
)"

if [[ "$TOPIC_SCHEMA" != *"/schemas/$SCHEMA_NAME" ]]; then

    echo "ERROR: Expected Pub/Sub schema is not attached."
    echo "Existing schema: $TOPIC_SCHEMA"
    exit 1

fi

TOPIC_ENCODING="$(
    gcloud pubsub topics describe "$TOPIC_NAME" \
        --project="$PROJECT_ID" \
        --format="value(schemaSettings.encoding)"
)"

if [[ "${TOPIC_ENCODING^^}" != "JSON" ]]; then

    echo "ERROR: Pub/Sub topic is not using JSON encoding."
    echo "Existing encoding: $TOPIC_ENCODING"
    exit 1

fi

echo "Pub/Sub schema and topic verified."


# ============================================================
# 19. CREATE OR VERIFY PUB/SUB SUBSCRIPTION
# ============================================================

if ! gcloud pubsub subscriptions describe "$SUBSCRIPTION_NAME" \
    --project="$PROJECT_ID" \
    >/dev/null 2>&1; then

    echo "Creating Pub/Sub subscription..."

    gcloud pubsub subscriptions create "$SUBSCRIPTION_NAME" \
        --topic="$TOPIC_NAME" \
        --project="$PROJECT_ID"

else

    echo "Pub/Sub subscription already exists."

fi

SUBSCRIPTION_TOPIC="$(
    gcloud pubsub subscriptions describe "$SUBSCRIPTION_NAME" \
        --project="$PROJECT_ID" \
        --format="value(topic)"
)"

EXPECTED_TOPIC="projects/$PROJECT_ID/topics/$TOPIC_NAME"

if [[ "$SUBSCRIPTION_TOPIC" != "$EXPECTED_TOPIC" ]]; then

    echo "ERROR: Subscription points to an unexpected topic."
    echo "Existing topic: $SUBSCRIPTION_TOPIC"
    exit 1

fi

echo "Pub/Sub subscription verified."


# ============================================================
# 20. CREATE OR VERIFY ARTIFACT REGISTRY
# ============================================================

echo ""
echo "Checking Artifact Registry repository..."

REPOSITORY_EXISTS=false

# First attempt: describe the existing repository.
if gcloud artifacts repositories describe "$REPOSITORY_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID" \
    >/dev/null 2>&1; then

    REPOSITORY_EXISTS=true
    echo "Artifact Registry repository already exists."

else

    echo "Repository was not found by the initial check."
    echo "Attempting repository creation..."

    # Create the repository if it is genuinely missing.
    if gcloud artifacts repositories create "$REPOSITORY_NAME" \
        --repository-format=docker \
        --location="$REGION" \
        --description="Repository for orders ingestion API" \
        --project="$PROJECT_ID"; then

        REPOSITORY_EXISTS=true
        echo "Artifact Registry repository created successfully."

    else

        echo "Repository creation returned an error."
        echo "Checking whether the repository now exists..."

        # Handles ALREADY_EXISTS and creation races.
        if gcloud artifacts repositories describe "$REPOSITORY_NAME" \
            --location="$REGION" \
            --project="$PROJECT_ID" \
            >/dev/null 2>&1; then

            REPOSITORY_EXISTS=true
            echo "Repository exists. Continuing deployment."

        else

            echo "ERROR: Artifact Registry repository could not be created or verified."
            echo "Repository: $REPOSITORY_NAME"
            echo "Region: $REGION"
            exit 1

        fi

    fi

fi

if [[ "$REPOSITORY_EXISTS" != "true" ]]; then
    echo "ERROR: Artifact Registry repository verification failed."
    exit 1
fi

REPOSITORY_FORMAT="$(
    gcloud artifacts repositories describe "$REPOSITORY_NAME" \
        --location="$REGION" \
        --project="$PROJECT_ID" \
        --format="value(format)"
)"

if [[ "${REPOSITORY_FORMAT^^}" != "DOCKER" ]]; then

    echo "ERROR: Artifact Registry repository is not Docker format."
    echo "Detected format: $REPOSITORY_FORMAT"
    exit 1

fi

echo "Artifact Registry repository verified."
echo "Repository: $REPOSITORY_NAME"
echo "Format: $REPOSITORY_FORMAT"
echo "Region: $REGION"


# ============================================================
# 21. CONFIGURE DOCKER AUTHENTICATION
# ============================================================

echo ""
echo "Configuring Docker authentication..."

gcloud auth configure-docker "$REGION-docker.pkg.dev" --quiet

if ! command -v docker-credential-gcloud >/dev/null 2>&1; then

    echo "ERROR: Docker credential helper is unavailable."
    exit 1

fi

echo "Docker credential helper:"
command -v docker-credential-gcloud


# ============================================================
# 22. VERIFY DOCKER ENGINE
# ============================================================

if ! docker info >/dev/null 2>&1; then

    echo "ERROR: Docker Engine is unavailable."
    echo "Start Docker Desktop and retry."
    exit 1

fi

echo "Docker Engine verified."


# ============================================================
# 23. BUILD AND PUSH IMAGE
# ============================================================

IMAGE_TAG="$(date -u +%Y%m%d%H%M%S)"

IMAGE_URI="$REGION-docker.pkg.dev/$PROJECT_ID/$REPOSITORY_NAME/$IMAGE_NAME:$IMAGE_TAG"

echo "Docker image URI: $IMAGE_URI"

echo ""
echo "Building Cloud Run Docker image..."

docker build \
    --file "$DOCKERFILE" \
    --tag "$IMAGE_URI" \
    .

echo "Docker image built successfully."

echo ""
echo "Pushing Docker image..."

docker push "$IMAGE_URI"

echo "Docker image pushed successfully."


# ============================================================
# 24. DEPLOY CLOUD RUN
# ============================================================

echo ""
echo "Deploying Cloud Run ingestion service..."

CLOUD_RUN_ARGS=(
    "$SERVICE_NAME"
    "--image=$IMAGE_URI"
    "--region=$REGION"
    "--project=$PROJECT_ID"
    "--platform=managed"
    "--set-env-vars=GCP_PROJECT_ID=$PROJECT_ID,PUBSUB_TOPIC_ID=$TOPIC_NAME,ENABLE_PUBSUB=true"
    "--max-instances=3"
)

if [[ "$ALLOW_UNAUTHENTICATED" == "true" ]]; then
    CLOUD_RUN_ARGS+=("--allow-unauthenticated")
else
    CLOUD_RUN_ARGS+=("--no-allow-unauthenticated")
fi

gcloud run deploy "${CLOUD_RUN_ARGS[@]}"

echo "Cloud Run deployment completed."


# ============================================================
# 25. VERIFY CLOUD RUN URL
# ============================================================

SERVICE_URL="$(
    gcloud run services describe "$SERVICE_NAME" \
        --region="$REGION" \
        --project="$PROJECT_ID" \
        --format="value(status.url)"
)"

if [[ -z "$SERVICE_URL" ]]; then
    echo "ERROR: Cloud Run service URL could not be retrieved."
    exit 1
fi

echo "Cloud Run service URL: $SERVICE_URL"


# ============================================================
# 26. CHECK EXISTING DATAFLOW JOB
# ============================================================

echo ""
echo "Checking for existing active streaming jobs..."

ACTIVE_JOB_NAMES="$(
    gcloud dataflow jobs list \
        --project="$PROJECT_ID" \
        --region="$REGION" \
        --status=active \
        --format="value(name)"
)"

EXISTING_STREAM_JOB=""

while IFS= read -r JOB; do

    if [[ "$JOB" == orders-stream-* ]]; then
        EXISTING_STREAM_JOB="$JOB"
        break
    fi

done <<< "$ACTIVE_JOB_NAMES"


# ============================================================
# 27. SUBMIT DATAFLOW ONLY WHEN REQUESTED
# ============================================================

JOB_NAME=""

if [[ "$SUBMIT_DATAFLOW" != "true" ]]; then

    echo ""
    echo "Dataflow submission skipped."
    echo "SUBMIT_DATAFLOW is not set to true."

    if [[ -n "$EXISTING_STREAM_JOB" ]]; then
        echo "Existing active streaming job: $EXISTING_STREAM_JOB"
    else
        echo "No active orders streaming job was detected."
    fi

elif [[ -n "$EXISTING_STREAM_JOB" ]]; then

    echo ""
    echo "Dataflow submission skipped."
    echo "An active orders streaming job already exists:"
    echo "$EXISTING_STREAM_JOB"
    echo "Stop or drain it before intentionally submitting another job."

else

    JOB_NAME="orders-stream-$(date -u +%Y%m%d-%H%M%S)"

    echo ""
    echo "Submitting Apache Beam pipeline..."
    echo "Dataflow job name: $JOB_NAME"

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

    echo "Dataflow submission command returned successfully."

fi


# ============================================================
# 28. FINAL DEPLOYMENT SUMMARY
# ============================================================

echo ""
echo "============================================================"
echo "STREAMING DEPLOYMENT SUMMARY"
echo "============================================================"

echo "GCP Project:          $PROJECT_ID"
echo "GCP Region:           $REGION"
echo "Cloud Run Service:    $SERVICE_NAME"
echo "Cloud Run URL:        $SERVICE_URL"
echo "Pub/Sub Schema:       $SCHEMA_NAME"
echo "Pub/Sub Topic:        $TOPIC_NAME"
echo "Pub/Sub Subscription: $SUBSCRIPTION_NAME"
echo "BigQuery Output:      $BQ_OUTPUT_TABLE"
echo "BigQuery Error Table: $BQ_ERROR_TABLE"

if [[ -n "$JOB_NAME" ]]; then
    echo "New Dataflow Job:     $JOB_NAME"
elif [[ -n "$EXISTING_STREAM_JOB" ]]; then
    echo "Existing Dataflow:    $EXISTING_STREAM_JOB"
else
    echo "Dataflow:             No new job submitted"
fi

echo ""
echo "IMPORTANT:"
echo "Dataflow streaming jobs may continue running."
echo "Verify the job in the Dataflow console."
echo "Drain or stop it when testing is complete."

echo ""
echo "============================================================"
echo "STREAMING DEPLOYMENT SCRIPT COMPLETED"
echo "============================================================"
