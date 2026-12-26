
#!/bin/bash

# ============================================================
# PURPOSE
# ============================================================
# 1. Validate the local environment and existing GCP resources.
# 2. Create or verify Pub/Sub schema, topic and subscription.
# 3. Create dedicated Cloud Run and Dataflow service accounts.
# 4. Configure IAM permissions.
# 5. Build and push the Cloud Run Docker image.
# 6. Deploy the FastAPI application to Cloud Run.
# 7. Optionally submit the Apache Beam streaming pipeline.
#
# IMPORTANT:
# This script performs real Google Cloud operations.
#
# Cloud Run, Artifact Registry, BigQuery and Dataflow can incur
# charges. A streaming Dataflow job can run continuously.
#
# Type DEPLOY to begin.
# Type START_DATAFLOW separately to submit the Dataflow job.
# ============================================================


# ============================================================
# 0. SCRIPT SAFETY SETTINGS
# ============================================================

set -Eeuo pipefail

# Configure Google Cloud CLI and BigQuery CLI to use
# the actual Windows Python executable.

PYTHON_EXECUTABLE="$(python -c 'import sys; print(sys.executable)')"

if [[ -z "$PYTHON_EXECUTABLE" || ! -f "$PYTHON_EXECUTABLE" ]]; then
    echo "ERROR: Could not locate the active Python executable."
    exit 1
fi

CLOUDSDK_PYTHON="$(cygpath -w "$PYTHON_EXECUTABLE")"
export CLOUDSDK_PYTHON

echo "Google Cloud CLI Python: $CLOUDSDK_PYTHON"

# Display the line number when an unexpected command fails.
trap 'status=$?; echo "ERROR: Deployment failed near line $LINENO (exit code: $status)."; exit "$status"' ERR

# Temporary file is created later, after checking mktemp.
SCHEMA_TEMP_FILE=""

# Remove temporary files when the script exits.
cleanup() {
    if [[ -n "$SCHEMA_TEMP_FILE" && -f "$SCHEMA_TEMP_FILE" ]]; then
        rm -f "$SCHEMA_TEMP_FILE"
    fi
}

trap cleanup EXIT


# ============================================================
# 1. GCP PROJECT CONFIGURATION
# ============================================================

PROJECT_ID="bigquery-practice-lab"
REGION="us-central1"

# Existing Cloud Storage data lake.
BUCKET_NAME="bigquery-practice-lab-data-lake"

# Cloud Run service.
SERVICE_NAME="orders-ingestion-api"

# Pub/Sub resources.
TOPIC_NAME="orders-stream-topic"
SUBSCRIPTION_NAME="orders-stream-sub"
SCHEMA_NAME="orders-event-schema"

# Local Avro schema.
SCHEMA_FILE="schemas/order_event.avsc"

# Artifact Registry.
REPOSITORY_NAME="orders-platform-repo"
IMAGE_NAME="orders-ingestion-api"

# BigQuery resources.
DATASET_NAME="raw"
OUTPUT_TABLE="orders_stream_staging"
ERROR_TABLE="error_records"

# Fully qualified BigQuery table identifiers.
BQ_OUTPUT_TABLE="$PROJECT_ID:$DATASET_NAME.$OUTPUT_TABLE"
BQ_ERROR_TABLE="$PROJECT_ID:$DATASET_NAME.$ERROR_TABLE"

# Fully qualified Pub/Sub resource identifiers.
TOPIC_RESOURCE="projects/$PROJECT_ID/topics/$TOPIC_NAME"
SUBSCRIPTION_RESOURCE="projects/$PROJECT_ID/subscriptions/$SUBSCRIPTION_NAME"


# ============================================================
# 2. SERVICE ACCOUNT CONFIGURATION
# ============================================================

# Dedicated Cloud Run runtime identity.
CLOUD_RUN_SA_NAME="orders-cloud-run-sa"

# Dedicated Dataflow worker identity.
DATAFLOW_SA_NAME="orders-dataflow-sa"

# Complete service account email addresses.
CLOUD_RUN_SA="$CLOUD_RUN_SA_NAME@$PROJECT_ID.iam.gserviceaccount.com"
DATAFLOW_SA="$DATAFLOW_SA_NAME@$PROJECT_ID.iam.gserviceaccount.com"


