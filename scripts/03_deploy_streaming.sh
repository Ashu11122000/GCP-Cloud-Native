
#!/bin/bash

# ============================================================
# ORDERS STREAMING DEPLOYMENT
# ============================================================
# 1. Validate local environment and GCP resources.
# 2. Create or verify Pub/Sub schema, topic and subscription.
# 3. Create or verify Cloud Run and Dataflow service accounts.
# 4. Configure required IAM permissions.
# 5. Build and push the Cloud Run Docker image.
# 6. Deploy the FastAPI application to Cloud Run.
# 7. Optionally submit the Apache Beam streaming pipeline.
#
# WARNING:
# This script performs real Google Cloud operations.
# Cloud Run, Artifact Registry, BigQuery and Dataflow
# can incur charges.
#
# A Dataflow streaming job can run continuously.
#
# Type DEPLOY to begin.
# Type START_DATAFLOW separately to submit a job.
# ============================================================


# ============================================================
# 0. SCRIPT SAFETY SETTINGS
# ============================================================

set -Eeuo pipefail

# Display an error when an unexpected command fails.
trap 'status=$?; echo "ERROR: Script failed near line $LINENO (exit code: $status)."; exit "$status"' ERR

# Temporary schema file.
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

BUCKET_NAME="bigquery-practice-lab-data-lake"

SERVICE_NAME="orders-ingestion-api"

TOPIC_NAME="orders-stream-topic"
SUBSCRIPTION_NAME="orders-stream-sub"
SCHEMA_NAME="orders-event-schema"

SCHEMA_FILE="schemas/order_event.avsc"

REPOSITORY_NAME="orders-platform-repo"
IMAGE_NAME="orders-ingestion-api"

DATASET_NAME="raw"
OUTPUT_TABLE="orders_stream_staging"
ERROR_TABLE="error_records"

BQ_OUTPUT_TABLE="$PROJECT_ID:$DATASET_NAME.$OUTPUT_TABLE"
BQ_ERROR_TABLE="$PROJECT_ID:$DATASET_NAME.$ERROR_TABLE"

TOPIC_RESOURCE="projects/$PROJECT_ID/topics/$TOPIC_NAME"
SUBSCRIPTION_RESOURCE="projects/$PROJECT_ID/subscriptions/$SUBSCRIPTION_NAME"


# ============================================================
# 2. SERVICE ACCOUNT CONFIGURATION
# ============================================================

CLOUD_RUN_SA_NAME="orders-cloud-run-sa"
DATAFLOW_SA_NAME="orders-dataflow-sa"

CLOUD_RUN_SA="$CLOUD_RUN_SA_NAME@$PROJECT_ID.iam.gserviceaccount.com"
DATAFLOW_SA="$DATAFLOW_SA_NAME@$PROJECT_ID.iam.gserviceaccount.com"


# ============================================================
# 3. LOCAL DEPENDENCIES AND DEPLOYMENT SETTINGS
# ============================================================

CLOUD_RUN_REQUIREMENTS="requirements-cloud-run.txt"
DATAFLOW_REQUIREMENTS="requirements-dataflow.txt"

DOCKERFILE="src/cloud_run_producer/Dockerfile"
CLOUD_RUN_MAIN="src/cloud_run_producer/main.py"
DATAFLOW_PIPELINE="src/dataflow_pipeline/pipeline.py"

CLOUD_RUN_PYTHON="python"

# Existing isolated Dataflow environment.
DATAFLOW_PYTHON="./.venv-dataflow-test/Scripts/python.exe"

# Cloud Run scaling.
CLOUD_RUN_MAX_INSTANCES=2
CLOUD_RUN_MIN_INSTANCES=0

# Cloud Run resources.
CLOUD_RUN_MEMORY="512Mi"
CLOUD_RUN_CPU=1

# Dataflow resources.
DATAFLOW_MAX_WORKERS=1
DATAFLOW_MACHINE_TYPE="e2-standard-2"
DATAFLOW_DISK_SIZE_GB=30

# false means authentication is required.
ALLOW_UNAUTHENTICATED="false"

# Expected Apache Beam version.
EXPECTED_BEAM_VERSION="2.78.0"

# Job name will be updated if Dataflow is submitted.
JOB_NAME="NOT_SUBMITTED"

# Docker image URI will be populated during deployment.
IMAGE_URI="NOT_BUILT"


# ============================================================
# 4. DISPLAY CONFIGURATION
# ============================================================

