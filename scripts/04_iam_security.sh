
#!/bin/bash

# ============================================================
# FILE: scripts/04_iam_security.sh
# PROJECT: GCP Cloud-Native Data Platform
#
# PURPOSE:
# 1. Configure the Python interpreter used by Google Cloud CLI.
# 2. Verify or create Cloud Run and Dataflow service accounts.
# 3. Configure IAM permissions.
# 4. Configure BigQuery analyst access.
# 5. Create and verify North-region row-level security.
#
# RLS:
# The configured analyst can access only rows where
# region = 'NORTH' in processed.orders.
# ============================================================

set -Eeuo pipefail

trap 'status=$?; echo "ERROR: Script failed near line $LINENO (exit code: $status)." >&2; exit "$status"' ERR


# ============================================================
# 1. FIND PROJECT ROOT
# ============================================================

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"

cd "$PROJECT_ROOT"

echo "Project directory: $PROJECT_ROOT"


# ============================================================
# 2. CONFIGURE WINDOWS GOOGLE CLOUD AUTHENTICATION
# ============================================================

WINDOWS_GCLOUD_CONFIG_WSL="/mnt/c/Users/Ashish/AppData/Roaming/gcloud"
WINDOWS_GCLOUD_CONFIG_GIT="/c/Users/Ashish/AppData/Roaming/gcloud"

if [[ -d "$WINDOWS_GCLOUD_CONFIG_WSL" ]]; then

    export CLOUDSDK_CONFIG="$WINDOWS_GCLOUD_CONFIG_WSL"
    echo "Using Windows Google Cloud authentication through WSL."

elif [[ -d "$WINDOWS_GCLOUD_CONFIG_GIT" ]]; then

    export CLOUDSDK_CONFIG="$WINDOWS_GCLOUD_CONFIG_GIT"
    echo "Using Windows Google Cloud authentication through Git Bash."

else

    echo "Using default Google Cloud authentication configuration."

fi


# ============================================================
# 3. CONFIGURE PYTHON FOR GOOGLE CLOUD CLI AND BIGQUERY
# ============================================================

echo
echo "Configuring Python interpreter for Google Cloud CLI..."

PYTHON_CANDIDATE=""

# First preference: currently activated virtual environment.
if [[ -n "${VIRTUAL_ENV:-}" ]]; then

    if [[ -x "$VIRTUAL_ENV/Scripts/python.exe" ]]; then
        PYTHON_CANDIDATE="$VIRTUAL_ENV/Scripts/python.exe"

    elif [[ -x "$VIRTUAL_ENV/bin/python" ]]; then
        PYTHON_CANDIDATE="$VIRTUAL_ENV/bin/python"
    fi

fi

# Second preference: project .venv.
if [[ -z "$PYTHON_CANDIDATE" ]] && \
   [[ -x "$PROJECT_ROOT/.venv/Scripts/python.exe" ]]; then

    PYTHON_CANDIDATE="$PROJECT_ROOT/.venv/Scripts/python.exe"

fi

# Third preference: project venv.
if [[ -z "$PYTHON_CANDIDATE" ]] && \
   [[ -x "$PROJECT_ROOT/venv/Scripts/python.exe" ]]; then

    PYTHON_CANDIDATE="$PROJECT_ROOT/venv/Scripts/python.exe"

fi

# Fourth preference: WSL virtual environment.
if [[ -z "$PYTHON_CANDIDATE" ]] && \
   [[ -x "$PROJECT_ROOT/.venv-wsl/bin/python" ]]; then

    PYTHON_CANDIDATE="$PROJECT_ROOT/.venv-wsl/bin/python"

fi

# Final preference: Python available on PATH.
if [[ -z "$PYTHON_CANDIDATE" ]]; then

    if command -v python >/dev/null 2>&1; then
        PYTHON_CANDIDATE="$(command -v python)"

    elif command -v python3 >/dev/null 2>&1; then
        PYTHON_CANDIDATE="$(command -v python3)"
    fi

fi

if [[ -z "$PYTHON_CANDIDATE" ]]; then

    echo "ERROR: No usable Python interpreter was found."
    echo "Check your project virtual environment."
    exit 1

fi

# Convert Git Bash paths to Windows paths when possible.
if command -v cygpath >/dev/null 2>&1; then

    CLOUDSDK_PYTHON_PATH="$(cygpath -w "$PYTHON_CANDIDATE")"

else

    CLOUDSDK_PYTHON_PATH="$PYTHON_CANDIDATE"