# ============================================================
# 3. LOCAL DEPENDENCIES AND DEPLOYMENT SETTINGS
# ============================================================

# Cloud Run dependencies.
CLOUD_RUN_REQUIREMENTS="requirements-cloud-run.txt"

# Dataflow dependencies.
DATAFLOW_REQUIREMENTS="requirements-dataflow.txt"

# Dockerfile and Python source files.
DOCKERFILE="src/cloud_run_producer/Dockerfile"
CLOUD_RUN_MAIN="src/cloud_run_producer/main.py"
DATAFLOW_PIPELINE="src/dataflow_pipeline/pipeline.py"

# Python for Cloud Run source validation.
CLOUD_RUN_PYTHON="python"

# Previously tested isolated Dataflow environment.
DATAFLOW_PYTHON="./.venv-dataflow-test/Scripts/python.exe"

# Cloud Run scaling configuration.
CLOUD_RUN_MAX_INSTANCES=2
CLOUD_RUN_MIN_INSTANCES=0

# Cloud Run resource configuration.
CLOUD_RUN_MEMORY="512Mi"
CLOUD_RUN_CPU=1

# Dataflow scaling configuration.
DATAFLOW_MAX_WORKERS=1
DATAFLOW_MACHINE_TYPE="e2-standard-2"
DATAFLOW_DISK_SIZE_GB=30

# Cloud Run authentication.
# false = Authentication required.
# true  = Public access.
ALLOW_UNAUTHENTICATED="false"


# ============================================================
# 4. DISPLAY CONFIGURATION
# ============================================================

echo
echo "============================================================"
echo "ORDERS STREAMING DEPLOYMENT"
echo "============================================================"

echo "Project:                    $PROJECT_ID"
echo "Region:                     $REGION"
echo "Cloud Storage bucket:       $BUCKET_NAME"
echo "Cloud Run service:          $SERVICE_NAME"
echo "Cloud Run service account:  $CLOUD_RUN_SA"
echo "Dataflow service account:   $DATAFLOW_SA"
echo "Pub/Sub schema:             $SCHEMA_NAME"
echo "Pub/Sub topic:              $TOPIC_NAME"
echo "Pub/Sub subscription:       $SUBSCRIPTION_NAME"
echo "BigQuery output:            $BQ_OUTPUT_TABLE"
echo "BigQuery errors:            $BQ_ERROR_TABLE"
echo "Cloud Run max instances:    $CLOUD_RUN_MAX_INSTANCES"
echo "Cloud Run min instances:    $CLOUD_RUN_MIN_INSTANCES"
echo "Dataflow max workers:       $DATAFLOW_MAX_WORKERS"
echo "Dataflow machine:           $DATAFLOW_MACHINE_TYPE"
echo "Anonymous Cloud Run access: $ALLOW_UNAUTHENTICATED"

echo "============================================================"
echo
echo "WARNING: This script will create or modify GCP resources."
echo "It will build and deploy a Cloud Run container."
echo
echo "Type DEPLOY to continue. Any other input will cancel."

read -r -p "Confirmation: " DEPLOY_CONFIRMATION

if [[ "$DEPLOY_CONFIRMATION" != "DEPLOY" ]]; then
    echo "Deployment cancelled. No GCP deployment operations were started."
    exit 0
fi


# ============================================================
# 5. CHECK REQUIRED LOCAL COMMANDS
# ============================================================

# Verify Google Cloud CLI.
if ! command -v gcloud >/dev/null 2>&1; then
    echo "ERROR: gcloud is not installed."
    exit 1
fi

# Verify BigQuery CLI.
if ! command -v bq >/dev/null 2>&1; then
    echo "ERROR: BigQuery CLI is not installed."
    exit 1
fi

# Verify Docker.
if ! command -v docker >/dev/null 2>&1; then
    echo "ERROR: Docker is not installed."
    exit 1
fi

# Verify Cloud Run Python.
if ! command -v "$CLOUD_RUN_PYTHON" >/dev/null 2>&1; then
    echo "ERROR: Cloud Run Python is not available."
    exit 1
fi

# Verify required shell utilities.
for TOOL in mktemp grep date; do
    if ! command -v "$TOOL" >/dev/null 2>&1; then
        echo "ERROR: Required command is missing: $TOOL"
        exit 1
    fi
done