echo
echo "============================================================"
echo "ORDERS STREAMING DEPLOYMENT"
echo "============================================================"

echo "Project:                    $PROJECT_ID"
echo "Region:                     $REGION"
echo "Bucket:                     $BUCKET_NAME"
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
echo "Anonymous access:           $ALLOW_UNAUTHENTICATED"

echo "============================================================"

echo
echo "WARNING: This script changes Google Cloud resources."
echo "It will build, upload and deploy a Cloud Run container."
echo
echo "Type DEPLOY to continue."
echo "Any other input cancels the script."

read -r -p "Confirmation: " DEPLOY_CONFIRMATION

if [[ "$DEPLOY_CONFIRMATION" != "DEPLOY" ]]; then
    echo "Deployment cancelled."
    exit 0
fi


# ============================================================
# 5. CHECK REQUIRED LOCAL COMMANDS
# ============================================================

REQUIRED_COMMANDS=(
    gcloud
    bq
    docker
    python
    cygpath
    mktemp
    grep
    date
)

for TOOL in "${REQUIRED_COMMANDS[@]}"; do

    if ! command -v "$TOOL" >/dev/null 2>&1; then
        echo "ERROR: Required command is missing: $TOOL"
        exit 1
    fi

done

echo "Required local commands are available."


# ============================================================
# 6. CONFIGURE GOOGLE CLOUD PYTHON
# ============================================================

PYTHON_EXECUTABLE="$(
    python -c 'import sys; print(sys.executable)'
)"

if [[ -z "$PYTHON_EXECUTABLE" || ! -f "$PYTHON_EXECUTABLE" ]]; then
    echo "ERROR: Could not locate the active Python executable."
    exit 1
fi

# Convert the Windows Python path to a Windows-compatible path.
CLOUDSDK_PYTHON="$(cygpath -w "$PYTHON_EXECUTABLE")"

export CLOUDSDK_PYTHON

echo "Google Cloud CLI Python: $CLOUDSDK_PYTHON"


# ============================================================
# 7. VERIFY DOCKER ENGINE
# ============================================================

if ! docker info >/dev/null 2>&1; then
    echo "ERROR: Docker Engine is not running."
    echo "Start Docker Desktop and try again."
    exit 1
fi

echo "Docker Engine is running."


# ============================================================
# 8. VERIFY REQUIRED PROJECT FILES
# ============================================================

REQUIRED_FILES=(
    "$CLOUD_RUN_REQUIREMENTS"
    "$DATAFLOW_REQUIREMENTS"
    "$CLOUD_RUN_MAIN"
    "$DOCKERFILE"
    "$DATAFLOW_PIPELINE"
    "$SCHEMA_FILE"
)

for FILE in "${REQUIRED_FILES[@]}"; do

    if [[ ! -f "$FILE" ]]; then
        echo "ERROR: Required file is missing: $FILE"
        exit 1
    fi

done

# Verify the isolated Dataflow Python environment.
if [[ ! -x "$DATAFLOW_PYTHON" ]]; then
    echo "ERROR: Dataflow Python environment not found:"
    echo "$DATAFLOW_PYTHON"
    exit 1
fi

echo "All required project files exist."


# ============================================================
# 9. COMPILE PYTHON SOURCE FILES
# ============================================================

# Compile the Cloud Run application.
"$CLOUD_RUN_PYTHON" -m py_compile "$CLOUD_RUN_MAIN"

# Compile the Dataflow pipeline.
"$DATAFLOW_PYTHON" -m py_compile "$DATAFLOW_PIPELINE"

echo "Cloud Run Python compilation passed."
echo "Dataflow Python compilation passed."


# ============================================================
# 10. VERIFY APACHE BEAM VERSION
# ============================================================

DATAFLOW_PYTHON_VERSION=$(
    "$DATAFLOW_PYTHON" -c \
        'import sys; print(f"{sys.version_info.major}.{sys.version_info.minor}")'
)

DATAFLOW_BEAM_VERSION=$(
    "$DATAFLOW_PYTHON" -c \
        'import apache_beam as beam; print(beam.__version__)'
)

echo "Dataflow Python version: $DATAFLOW_PYTHON_VERSION"
echo "Apache Beam version: $DATAFLOW_BEAM_VERSION"

