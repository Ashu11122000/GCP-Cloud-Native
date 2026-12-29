
#!/bin/bash

# ============================================================
# PURPOSE:
# Configure IAM permissions for Cloud Run and Dataflow.
# Configure BigQuery analyst access and row-level security.
#
# PROJECT:
# bigquery-practice-lab
#
# RLS:
# The configured analyst can access only rows where region = 'NORTH'.

# Stop when a command fails, an undefined variable is used,
# or a command in a pipeline fails.
set -Eeuo pipefail

# Display the line number when an unexpected command fails.
trap 'status=$?; echo "ERROR: Script failed near line $LINENO (exit code: $status)."; exit "$status"' ERR


# ============================================================
# 1. FIND PROJECT ROOT AND CONFIGURE GCP AUTHENTICATION
# ============================================================

# Find the directory containing this script.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

# Find the root project directory.
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"

# Move into the project root directory.
cd "$PROJECT_ROOT"

# Define the Windows Google Cloud configuration directory.
WINDOWS_GCLOUD_CONFIG="/mnt/c/Users/Ashish/AppData/Roaming/gcloud"

# Check whether the Windows Google Cloud configuration exists.
if [[ -d "$WINDOWS_GCLOUD_CONFIG" ]]; then

    # Use the existing Windows Google Cloud authentication.
    export CLOUDSDK_CONFIG="$WINDOWS_GCLOUD_CONFIG"

    echo "Using Windows Google Cloud authentication configuration."

else

    # Continue with the default Google Cloud configuration.
    echo "Using the default Google Cloud authentication configuration."

fi


# ============================================================
# 2. GCP RESOURCE CONFIGURATION
# ============================================================

PROJECT_ID="bigquery-practice-lab"

# Store the GCP region.
REGION="us-central1"

# Store the existing Cloud Storage bucket.
BUCKET_NAME="bigquery-practice-lab-data-lake"

# Store the processed BigQuery dataset name.
DATASET_NAME="processed"

# Store the final BigQuery orders table name.
TABLE_NAME="orders"

# Pub/Sub resources.
TOPIC_NAME="orders-stream-topic"
SUBSCRIPTION_NAME="orders-stream-sub"

# Store the raw BigQuery dataset name.
RAW_DATASET="raw"

# Store the streaming staging table name.
STREAMING_TABLE="orders_stream_staging"

# Store the error records table name.
ERROR_TABLE="error_records"

# Store the fully qualified streaming staging table.
BQ_STREAM_TABLE="$PROJECT_ID:$RAW_DATASET.$STREAMING_TABLE"

# Store the fully qualified error table.
BQ_ERROR_TABLE="$PROJECT_ID:$RAW_DATASET.$ERROR_TABLE"

# Store the Pub/Sub topic name.
TOPIC_NAME="orders-stream-topic"

# Store the Pub/Sub subscription name.
SUBSCRIPTION_NAME="orders-stream-sub"

# Store the intended RLS policy name.
RLS_POLICY_NAME="north_region_analyst_policy"

# Store the region allowed by the RLS policy.
ALLOWED_REGION="NORTH"

# Store the Cloud Run service account.
# Supply this variable when executing the script.
CLOUD_RUN_SA="${CLOUD_RUN_SA:-}"

# Store the Dataflow worker service account.
# Supply this variable when executing the script.
DATAFLOW_SA="${DATAFLOW_SA:-}"

# Store the analyst's Google account email.
# Supply this variable when executing the script.
RLS_USER_EMAIL="${RLS_USER_EMAIL:-}"


# Display the beginning of the security configuration.
echo "================================================"
echo "STARTING IAM AND BIGQUERY SECURITY SETUP"
echo "================================================"


# ============================================================
# 3. CHECK REQUIRED COMMAND-LINE TOOLS
# ============================================================

# Check whether Google Cloud CLI is installed.
if ! command -v gcloud >/dev/null 2>&1; then

    echo "ERROR: Google Cloud CLI (gcloud) is not installed."
    exit 1

fi

# Check whether BigQuery CLI is installed.
if ! command -v bq >/dev/null 2>&1; then

    echo "ERROR: BigQuery CLI (bq) is not installed."
    exit 1