# Verify that Docker Engine is running.
if ! docker info >/dev/null 2>&1; then
    echo "ERROR: Docker Engine is not running."
    echo "Start Docker Desktop and try again."
    exit 1
fi

echo "Required local commands are available."
echo "Docker Engine is running."


# ============================================================
# 6. CHECK REQUIRED PROJECT FILES
# ============================================================

# Check Cloud Run requirements.
if [[ ! -f "$CLOUD_RUN_REQUIREMENTS" ]]; then
    echo "ERROR: Missing $CLOUD_RUN_REQUIREMENTS"
    exit 1
fi

# Check Dataflow requirements.
if [[ ! -f "$DATAFLOW_REQUIREMENTS" ]]; then
    echo "ERROR: Missing $DATAFLOW_REQUIREMENTS"
    exit 1
fi

# Check Cloud Run source.
if [[ ! -f "$CLOUD_RUN_MAIN" ]]; then
    echo "ERROR: Missing $CLOUD_RUN_MAIN"
    exit 1
fi

# Check Dockerfile.
if [[ ! -f "$DOCKERFILE" ]]; then
    echo "ERROR: Missing $DOCKERFILE"
    exit 1
fi

# Check Dataflow source.
if [[ ! -f "$DATAFLOW_PIPELINE" ]]; then
    echo "ERROR: Missing $DATAFLOW_PIPELINE"
    exit 1
fi

# Check Pub/Sub schema.
if [[ ! -f "$SCHEMA_FILE" ]]; then
    echo "ERROR: Missing $SCHEMA_FILE"
    exit 1
fi

# Check isolated Dataflow Python environment.
if [[ ! -x "$DATAFLOW_PYTHON" ]]; then
    echo "ERROR: Dataflow Python environment was not found:"
    echo "$DATAFLOW_PYTHON"
    exit 1
fi

# Compile Cloud Run source.
"$CLOUD_RUN_PYTHON" -m py_compile "$CLOUD_RUN_MAIN"

# Compile Dataflow source.
"$DATAFLOW_PYTHON" -m py_compile "$DATAFLOW_PIPELINE"

echo "Required project files verified."
echo "Python compilation passed."


# ============================================================
# 7. CHECK PYTHON AND APACHE BEAM VERSIONS
# ============================================================

# Read the isolated Dataflow Python version.
DATAFLOW_PYTHON_VERSION=$(
    "$DATAFLOW_PYTHON" -c \
        'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")'
)

# Read the installed Apache Beam version.
DATAFLOW_BEAM_VERSION=$(
    "$DATAFLOW_PYTHON" -c \
        'import apache_beam as beam; print(beam.__version__)'
)

echo "Dataflow Python version: $DATAFLOW_PYTHON_VERSION"
echo "Apache Beam version:    $DATAFLOW_BEAM_VERSION"

# Verify the expected Beam version for this project.
if [[ "$DATAFLOW_BEAM_VERSION" != "2.78.0" ]]; then
    echo "ERROR: Expected Apache Beam 2.78.0."
    echo "Installed version: $DATAFLOW_BEAM_VERSION"
    exit 1
fi

# The tested Beam 2.78.0 environment supports Python 3.11-3.14.
case "$DATAFLOW_PYTHON_VERSION" in
    3.11|3.12|3.13|3.14)
        echo "Dataflow Python version is supported by Beam 2.78.0."
        ;;
    *)
        echo "ERROR: Unexpected Dataflow Python version."
        exit 1
        ;;
esac


# ============================================================
# 8. CHECK GCP AUTHENTICATION AND PROJECT
# ============================================================

# Find the currently active authenticated account.
ACTIVE_ACCOUNT=$(
    gcloud auth list \
        --filter="status:ACTIVE" \
        --format="value(account)"
)

# Stop if no account is authenticated.
if [[ -z "$ACTIVE_ACCOUNT" ]]; then
    echo "ERROR: No active GCP account found."
    echo "Run: gcloud auth login"
    exit 1
fi

# Determine the IAM member type.
if [[ "$ACTIVE_ACCOUNT" == *.gserviceaccount.com ]]; then
    ACTIVE_MEMBER="serviceAccount:$ACTIVE_ACCOUNT"
else
    ACTIVE_MEMBER="user:$ACTIVE_ACCOUNT"
fi

# Verify project access.
gcloud projects describe "$PROJECT_ID" >/dev/null