if [[ "$DATAFLOW_BEAM_VERSION" != "$EXPECTED_BEAM_VERSION" ]]; then

    echo "ERROR: Incorrect Apache Beam version."
    echo "Expected: $EXPECTED_BEAM_VERSION"
    echo "Actual:   $DATAFLOW_BEAM_VERSION"

    exit 1

fi

echo "Apache Beam version verified."

# Note:
# Local Python/Beam compatibility does not by itself guarantee
# compatibility with every Dataflow worker runtime.
# Verify cloud worker startup logs after submission.


# ============================================================
# 11. VERIFY GCP AUTHENTICATION
# ============================================================

ACTIVE_ACCOUNT=$(
    gcloud auth list \
        --filter="status:ACTIVE" \
        --format="value(account)"
)

if [[ -z "$ACTIVE_ACCOUNT" ]]; then
    echo "ERROR: No active GCP account found."
    echo "Run: gcloud auth login"
    exit 1
fi

if [[ "$ACTIVE_ACCOUNT" == *.gserviceaccount.com ]]; then
    ACTIVE_MEMBER="serviceAccount:$ACTIVE_ACCOUNT"
else
    ACTIVE_MEMBER="user:$ACTIVE_ACCOUNT"
fi

# Verify project access.
gcloud projects describe "$PROJECT_ID" >/dev/null

# Configure project and region.
gcloud config set project "$PROJECT_ID" >/dev/null
gcloud config set compute/region "$REGION" >/dev/null
gcloud config set run/region "$REGION" >/dev/null

PROJECT_NUMBER=$(
    gcloud projects describe "$PROJECT_ID" \
        --format="value(projectNumber)"
)

if [[ -z "$PROJECT_NUMBER" ]]; then
    echo "ERROR: Could not retrieve project number."
    exit 1
fi

DATAFLOW_SERVICE_AGENT="service-$PROJECT_NUMBER@dataflow-service-producer-prod.iam.gserviceaccount.com"

COMPUTE_SERVICE_AGENT="service-$PROJECT_NUMBER@compute-system.iam.gserviceaccount.com"

echo "Authenticated account: $ACTIVE_ACCOUNT"
echo "Project number: $PROJECT_NUMBER"
echo "GCP authentication verified."


# ============================================================
# 12. VERIFY GOOGLE-MANAGED SERVICE AGENT ROLES
# ============================================================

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

if ! grep -Fxq "roles/dataflow.serviceAgent" <<< "$DATAFLOW_AGENT_ROLES"; then
    echo "ERROR: Dataflow service agent role is missing."
    exit 1
fi

if ! grep -Fxq "roles/compute.serviceAgent" <<< "$COMPUTE_AGENT_ROLES"; then
    echo "ERROR: Compute service agent role is missing."
    exit 1
fi

echo "Google-managed service agent roles verified."


# ============================================================
# 13. VERIFY CLOUD STORAGE BUCKET
# ============================================================

gcloud storage buckets describe \
    "gs://$BUCKET_NAME" \
    --project="$PROJECT_ID" >/dev/null

echo "Cloud Storage bucket verified."


# ============================================================
# 14. VERIFY BIGQUERY DATASET AND TABLES
# ============================================================

bq --project_id="$PROJECT_ID" \
   --location="$REGION" \
   show --dataset "$PROJECT_ID:$DATASET_NAME" >/dev/null

bq --project_id="$PROJECT_ID" \
   show "$BQ_OUTPUT_TABLE" >/dev/null

bq --project_id="$PROJECT_ID" \
   show "$BQ_ERROR_TABLE" >/dev/null

echo "BigQuery dataset and tables verified."


# ============================================================
# 15. CREATE OR VERIFY SERVICE ACCOUNTS
# ============================================================

create_service_account() {

    local SA_NAME="$1"
    local SA_EMAIL="$2"
    local DISPLAY_NAME="$3"

    local ALL_SERVICE_ACCOUNTS
    local DISABLED_STATUS

    ALL_SERVICE_ACCOUNTS=$(
        gcloud iam service-accounts list \
            --project="$PROJECT_ID" \
            --format="value(email)"
    )

    if grep -Fxq "$SA_EMAIL" <<< "$ALL_SERVICE_ACCOUNTS"; then

        echo "Service account already exists: $SA_EMAIL"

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

        gcloud iam service-accounts create "$SA_NAME" \
            --display-name="$DISPLAY_NAME" \
            --project="$PROJECT_ID"

        echo "Created service account: $SA_EMAIL"

    fi
}