fi

# Tell Google Cloud CLI and bq which Python interpreter to use.
export CLOUDSDK_PYTHON="$CLOUDSDK_PYTHON_PATH"

echo "Selected Python: $PYTHON_CANDIDATE"
echo "CLOUDSDK_PYTHON: $CLOUDSDK_PYTHON"

# Verify Python actually runs.
"$PYTHON_CANDIDATE" --version


# ============================================================
# 4. GCP RESOURCE CONFIGURATION
# ============================================================

PROJECT_ID="bigquery-practice-lab"
REGION="us-central1"

BUCKET_NAME="bigquery-practice-lab-data-lake"

# BigQuery datasets and tables.
PROCESSED_DATASET="processed"
PROCESSED_TABLE="orders"

RAW_DATASET="raw"
STREAMING_TABLE="orders_stream_staging"
ERROR_TABLE="error_records"

# Fully qualified BigQuery identifiers.
BQ_PROCESSED_TABLE="$PROJECT_ID:$PROCESSED_DATASET.$PROCESSED_TABLE"
BQ_STREAM_TABLE="$PROJECT_ID:$RAW_DATASET.$STREAMING_TABLE"
BQ_ERROR_TABLE="$PROJECT_ID:$RAW_DATASET.$ERROR_TABLE"

# Pub/Sub resources.
TOPIC_NAME="orders-stream-topic"
SUBSCRIPTION_NAME="orders-stream-sub"

# Service accounts.
CLOUD_RUN_SA="orders-cloud-run-sa@$PROJECT_ID.iam.gserviceaccount.com"
DATAFLOW_SA="orders-dataflow-sa@$PROJECT_ID.iam.gserviceaccount.com"

# Row-level security.
RLS_POLICY_NAME="north_region_analyst_policy"
ALLOWED_REGION="NORTH"

# Analyst defaults to the active authenticated account.
RLS_USER_EMAIL="${RLS_USER_EMAIL:-}"


echo
echo "============================================================"
echo "STARTING IAM AND BIGQUERY SECURITY SETUP"
echo "============================================================"

echo "Project: $PROJECT_ID"
echo "Region: $REGION"


# ============================================================
# 5. CHECK REQUIRED COMMAND-LINE TOOLS
# ============================================================

for COMMAND in gcloud bq; do

    if ! command -v "$COMMAND" >/dev/null 2>&1; then

        echo "ERROR: Required command not found: $COMMAND"
        exit 1

    fi

    echo "Available command: $COMMAND"

done


# ============================================================
# 6. VERIFY GOOGLE CLOUD CLI AND BIGQUERY CLI
# ============================================================

echo
echo "Checking Google Cloud CLI..."

gcloud --version

echo
echo "Checking BigQuery CLI Python configuration..."

# This check must succeed before any IAM changes are attempted.
bq version

echo "Google Cloud CLI and BigQuery CLI are operational."


# ============================================================
# 7. CHECK GCP AUTHENTICATION AND PROJECT ACCESS
# ============================================================

echo
echo "Checking Google Cloud authentication..."

ACTIVE_ACCOUNT="$(
    gcloud auth list \
        --filter="status:ACTIVE" \
        --format="value(account)"
)"

if [[ -z "$ACTIVE_ACCOUNT" ]]; then

    echo "ERROR: No active Google account found."
    echo "Run: gcloud auth login"
    exit 1

fi

# Use the authenticated account when no separate analyst is supplied.
if [[ -z "$RLS_USER_EMAIL" ]]; then
    RLS_USER_EMAIL="$ACTIVE_ACCOUNT"
fi

# Validate analyst email.
if [[ ! "$RLS_USER_EMAIL" =~ ^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$ ]]; then

    echo "ERROR: Invalid analyst email: $RLS_USER_EMAIL"
    exit 1

fi

# Verify project access.
gcloud projects describe "$PROJECT_ID" >/dev/null

# Configure the active project.
gcloud config set project "$PROJECT_ID" --quiet >/dev/null

echo "Authenticated account: $ACTIVE_ACCOUNT"
echo "RLS analyst: $RLS_USER_EMAIL"
echo "Project access verified."


# ============================================================
# 8. VERIFY OR CREATE SERVICE ACCOUNTS
# ============================================================