# Configure the active project and region.
gcloud config set project "$PROJECT_ID"
gcloud config set compute/region "$REGION"
gcloud config set run/region "$REGION"

# Retrieve the project number.
PROJECT_NUMBER=$(
    gcloud projects describe "$PROJECT_ID" \
        --format="value(projectNumber)"
)

if [[ -z "$PROJECT_NUMBER" ]]; then
    echo "ERROR: Could not retrieve the project number."
    exit 1
fi

# Google-managed service agent identities.
DATAFLOW_SERVICE_AGENT="service-$PROJECT_NUMBER@dataflow-service-producer-prod.iam.gserviceaccount.com"

COMPUTE_SERVICE_AGENT="service-$PROJECT_NUMBER@compute-system.iam.gserviceaccount.com"

echo "Authenticated account: $ACTIVE_ACCOUNT"
echo "Project number: $PROJECT_NUMBER"
echo "Project access verified."


# ============================================================
# 9. VERIFY GOOGLE-MANAGED SERVICE AGENT ROLES
# ============================================================

# Inspect project-level IAM role bindings.
DATAFLOW_AGENT_ROLES=$(
    gcloud projects get-iam-policy "$PROJECT_ID" \
        --flatten="bindings[].members" \
        --filter="bindings.members:$DATAFLOW_SERVICE_AGENT" \
        --format="value(bindings.role)"
)

COMPUTE_AGENT_ROLES=$(
    gcloud projects get-iam-policy "$PROJECT_ID" \
        --flatten="bindings[].members" \
        --filter="bindings.members:$COMPUTE_SERVICE_AGENT" \
        --format="value(bindings.role)"
)

# Verify the Dataflow service agent role.
if ! grep -Fxq "roles/dataflow.serviceAgent" <<< "$DATAFLOW_AGENT_ROLES"; then
    echo "ERROR: Dataflow service agent role is missing."
    exit 1
fi

# Verify the Compute service agent role.
if ! grep -Fxq "roles/compute.serviceAgent" <<< "$COMPUTE_AGENT_ROLES"; then
    echo "ERROR: Compute service agent role is missing."
    exit 1
fi

echo "Dataflow service agent role verified."
echo "Compute service agent role verified."


# ============================================================
# 10. VERIFY CLOUD STORAGE BUCKET
# ============================================================

gcloud storage buckets describe \
    "gs://$BUCKET_NAME" \
    --project="$PROJECT_ID" >/dev/null

echo "Cloud Storage bucket verified."


# ============================================================
# 11. VERIFY BIGQUERY DATASET AND TABLES
# ============================================================

# Verify the raw dataset.
bq --project_id="$PROJECT_ID" \
   --location="$REGION" \
   show --dataset "$PROJECT_ID:$DATASET_NAME" >/dev/null

# Verify the streaming staging table.
bq --project_id="$PROJECT_ID" \
   show "$BQ_OUTPUT_TABLE" >/dev/null

# Verify the error table.
bq --project_id="$PROJECT_ID" \
   show "$BQ_ERROR_TABLE" >/dev/null

echo "BigQuery dataset and tables verified."


# ============================================================
# 12. CREATE OR VERIFY SERVICE ACCOUNTS
# ============================================================

create_service_account() {

    local SA_NAME="$1"
    local SA_EMAIL="$2"
    local DISPLAY_NAME="$3"
    local ALL_SERVICE_ACCOUNTS
    local DISABLED_STATUS

    # List service accounts.
    # If listing fails, set -e stops the script instead of
    # incorrectly assuming that the account does not exist.
    ALL_SERVICE_ACCOUNTS=$(
        gcloud iam service-accounts list \
            --project="$PROJECT_ID" \
            --format="value(email)"
    )

    # Check whether the requested account exists.
    if grep -Fxq "$SA_EMAIL" <<< "$ALL_SERVICE_ACCOUNTS"; then

        echo "Service account already exists: $SA_EMAIL"

        # Verify that the existing account is enabled.
        DISABLED_STATUS=$(
            gcloud iam service-accounts describe "$SA_EMAIL" \
                --project="$PROJECT_ID" \
                --format="value(disabled)"
        )

        if [[ "${DISABLED_STATUS,,}" == "true" ]]; then
            echo "ERROR: Service account is disabled: $SA_EMAIL"
            exit 1
        fi

    else

        # Create the dedicated service account.
        gcloud iam service-accounts create "$SA_NAME" \
            --display-name="$DISPLAY_NAME" \
            --project="$PROJECT_ID"

        echo "Created service account: $SA_EMAIL"

    fi
}