fi

echo "Required command-line tools are available."


# ============================================================
# 4. CHECK REQUIRED ENVIRONMENT VARIABLES
# ============================================================

# Check whether the Cloud Run service account is provided.
if [[ -z "$CLOUD_RUN_SA" ]]; then

    echo "ERROR: CLOUD_RUN_SA is not configured."
    echo "Provide the Cloud Run service account email."
    exit 1

fi

# Check whether the Dataflow service account is provided.
if [[ -z "$DATAFLOW_SA" ]]; then

    echo "ERROR: DATAFLOW_SA is not configured."
    echo "Provide the Dataflow worker service account email."
    exit 1

fi

# Check whether the analyst email is provided.
if [[ -z "$RLS_USER_EMAIL" ]]; then

    echo "ERROR: RLS_USER_EMAIL is not configured."
    echo "Provide the analyst's Google account email."
    exit 1

fi

# Basic email-format validation for the analyst.
if [[ ! "$RLS_USER_EMAIL" =~ ^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$ ]]; then

    echo "ERROR: RLS_USER_EMAIL does not look like a valid email address."
    exit 1

fi

# Display a message when all variables are provided.
echo "Required service account and analyst variables are configured."


# ============================================================
# 5. CHECK GCP AUTHENTICATION AND PROJECT ACCESS
# ============================================================

# Retrieve the currently active authenticated Google account.
ACTIVE_ACCOUNT="$(gcloud auth list \
    --filter="status:ACTIVE" \
    --format="value(account)")"

if [[ -z "$ACTIVE_ACCOUNT" ]]; then
    echo "ERROR: No active Google account found."
    echo "Run: gcloud auth login"
    exit 1

fi

# Use the active account when no separate analyst is specified.
if [[ -z "$RLS_USER_EMAIL" ]]; then
    RLS_USER_EMAIL="$ACTIVE_ACCOUNT"
fi

# Basic validation of the analyst email.
if [[ "$RLS_USER_EMAIL" != *@* ]]; then
    echo "ERROR: RLS_USER_EMAIL is not a valid email address."
    exit 1
fi

# Verify project access.
gcloud projects describe "$PROJECT_ID" >/dev/null

# Configure the active project.
gcloud config set project "$PROJECT_ID"

echo "Authenticated account: $ACTIVE_ACCOUNT"
echo "Project: $PROJECT_ID"
echo "RLS analyst: $RLS_USER_EMAIL"


# ============================================================
# 4. CREATE SERVICE ACCOUNTS IF THEY DO NOT EXIST
# ============================================================

# This function checks whether a service account exists.
# If it does not exist, the function creates it.
ensure_service_account() {

    local SERVICE_ACCOUNT_EMAIL="$1"
    local DISPLAY_NAME="$2"

    # Extract the service account ID from its email address.
    local SERVICE_ACCOUNT_ID="${SERVICE_ACCOUNT_EMAIL%@*}"

    if gcloud iam service-accounts describe \
        "$SERVICE_ACCOUNT_EMAIL" \
        --project="$PROJECT_ID" >/dev/null 2>&1; then

        echo "Service account already exists: $SERVICE_ACCOUNT_EMAIL"

    else

        echo "Creating service account: $SERVICE_ACCOUNT_EMAIL"

        gcloud iam service-accounts create "$SERVICE_ACCOUNT_ID" \
            --project="$PROJECT_ID" \
            --display-name="$DISPLAY_NAME"

        # Allow a short time for the new account to become available.
        sleep 5

        # Verify that creation succeeded.
        gcloud iam service-accounts describe \
            "$SERVICE_ACCOUNT_EMAIL" \
            --project="$PROJECT_ID" >/dev/null
    fi
}

# Verify or create Cloud Run service account.
ensure_service_account \
    "$CLOUD_RUN_SA" \
    "Orders Cloud Run Service Account"

# Verify or create Dataflow service account.
ensure_service_account \
    "$DATAFLOW_SA" \
    "Orders Dataflow Worker Service Account"

echo "Service accounts are available."