ensure_service_account() {

    local SERVICE_ACCOUNT_EMAIL="$1"
    local DISPLAY_NAME="$2"
    local SERVICE_ACCOUNT_ID="${SERVICE_ACCOUNT_EMAIL%@*}"

    echo
    echo "Checking service account: $SERVICE_ACCOUNT_EMAIL"

    if gcloud iam service-accounts describe \
        "$SERVICE_ACCOUNT_EMAIL" \
        --project="$PROJECT_ID" >/dev/null 2>&1; then

        echo "Service account already exists."

    else

        echo "Creating service account..."

        gcloud iam service-accounts create "$SERVICE_ACCOUNT_ID" \
            --project="$PROJECT_ID" \
            --display-name="$DISPLAY_NAME"

        sleep 5

        # Verify successful creation.
        gcloud iam service-accounts describe \
            "$SERVICE_ACCOUNT_EMAIL" \
            --project="$PROJECT_ID" >/dev/null

        echo "Service account created successfully."

    fi
}

ensure_service_account \
    "$CLOUD_RUN_SA" \
    "Orders Cloud Run Service Account"

ensure_service_account \
    "$DATAFLOW_SA" \
    "Orders Dataflow Worker Service Account"

echo
echo "Both service accounts are available."


# ============================================================
# 9. VERIFY PUB/SUB RESOURCES
# ============================================================

echo
echo "Checking Pub/Sub resources..."

gcloud pubsub topics describe "$TOPIC_NAME" \
    --project="$PROJECT_ID" >/dev/null

gcloud pubsub subscriptions describe "$SUBSCRIPTION_NAME" \
    --project="$PROJECT_ID" >/dev/null

echo "Pub/Sub topic verified: $TOPIC_NAME"
echo "Pub/Sub subscription verified: $SUBSCRIPTION_NAME"


# ============================================================
# 10. VERIFY CLOUD STORAGE BUCKET
# ============================================================

echo
echo "Checking Cloud Storage bucket..."

gcloud storage buckets describe "gs://$BUCKET_NAME" \
    --project="$PROJECT_ID" >/dev/null

echo "Cloud Storage bucket verified."


# ============================================================
# 11. VERIFY BIGQUERY DATASETS AND TABLES
# ============================================================

echo
echo "Checking BigQuery datasets..."

bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show --dataset "$PROJECT_ID:$PROCESSED_DATASET" >/dev/null

bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show --dataset "$PROJECT_ID:$RAW_DATASET" >/dev/null

echo "BigQuery datasets verified."

echo
echo "Checking BigQuery tables..."

bq --project_id="$PROJECT_ID" \
    show "$BQ_PROCESSED_TABLE" >/dev/null

bq --project_id="$PROJECT_ID" \
    show "$BQ_STREAM_TABLE" >/dev/null

bq --project_id="$PROJECT_ID" \
    show "$BQ_ERROR_TABLE" >/dev/null

echo "BigQuery tables verified."


# ============================================================
# 12. GRANT CLOUD RUN PUB/SUB PERMISSION
# ============================================================

echo
echo "Granting Cloud Run Pub/Sub permissions..."

gcloud pubsub topics add-iam-policy-binding "$TOPIC_NAME" \
    --project="$PROJECT_ID" \
    --member="serviceAccount:$CLOUD_RUN_SA" \
    --role="roles/pubsub.publisher" \
    --quiet

echo "Cloud Run Pub/Sub publisher permission configured."


# ============================================================
# 13. GRANT DATAFLOW PROJECT-LEVEL PERMISSIONS
# ============================================================

echo
echo "Granting Dataflow project-level permissions..."

gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/dataflow.worker" \
    --quiet

gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/bigquery.jobUser" \
    --quiet

echo "Dataflow project-level permissions configured."


# ============================================================
# 14. GRANT DATAFLOW PUB/SUB PERMISSIONS
# ============================================================

echo
echo "Granting Dataflow Pub/Sub permissions..."

gcloud pubsub subscriptions add-iam-policy-binding "$SUBSCRIPTION_NAME" \
    --project="$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/pubsub.subscriber" \
    --quiet

gcloud pubsub subscriptions add-iam-policy-binding "$SUBSCRIPTION_NAME" \
    --project="$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/pubsub.viewer" \
    --quiet

echo "Dataflow Pub/Sub permissions configured."


# ============================================================
# 15. GRANT DATAFLOW BIGQUERY PERMISSIONS
# ============================================================

echo
echo "Granting Dataflow BigQuery permissions..."

bq add-iam-policy-binding \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/bigquery.dataEditor" \
    "$BQ_STREAM_TABLE"

bq add-iam-policy-binding \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/bigquery.dataEditor" \
    "$BQ_ERROR_TABLE"