# Create or verify Cloud Run runtime identity.
create_service_account \
    "$CLOUD_RUN_SA_NAME" \
    "$CLOUD_RUN_SA" \
    "Orders Cloud Run Publisher"

# Create or verify Dataflow worker identity.
create_service_account \
    "$DATAFLOW_SA_NAME" \
    "$DATAFLOW_SA" \
    "Orders Dataflow Worker"

echo "Dedicated service accounts verified."


# ============================================================
# 13. CREATE TEMPORARY SCHEMA FILE
# ============================================================

SCHEMA_TEMP_FILE="$(mktemp)"

echo "Temporary schema file created."


# ============================================================
# 14. VERIFY PUB/SUB AVRO SCHEMA
# ============================================================

if gcloud pubsub schemas describe "$SCHEMA_NAME" \
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    echo "Pub/Sub schema already exists."

    # Retrieve the remote schema definition as JSON.
    gcloud pubsub schemas describe "$SCHEMA_NAME" \
        --project="$PROJECT_ID" \
        --format=json > "$SCHEMA_TEMP_FILE"

    # Compare schema structure while ignoring documentation.
    "$CLOUD_RUN_PYTHON" - "$SCHEMA_FILE" "$SCHEMA_TEMP_FILE" <<'PY'
import json
import sys


def remove_documentation(value):
    """Remove Avro documentation fields recursively."""

    if isinstance(value, dict):
        return {
            key: remove_documentation(item)
            for key, item in value.items()
            if key != "doc"
        }

    if isinstance(value, list):
        return [
            remove_documentation(item)
            for item in value
        ]

    return value


local_file = sys.argv[1]
remote_file = sys.argv[2]

# Read the local Avro schema.
with open(local_file, "r", encoding="utf-8") as file:
    local_schema = json.load(file)

# Read the remote Pub/Sub schema document.
with open(remote_file, "r", encoding="utf-8") as file:
    remote_document = json.load(file)

# The Pub/Sub schema definition is stored as a JSON string.
remote_definition = remote_document.get("definition")

if not remote_definition:
    raise SystemExit(
        "ERROR: Existing Pub/Sub schema has no definition."
    )

# Parse the remote Avro definition.
remote_schema = json.loads(remote_definition)

# Remove documentation before comparing structures.
local_normalized = remove_documentation(local_schema)
remote_normalized = remove_documentation(remote_schema)

# Stop if the actual schema structures differ.
if local_normalized != remote_normalized:
    raise SystemExit(
        "ERROR: Local and remote Avro schema structures differ. "
        "Review the definitions before deployment."
    )

print("Local and remote Avro schema structures match.")
print("Documentation differences were ignored.")
PY

else

    # Create the schema only if it does not already exist.
    gcloud pubsub schemas create "$SCHEMA_NAME" \
        --type=avro \
        --definition-file="$SCHEMA_FILE" \
        --project="$PROJECT_ID"

    echo "Pub/Sub Avro schema created."

fi


# ============================================================
# 15. CREATE OR VERIFY PUB/SUB TOPIC
# ============================================================

if gcloud pubsub topics describe "$TOPIC_NAME" \
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    # Retrieve the topic's attached schema.
    TOPIC_SCHEMA=$(
        gcloud pubsub topics describe "$TOPIC_NAME" \
            --project="$PROJECT_ID" \
            --format="value(schemaSettings.schema)"
    )

    # Retrieve the message encoding.
    TOPIC_ENCODING=$(
        gcloud pubsub topics describe "$TOPIC_NAME" \
            --project="$PROJECT_ID" \
            --format="value(schemaSettings.encoding)"
    )

    # Verify the schema attachment.
    if [[ "$TOPIC_SCHEMA" != *"/schemas/$SCHEMA_NAME" ]]; then
        echo "ERROR: Existing topic has an unexpected schema."
        echo "Expected schema: $SCHEMA_NAME"
        echo "Actual schema: $TOPIC_SCHEMA"
        exit 1
    fi

    # Verify JSON encoding.
    if [[ "${TOPIC_ENCODING^^}" != "JSON" ]]; then
        echo "ERROR: Existing topic does not use JSON encoding."
        echo "Actual encoding: $TOPIC_ENCODING"
        exit 1
    fi

    echo "Existing Pub/Sub topic verified."