create_service_account \
    "$CLOUD_RUN_SA_NAME" \
    "$CLOUD_RUN_SA" \
    "Orders Cloud Run Publisher"

create_service_account \
    "$DATAFLOW_SA_NAME" \
    "$DATAFLOW_SA" \
    "Orders Dataflow Worker"

echo "Service accounts verified."


# ============================================================
# 16. CREATE TEMPORARY SCHEMA FILE
# ============================================================

SCHEMA_TEMP_FILE="$(mktemp)"

echo "Temporary schema file created."


# ============================================================
# 17. CREATE OR VERIFY PUB/SUB AVRO SCHEMA
# ============================================================

if gcloud pubsub schemas describe "$SCHEMA_NAME" \
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    echo "Pub/Sub schema already exists."

    gcloud pubsub schemas describe "$SCHEMA_NAME" \
        --project="$PROJECT_ID" \
        --format=json > "$SCHEMA_TEMP_FILE"

    # Compare the local and remote schema structures.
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


with open(sys.argv[1], "r", encoding="utf-8") as file:
    local_schema = json.load(file)

with open(sys.argv[2], "r", encoding="utf-8") as file:
    remote_document = json.load(file)

remote_definition = remote_document.get("definition")

if not remote_definition:
    raise SystemExit("ERROR: Remote schema definition is empty.")

remote_schema = json.loads(remote_definition)

local_normalized = remove_documentation(local_schema)
remote_normalized = remove_documentation(remote_schema)

if local_normalized != remote_normalized:
    raise SystemExit(
        "ERROR: Local and remote Avro schemas differ."
    )

print("Local and remote Avro schemas match.")
PY

else

    gcloud pubsub schemas create "$SCHEMA_NAME" \
        --type=avro \
        --definition-file="$SCHEMA_FILE" \
        --project="$PROJECT_ID"

    echo "Pub/Sub Avro schema created."

fi


# ============================================================
# 18. CREATE OR VERIFY PUB/SUB TOPIC
# ============================================================

if gcloud pubsub topics describe "$TOPIC_NAME" \
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    TOPIC_SCHEMA=$(
        gcloud pubsub topics describe "$TOPIC_NAME" \
            --project="$PROJECT_ID" \
            --format="value(schemaSettings.schema)"
    )

    TOPIC_ENCODING=$(
        gcloud pubsub topics describe "$TOPIC_NAME" \
            --project="$PROJECT_ID" \
            --format="value(schemaSettings.encoding)"
    )

    if [[ "$TOPIC_SCHEMA" != *"/schemas/$SCHEMA_NAME" ]]; then

        echo "ERROR: Existing topic uses an unexpected schema."
        echo "Expected: $SCHEMA_NAME"
        echo "Actual:   $TOPIC_SCHEMA"

        exit 1

    fi

    if [[ "${TOPIC_ENCODING^^}" != "JSON" ]]; then

        echo "ERROR: Existing topic does not use JSON encoding."
        echo "Actual encoding: $TOPIC_ENCODING"

        exit 1

    fi

    echo "Existing Pub/Sub topic verified."

else

    gcloud pubsub topics create "$TOPIC_NAME" \
        --schema="$SCHEMA_NAME" \
        --message-encoding=JSON \
        --project="$PROJECT_ID"

    echo "Pub/Sub topic created."

fi


# ============================================================
# 19. CREATE OR VERIFY PUB/SUB SUBSCRIPTION
# ============================================================

if gcloud pubsub subscriptions describe "$SUBSCRIPTION_NAME" \
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    SUBSCRIPTION_TOPIC=$(
        gcloud pubsub subscriptions describe "$SUBSCRIPTION_NAME" \
            --project="$PROJECT_ID" \
            --format="value(topic)"
    )

    if [[ "$SUBSCRIPTION_TOPIC" != "$TOPIC_RESOURCE" ]]; then

        echo "ERROR: Subscription is connected to another topic."
        echo "Expected: $TOPIC_RESOURCE"
        echo "Actual:   $SUBSCRIPTION_TOPIC"

        exit 1

    fi

    echo "Existing Pub/Sub subscription verified."

else

    gcloud pubsub subscriptions create "$SUBSCRIPTION_NAME" \
        --topic="$TOPIC_NAME" \
        --project="$PROJECT_ID"

    echo "Pub/Sub subscription created."

fi


# ============================================================
# 20. CONFIGURE CLOUD RUN IAM PERMISSIONS
# ============================================================