echo "Dataflow BigQuery table permissions configured."


# ============================================================
# 16. GRANT DATAFLOW CLOUD STORAGE PERMISSION
# ============================================================

echo
echo "Granting Dataflow Cloud Storage permissions..."

gcloud storage buckets add-iam-policy-binding "gs://$BUCKET_NAME" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/storage.objectAdmin" \
    --project="$PROJECT_ID"

echo "Dataflow Cloud Storage permission configured."


# ============================================================
# 17. GRANT DEPLOYMENT ACCOUNT SERVICE ACCOUNT ACCESS
# ============================================================

echo
echo "Granting service account attachment permissions..."

gcloud iam service-accounts add-iam-policy-binding "$CLOUD_RUN_SA" \
    --project="$PROJECT_ID" \
    --member="user:$ACTIVE_ACCOUNT" \
    --role="roles/iam.serviceAccountUser" \
    --quiet

gcloud iam service-accounts add-iam-policy-binding "$DATAFLOW_SA" \
    --project="$PROJECT_ID" \
    --member="user:$ACTIVE_ACCOUNT" \
    --role="roles/iam.serviceAccountUser" \
    --quiet

echo "Deployment account permissions configured."


# ============================================================
# 18. GRANT ANALYST BIGQUERY PERMISSIONS
# ============================================================

echo
echo "Granting BigQuery analyst permissions..."

gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="user:$RLS_USER_EMAIL" \
    --role="roles/bigquery.jobUser" \
    --quiet

bq add-iam-policy-binding \
    --member="user:$RLS_USER_EMAIL" \
    --role="roles/bigquery.dataViewer" \
    "$BQ_PROCESSED_TABLE"

echo "Analyst BigQuery permissions configured."


# ============================================================
# 19. CREATE NORTH REGION ROW-LEVEL SECURITY POLICY
# ============================================================

echo
echo "Creating North-region row-level security policy..."

RLS_SQL="
CREATE OR REPLACE ROW ACCESS POLICY $RLS_POLICY_NAME
ON \`$PROJECT_ID.$PROCESSED_DATASET.$PROCESSED_TABLE\`
GRANT TO ('user:$RLS_USER_EMAIL')
FILTER USING (region = '$ALLOWED_REGION');
"

bq query \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    --use_legacy_sql=false \
    "$RLS_SQL"

echo "North-region row-level security policy configured."


# ============================================================
# 20. VERIFY ROW-LEVEL SECURITY POLICY
# ============================================================

echo
echo "Verifying row-level security policy..."

RLS_VERIFY_SQL="
SELECT
    table_name,
    row_access_policy_name,
    filter_predicate
FROM
    \`$PROJECT_ID.$PROCESSED_DATASET.INFORMATION_SCHEMA.ROW_ACCESS_POLICIES\`
WHERE
    table_name = '$PROCESSED_TABLE'
    AND row_access_policy_name = '$RLS_POLICY_NAME';
"

bq query \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    --use_legacy_sql=false \
    "$RLS_VERIFY_SQL"

# List policies on the processed table.
bq ls --row_access_policies \
    "$PROJECT_ID:$PROCESSED_DATASET.$PROCESSED_TABLE"

echo "Row-level security verification completed."


# ============================================================
# 21. DISPLAY FINAL SECURITY CONFIGURATION
# ============================================================

echo
echo "============================================================"
echo "GOVERNANCE AND SECURITY SETUP COMPLETED"
echo "============================================================"

echo "Project: $PROJECT_ID"
echo "Region: $REGION"

echo
echo "SERVICE ACCOUNTS"
echo "Cloud Run: $CLOUD_RUN_SA"
echo "Dataflow:  $DATAFLOW_SA"

echo
echo "PUB/SUB"
echo "Topic:        $TOPIC_NAME"
echo "Subscription: $SUBSCRIPTION_NAME"

echo
echo "BIGQUERY TABLES"
echo "Processed: $BQ_PROCESSED_TABLE"
echo "Streaming: $BQ_STREAM_TABLE"
echo "Errors:    $BQ_ERROR_TABLE"

echo
echo "ROW-LEVEL SECURITY"
echo "Analyst:        $RLS_USER_EMAIL"
echo "Policy:         $RLS_POLICY_NAME"
echo "Allowed region: $ALLOWED_REGION"

echo
echo "============================================================"
echo "SCRIPT FINISHED SUCCESSFULLY"
echo "============================================================"