else

    # Create a topic attached to the Avro schema.
    gcloud pubsub topics create "$TOPIC_NAME" \
        --schema="$SCHEMA_NAME" \
        --message-encoding=JSON \
        --project="$PROJECT_ID"

    echo "Pub/Sub topic created."

fi


# ============================================================
# 16. CREATE OR VERIFY PUB/SUB SUBSCRIPTION
# ============================================================

if gcloud pubsub subscriptions describe "$SUBSCRIPTION_NAME" \
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    # Retrieve the subscription's topic.
    SUBSCRIPTION_TOPIC=$(
        gcloud pubsub subscriptions describe "$SUBSCRIPTION_NAME" \
            --project="$PROJECT_ID" \
            --format="value(topic)"
    )

    # Verify the topic connection.
    if [[ "$SUBSCRIPTION_TOPIC" != "$TOPIC_RESOURCE" ]]; then
        echo "ERROR: Subscription is connected to another topic."
        echo "Expected: $TOPIC_RESOURCE"
        echo "Actual: $SUBSCRIPTION_TOPIC"
        exit 1
    fi

    echo "Existing Pub/Sub subscription verified."

else

    # Create a pull subscription for the Dataflow pipeline.
    gcloud pubsub subscriptions create "$SUBSCRIPTION_NAME" \
        --topic="$TOPIC_NAME" \
        --project="$PROJECT_ID"

    echo "Pub/Sub subscription created."

fi


# ============================================================
# 17. CONFIGURE CLOUD RUN IAM PERMISSIONS
# ============================================================

# Allow the Cloud Run runtime account to publish messages
# to the specific Pub/Sub topic.
gcloud pubsub topics add-iam-policy-binding "$TOPIC_NAME" \
    --project="$PROJECT_ID" \
    --member="serviceAccount:$CLOUD_RUN_SA" \
    --role="roles/pubsub.publisher" \
    --quiet

echo "Cloud Run Pub/Sub publisher permission configured."


# ============================================================
# 18. CONFIGURE DATAFLOW WORKER IAM PERMISSIONS
# ============================================================

# Allow the worker to perform Dataflow worker operations.
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/dataflow.worker" \
    --quiet

# Allow the worker to create BigQuery jobs.
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/bigquery.jobUser" \
    --quiet

# Grant write access to the streaming staging table only.
bq add-iam-policy-binding \
    --project_id="$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/bigquery.dataEditor" \
    --table=true \
    "$BQ_OUTPUT_TABLE"

# Grant write access to the error table only.
bq add-iam-policy-binding \
    --project_id="$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/bigquery.dataEditor" \
    --table=true \
    "$BQ_ERROR_TABLE"

# Allow the worker to read/write Dataflow staging objects.
gcloud storage buckets add-iam-policy-binding \
    "gs://$BUCKET_NAME" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/storage.objectAdmin"

# Allow the worker to consume Pub/Sub messages.
gcloud pubsub subscriptions add-iam-policy-binding "$SUBSCRIPTION_NAME" \
    --project="$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/pubsub.subscriber" \
    --quiet

echo "Dataflow worker permissions configured."


# ============================================================
# 19. CONFIGURE DEPLOYMENT ACCOUNT SERVICE ACCOUNT ACCESS
# ============================================================

# Allow the active deployment account to attach Cloud Run SA.
gcloud iam service-accounts add-iam-policy-binding "$CLOUD_RUN_SA" \
    --project="$PROJECT_ID" \
    --member="$ACTIVE_MEMBER" \
    --role="roles/iam.serviceAccountUser" \
    --quiet

# Allow the active deployment account to attach Dataflow SA.
gcloud iam service-accounts add-iam-policy-binding "$DATAFLOW_SA" \
    --project="$PROJECT_ID" \
    --member="$ACTIVE_MEMBER" \
    --role="roles/iam.serviceAccountUser" \
    --quiet

echo "Deployment account service-account access configured."


# ============================================================
# 20. CONFIGURE GOOGLE-MANAGED SERVICE AGENT ACCESS
# ============================================================