gcloud pubsub topics add-iam-policy-binding "$TOPIC_NAME" \
    --project="$PROJECT_ID" \
    --member="serviceAccount:$CLOUD_RUN_SA" \
    --role="roles/pubsub.publisher" \
    --quiet

echo "Cloud Run publisher permission configured."


# ============================================================
# 21. CONFIGURE DATAFLOW WORKER IAM PERMISSIONS
# ============================================================

# Dataflow worker operations.
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/dataflow.worker" \
    --quiet

# BigQuery job creation.
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/bigquery.jobUser" \
    --quiet

# BigQuery staging table access.
bq add-iam-policy-binding \
    --project_id="$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/bigquery.dataEditor" \
    --table=true \
    "$BQ_OUTPUT_TABLE"

# BigQuery error table access.
bq add-iam-policy-binding \
    --project_id="$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/bigquery.dataEditor" \
    --table=true \
    "$BQ_ERROR_TABLE"

# Dataflow staging and temporary objects.
gcloud storage buckets add-iam-policy-binding \
    "gs://$BUCKET_NAME" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/storage.objectAdmin" \
    --quiet

# Pub/Sub message consumption.
gcloud pubsub subscriptions add-iam-policy-binding "$SUBSCRIPTION_NAME" \
    --project="$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/pubsub.subscriber" \
    --quiet

# Pub/Sub subscription configuration inspection.
gcloud pubsub subscriptions add-iam-policy-binding "$SUBSCRIPTION_NAME" \
    --project="$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/pubsub.viewer" \
    --quiet

echo "Dataflow worker permissions configured."


# ============================================================
# 22. CONFIGURE DEPLOYMENT ACCOUNT ACCESS
# ============================================================

gcloud iam service-accounts add-iam-policy-binding "$CLOUD_RUN_SA" \
    --project="$PROJECT_ID" \
    --member="$ACTIVE_MEMBER" \
    --role="roles/iam.serviceAccountUser" \
    --quiet

gcloud iam service-accounts add-iam-policy-binding "$DATAFLOW_SA" \
    --project="$PROJECT_ID" \
    --member="$ACTIVE_MEMBER" \
    --role="roles/iam.serviceAccountUser" \
    --quiet

echo "Deployment account access configured."


# ============================================================
# 23. CONFIGURE GOOGLE-MANAGED SERVICE AGENT ACCESS
# ============================================================

# Dataflow service agent: worker service account access.
gcloud iam service-accounts add-iam-policy-binding "$DATAFLOW_SA" \
    --project="$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SERVICE_AGENT" \
    --role="roles/iam.serviceAccountUser" \
    --quiet

# Dataflow service agent: worker token creation.
gcloud iam service-accounts add-iam-policy-binding "$DATAFLOW_SA" \
    --project="$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SERVICE_AGENT" \
    --role="roles/iam.serviceAccountTokenCreator" \
    --quiet

# Compute service agent: worker service account access.
gcloud iam service-accounts add-iam-policy-binding "$DATAFLOW_SA" \
    --project="$PROJECT_ID" \
    --member="serviceAccount:$COMPUTE_SERVICE_AGENT" \
    --role="roles/iam.serviceAccountUser" \
    --quiet

# Compute service agent: worker token creation.
gcloud iam service-accounts add-iam-policy-binding "$DATAFLOW_SA" \
    --project="$PROJECT_ID" \
    --member="serviceAccount:$COMPUTE_SERVICE_AGENT" \
    --role="roles/iam.serviceAccountTokenCreator" \
    --quiet

echo "Google-managed service agent access configured."


# ============================================================
# 24. CREATE OR VERIFY ARTIFACT REGISTRY
# ============================================================

if gcloud artifacts repositories describe "$REPOSITORY_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    echo "Artifact Registry repository already exists."

else

    gcloud artifacts repositories create "$REPOSITORY_NAME" \
        --repository-format=docker \
        --location="$REGION" \
        --description="Repository for orders ingestion API" \
        --project="$PROJECT_ID"

    echo "Artifact Registry repository created."

fi


# ============================================================
# 25. CONFIGURE DOCKER AUTHENTICATION
# ============================================================

gcloud auth configure-docker "$REGION-docker.pkg.dev" --quiet

IMAGE_TAG="$(date -u +%Y%m%d%H%M%S)"

IMAGE_URI="$REGION-docker.pkg.dev/$PROJECT_ID/$REPOSITORY_NAME/$IMAGE_NAME:$IMAGE_TAG"