# Verify that the raw BigQuery dataset exists.
bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show --dataset "$PROJECT_ID:$RAW_DATASET" >/dev/null

# ============================================================
# 5. VERIFY PUB/SUB RESOURCES
# ============================================================

# Verify the Pub/Sub topic.
gcloud pubsub topics describe "$TOPIC_NAME" \
    --project="$PROJECT_ID" >/dev/null

# Verify the Pub/Sub subscription.
gcloud pubsub subscriptions describe "$SUBSCRIPTION_NAME" \
    --project="$PROJECT_ID" >/dev/null

echo "Pub/Sub topic and subscription are available."


# ============================================================
# 6. VERIFY CLOUD STORAGE BUCKET
# ============================================================

# Verify the existing data lake bucket.
gcloud storage buckets describe "gs://$BUCKET_NAME" \
    --project="$PROJECT_ID" >/dev/null

echo "Cloud Storage bucket is available."


# ============================================================
# 7. VERIFY BIGQUERY DATASETS AND TABLES
# ============================================================

# Verify the raw dataset.
bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show --dataset "$PROJECT_ID:$RAW_DATASET" >/dev/null

# Verify the processed dataset.
bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show --dataset "$PROJECT_ID:$PROCESSED_DATASET" >/dev/null

# Verify the processed orders table.
bq --project_id="$PROJECT_ID" \
    show "$BQ_PROCESSED_TABLE" >/dev/null

# Verify the Dataflow streaming staging table.
bq --project_id="$PROJECT_ID" \
    show "$BQ_STREAM_TABLE" >/dev/null

# Verify the Dataflow error table.
bq --project_id="$PROJECT_ID" \
    show "$BQ_ERROR_TABLE" >/dev/null

echo "Required BigQuery datasets and tables are available."


# ============================================================
# 8. GRANT CLOUD RUN PUB/SUB PERMISSION
# ============================================================

# Allow Cloud Run to publish messages to the streaming topic.
gcloud pubsub topics add-iam-policy-binding "$TOPIC_NAME" \
    --project="$PROJECT_ID" \
    --member="serviceAccount:$CLOUD_RUN_SA" \
    --role="roles/pubsub.publisher" \
    --quiet

echo "Cloud Run Pub/Sub publisher permission configured."


# ============================================================
# 9. GRANT DATAFLOW PROJECT-LEVEL PERMISSIONS
# ============================================================

# Allow the Dataflow service account to execute Dataflow workers.
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/dataflow.worker" \
    --quiet

# Allow Dataflow to create BigQuery jobs.
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/bigquery.jobUser" \
    --quiet

echo "Dataflow project-level permissions configured."


# ============================================================
# 10. GRANT DATAFLOW PUB/SUB PERMISSIONS
# ============================================================

# Allow Dataflow to consume messages from the subscription.
gcloud pubsub subscriptions add-iam-policy-binding "$SUBSCRIPTION_NAME" \
    --project="$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/pubsub.subscriber" \
    --quiet

# Allow Dataflow to inspect subscription configuration.
gcloud pubsub subscriptions add-iam-policy-binding "$SUBSCRIPTION_NAME" \
    --project="$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/pubsub.viewer" \
    --quiet

echo "Dataflow Pub/Sub permissions configured."


# ============================================================
# 11. GRANT DATAFLOW BIGQUERY TABLE PERMISSIONS
# ============================================================

# Allow Dataflow to write streaming records.
bq add-iam-policy-binding \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/bigquery.dataEditor" \
    "$BQ_STREAM_TABLE"

# Allow Dataflow to write invalid records and errors.
bq add-iam-policy-binding \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/bigquery.dataEditor" \
    "$BQ_ERROR_TABLE"

echo "Dataflow BigQuery table permissions configured."


# ============================================================
# 12. GRANT DATAFLOW CLOUD STORAGE PERMISSION
# ============================================================

# Allow Dataflow to manage temporary and staging objects
# in the project data lake bucket.
gcloud storage buckets add-iam-policy-binding "gs://$BUCKET_NAME" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/storage.objectUser" \
    --project="$PROJECT_ID"