# The Dataflow service agent needs to use the user-managed
# worker service account.
gcloud iam service-accounts add-iam-policy-binding "$DATAFLOW_SA" \
    --project="$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SERVICE_AGENT" \
    --role="roles/iam.serviceAccountUser" \
    --quiet

# Allow the Dataflow service agent to create worker tokens.
gcloud iam service-accounts add-iam-policy-binding "$DATAFLOW_SA" \
    --project="$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SERVICE_AGENT" \
    --role="roles/iam.serviceAccountTokenCreator" \
    --quiet

# Allow the Compute Engine service agent to use the worker SA.
gcloud iam service-accounts add-iam-policy-binding "$DATAFLOW_SA" \
    --project="$PROJECT_ID" \
    --member="serviceAccount:$COMPUTE_SERVICE_AGENT" \
    --role="roles/iam.serviceAccountUser" \
    --quiet

# Allow the Compute Engine service agent to create worker tokens.
gcloud iam service-accounts add-iam-policy-binding "$DATAFLOW_SA" \
    --project="$PROJECT_ID" \
    --member="serviceAccount:$COMPUTE_SERVICE_AGENT" \
    --role="roles/iam.serviceAccountTokenCreator" \
    --quiet

echo "Google-managed service agent access configured."


# ============================================================
# 21. CREATE OR VERIFY ARTIFACT REGISTRY
# ============================================================

if gcloud artifacts repositories describe "$REPOSITORY_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    echo "Artifact Registry repository already exists."

else

    # Create a Docker repository.
    gcloud artifacts repositories create "$REPOSITORY_NAME" \
        --repository-format=docker \
        --location="$REGION" \
        --description="Repository for orders ingestion API" \
        --project="$PROJECT_ID"

    echo "Artifact Registry repository created."

fi


# ============================================================
# 22. CONFIGURE DOCKER AUTHENTICATION
# ============================================================

# Configure Docker to authenticate with Artifact Registry.
gcloud auth configure-docker "$REGION-docker.pkg.dev" --quiet

# Generate a unique image tag instead of reusing latest.
IMAGE_TAG="$(date -u +%Y%m%d%H%M%S)"

# Construct the complete Docker image URI.
IMAGE_URI="$REGION-docker.pkg.dev/$PROJECT_ID/$REPOSITORY_NAME/$IMAGE_NAME:$IMAGE_TAG"

echo "Docker image URI: $IMAGE_URI"


# ============================================================
# 23. BUILD CLOUD RUN DOCKER IMAGE
# ============================================================

# Build using the project root as the Docker build context.
docker build \
    -f "$DOCKERFILE" \
    -t "$IMAGE_URI" \
    .

echo "Cloud Run Docker image built successfully."


# ============================================================
# 24. PUSH IMAGE TO ARTIFACT REGISTRY
# ============================================================

# Upload the image to Artifact Registry.
docker push "$IMAGE_URI"

echo "Docker image pushed successfully."


# ============================================================
# 25. DEPLOY CLOUD RUN
# ============================================================

# Prepare Cloud Run deployment arguments.
CLOUD_RUN_DEPLOY_ARGS=(
    "$SERVICE_NAME"
    "--image=$IMAGE_URI"
    "--region=$REGION"
    "--project=$PROJECT_ID"
    "--platform=managed"
    "--service-account=$CLOUD_RUN_SA"
    "--set-env-vars=GCP_PROJECT_ID=$PROJECT_ID,PUBSUB_TOPIC_ID=$TOPIC_NAME,ENABLE_PUBSUB=true"
    "--max=$CLOUD_RUN_MAX_INSTANCES"
    "--min=$CLOUD_RUN_MIN_INSTANCES"
    "--memory=$CLOUD_RUN_MEMORY"
    "--cpu=$CLOUD_RUN_CPU"
)

# Configure the authentication policy.
if [[ "$ALLOW_UNAUTHENTICATED" == "true" ]]; then

    # Allow anonymous requests.
    CLOUD_RUN_DEPLOY_ARGS+=("--allow-unauthenticated")

else

    # Require authenticated requests.
    CLOUD_RUN_DEPLOY_ARGS+=("--no-allow-unauthenticated")

fi

# Deploy the FastAPI application.
gcloud run deploy "${CLOUD_RUN_DEPLOY_ARGS[@]}"

echo "Cloud Run deployment completed."


# ============================================================
# 26. RETRIEVE CLOUD RUN URL
# ============================================================