echo "Docker image URI: $IMAGE_URI"


# ============================================================
# 26. BUILD CLOUD RUN DOCKER IMAGE
# ============================================================

docker build \
    -f "$DOCKERFILE" \
    -t "$IMAGE_URI" \
    .

echo "Docker image built successfully."


# ============================================================
# 27. PUSH IMAGE TO ARTIFACT REGISTRY
# ============================================================

docker push "$IMAGE_URI"

echo "Docker image pushed successfully."


# ============================================================
# 28. DEPLOY CLOUD RUN
# ============================================================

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

if [[ "$ALLOW_UNAUTHENTICATED" == "true" ]]; then

    CLOUD_RUN_DEPLOY_ARGS+=("--allow-unauthenticated")

else

    CLOUD_RUN_DEPLOY_ARGS+=("--no-allow-unauthenticated")

fi

gcloud run deploy "${CLOUD_RUN_DEPLOY_ARGS[@]}"

echo "Cloud Run deployment completed."


# ============================================================
# 29. RETRIEVE CLOUD RUN URL
# ============================================================

SERVICE_URL=$(
    gcloud run services describe "$SERVICE_NAME" \
        --region="$REGION" \
        --project="$PROJECT_ID" \
        --format="value(status.url)"
)

if [[ -z "$SERVICE_URL" ]]; then
    echo "ERROR: Could not retrieve Cloud Run URL."
    exit 1
fi

echo "Cloud Run URL: $SERVICE_URL"


# ============================================================
# 30. OPTIONAL DATAFLOW JOB SUBMISSION
# ============================================================

echo
echo "============================================================"
echo "DATAFLOW STREAMING JOB CONFIRMATION"
echo "============================================================"

echo "A Dataflow streaming job can run continuously."
echo "It can incur ongoing resource charges."
echo
echo "Subscription: $SUBSCRIPTION_RESOURCE"
echo "Output table: $BQ_OUTPUT_TABLE"
echo "Error table:  $BQ_ERROR_TABLE"
echo
echo "Maximum workers: $DATAFLOW_MAX_WORKERS"
echo "Worker machine:  $DATAFLOW_MACHINE_TYPE"
echo "Worker disk:     $DATAFLOW_DISK_SIZE_GB GB"

echo
echo "Checking for existing active Dataflow jobs..."

ACTIVE_JOBS=$(
    gcloud dataflow jobs list \
        --project="$PROJECT_ID" \
        --region="$REGION" \
        --status=active \
        --format="value(name,state)"
)

if [[ -n "$ACTIVE_JOBS" ]]; then

    echo
    echo "Existing active Dataflow jobs found:"
    echo "$ACTIVE_JOBS"

    echo
    echo "Skipping submission to prevent duplicate jobs."

    JOB_NAME="SKIPPED_EXISTING_ACTIVE_JOB"

else

    echo
    echo "No active Dataflow jobs found."
    echo
    echo "Before starting, regenerate fresh streaming test data."
    echo "Old event timestamps may be outside allowed lateness."
    echo
    echo "Type START_DATAFLOW to submit a streaming job."
    echo "Any other input skips Dataflow."

    read -r -p "Confirmation: " DATAFLOW_CONFIRMATION

    if [[ "$DATAFLOW_CONFIRMATION" == "START_DATAFLOW" ]]; then

        JOB_NAME="orders-stream-$(date -u +%Y%m%d-%H%M%S)"

        echo
        echo "Submitting Dataflow job: $JOB_NAME"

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

fi


# ============================================================
# 31. DISPLAY DEPLOYMENT SUMMARY
# ============================================================

echo
echo "============================================================"
echo "STREAMING DEPLOYMENT FINISHED"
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

echo "Cloud Run authentication required: $([[ "$ALLOW_UNAUTHENTICATED" == "false" ]] && echo "YES" || echo "NO")"

if [[ "$JOB_NAME" == "SKIPPED_EXISTING_ACTIVE_JOB" ]]; then

    echo "An active Dataflow job already exists."
    echo "No additional streaming job was submitted."

elif [[ "$JOB_NAME" != "NOT_SUBMITTED" ]]; then

    echo "Dataflow streaming job was submitted."
    echo "Monitor it and stop it when testing is complete."

else

    echo "Dataflow submission was skipped."

fi

echo "============================================================"
echo "SCRIPT COMPLETED."
echo "============================================================"