echo "Dataflow Cloud Storage permission configured."


# ============================================================
# 13. GRANT DEPLOYMENT ACCOUNT SERVICE ACCOUNT ACCESS
# ============================================================

# Allow the authenticated deployment account to attach
# the Cloud Run service account to a service.
gcloud iam service-accounts add-iam-policy-binding "$CLOUD_RUN_SA" \
    --project="$PROJECT_ID" \
    --member="user:$ACTIVE_ACCOUNT" \
    --role="roles/iam.serviceAccountUser" \
    --quiet

# Allow the authenticated deployment account to attach
# the Dataflow worker service account to a job.
gcloud iam service-accounts add-iam-policy-binding "$DATAFLOW_SA" \
    --project="$PROJECT_ID" \
    --member="user:$ACTIVE_ACCOUNT" \
    --role="roles/iam.serviceAccountUser" \
    --quiet

echo "Deployment account service account permissions configured."


# ============================================================
# 14. GRANT ANALYST BIGQUERY PERMISSIONS
# ============================================================

# Allow the analyst to execute BigQuery queries.
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="user:$RLS_USER_EMAIL" \
    --role="roles/bigquery.jobUser" \
    --quiet

# Allow the analyst to read the processed orders table.
# The row access policy will filter the visible records.
bq add-iam-policy-binding \
    --member="user:$RLS_USER_EMAIL" \
    --role="roles/bigquery.dataViewer" \
    "$BQ_PROCESSED_TABLE"

echo "Analyst BigQuery permissions configured."


# ============================================================
# 15. CREATE NORTH REGION ROW-LEVEL SECURITY POLICY
# ============================================================

echo "Creating North region row-level security policy..."

# Remove the specific legacy policy from the original script.
# That policy filtered for West and could conflict with the
# intended North-region access policy.
bq query \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    --use_legacy_sql=false \
    "
    DROP ROW ACCESS POLICY IF EXISTS region_access_policy
    ON \`$PROJECT_ID.$PROCESSED_DATASET.$PROCESSED_TABLE\`;
    "

# Create or update the intended North-region policy.
bq query \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    --use_legacy_sql=false \
    "
    CREATE OR REPLACE ROW ACCESS POLICY $RLS_POLICY_NAME
    ON \`$PROJECT_ID.$PROCESSED_DATASET.$PROCESSED_TABLE\`
    GRANT TO ('user:$RLS_USER_EMAIL')
    FILTER USING (region = '$RLS_REGION');
    "

echo "North region row-level security policy configured."


# ============================================================
# 16. VERIFY ROW-LEVEL SECURITY POLICY
# ============================================================

echo "Verifying row-level security policy..."

# INFORMATION_SCHEMA provides the policy name and filter predicate.
# It does not provide the grantee list.
bq query \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    --use_legacy_sql=false \
    "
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

# List the table's row access policies.
# This provides a separate check of the policy configuration.
bq ls --row_access_policies \
    "$PROJECT_ID:$PROCESSED_DATASET.$PROCESSED_TABLE"

echo "Row-level security verification completed."


# ============================================================
# 17. DISPLAY FINAL SECURITY CONFIGURATION
# ============================================================

echo "================================================"
echo "GOVERNANCE AND SECURITY SETUP COMPLETED"
echo "================================================"

echo "Project: $PROJECT_ID"
echo "Region: $REGION"

echo "Cloud Run service account: $CLOUD_RUN_SA"
echo "Dataflow service account: $DATAFLOW_SA"

echo "Pub/Sub topic: $TOPIC_NAME"
echo "Pub/Sub subscription: $SUBSCRIPTION_NAME"

echo "Processed table: $BQ_PROCESSED_TABLE"
echo "Streaming table: $BQ_STREAM_TABLE"
echo "Error table: $BQ_ERROR_TABLE"

echo "RLS analyst: $RLS_USER_EMAIL"
echo "RLS policy: $RLS_POLICY_NAME"
echo "Allowed region: $RLS_REGION"

echo "================================================"
echo "SCRIPT FINISHED SUCCESSFULLY"
echo "================================================"