SERVICE_URL=$(
    gcloud run services describe "$SERVICE_NAME" \
        --region="$REGION" \
        --project="$PROJECT_ID" \
        --format="value(status.url)"
)

if [[ -z "$SERVICE_URL" ]]; then
    echo "ERROR: Could not retrieve the Cloud Run URL."
    exit 1
fi

echo "Cloud Run URL: $SERVICE_URL"


# ============================================================
# 27. OPTIONAL DATAFLOW JOB SUBMISSION
# ============================================================

echo
echo "============================================================"
echo "DATAFLOW STREAMING JOB CONFIRMATION"
echo "============================================================"

echo "A Dataflow streaming job can run continuously."
echo "It can incur ongoing worker and resource charges."
echo
echo "The job will read from:"
echo "$SUBSCRIPTION_RESOURCE"
echo
echo "Output table:"
echo "$BQ_OUTPUT_TABLE"
echo
echo "Error table:"
echo "$BQ_ERROR_TABLE"
echo
echo "Maximum workers: $DATAFLOW_MAX_WORKERS"
echo "Worker machine:  $DATAFLOW_MACHINE_TYPE"
echo "Worker disk:     $DATAFLOW_DISK_SIZE_GB GB"
echo
echo "Before starting, regenerate fresh streaming test data."
echo "Old event timestamps may be outside the allowed lateness."
echo
echo "Type START_DATAFLOW to submit the streaming job."
echo "Any other input will skip Dataflow submission."

read -r -p "Confirmation: " DATAFLOW_CONFIRMATION

if [[ "$DATAFLOW_CONFIRMATION" == "START_DATAFLOW" ]]; then

    # Generate a short, unique Dataflow job name.
    JOB_NAME="orders-stream-$(date -u +%Y%m%d-%H%M%S)"

    echo
    echo "Submitting Dataflow job: $JOB_NAME"

    # Submit the Apache Beam streaming pipeline.
    "$DATAFLOW_PYTHON" "$DATAFLOW_PIPELINE" \
        --mode cloud \
        --input_subscription="$SUBSCRIPTION_RESOURCE" \
        --output_table="$BQ_OUTPUT_TABLE" \
        --error_table="$BQ_ERROR_TABLE" \
        --runner=DataflowRunner \
        --project="$PROJECT_ID" \
        --region="$REGION" \
        --job_name="$JOB_NAME" \
        --service_account_email="$DATAFLOW_SA" \
        --max_num_workers="$DATAFLOW_MAX_WORKERS" \
        --machine_type="$DATAFLOW_MACHINE_TYPE" \
        --disk_size_gb="$DATAFLOW_DISK_SIZE_GB" \
        --requirements_file="$DATAFLOW_REQUIREMENTS" \
        --temp_location="gs://$BUCKET_NAME/dataflow/temp" \
        --staging_location="gs://$BUCKET_NAME/dataflow/staging"

    echo "Dataflow submission command returned successfully."

else

    echo "Dataflow submission skipped."
    JOB_NAME="NOT_SUBMITTED"

fi


# ============================================================
# 28. DISPLAY DEPLOYMENT SUMMARY
# ============================================================

echo
echo "============================================================"
echo "STREAMING DEPLOYMENT SCRIPT FINISHED"
echo "============================================================"

echo "Project:                   $PROJECT_ID"
echo "Region:                    $REGION"
echo "Cloud Run service:         $SERVICE_NAME"
echo "Cloud Run URL:             $SERVICE_URL"
echo "Cloud Run service account: $CLOUD_RUN_SA"
echo "Pub/Sub schema:            $SCHEMA_NAME"
echo "Pub/Sub topic:             $TOPIC_NAME"
echo "Pub/Sub subscription:      $SUBSCRIPTION_NAME"
echo "Dataflow service account:  $DATAFLOW_SA"
echo "Dataflow job:              $JOB_NAME"
echo "Docker image:              $IMAGE_URI"

echo "============================================================"

echo "IMPORTANT:"
echo "Cloud Run authentication setting: $ALLOW_UNAUTHENTICATED"
echo "Dataflow job: $JOB_NAME"

if [[ "$JOB_NAME" != "NOT_SUBMITTED" ]]; then
    echo "The Dataflow streaming job may continue running."
    echo "Monitor it and stop it when testing is complete."
fi

echo "============================================================"
