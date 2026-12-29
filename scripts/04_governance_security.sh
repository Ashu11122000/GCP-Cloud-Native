
#!/bin/bash

# ============================================================
# PURPOSE:
# Configure IAM permissions and BigQuery row-level security.
#
# This script:
# 1. Verifies GCP authentication and project access.
# 2. Verifies Cloud Run and Dataflow service accounts.
# 3. Grants Cloud Run permission to publish messages to Pub/Sub.
# 4. Grants Dataflow permissions to read Pub/Sub messages.
# 5. Grants Dataflow permissions to write into BigQuery.
# 6. Grants Dataflow access to Cloud Storage staging files.
# 7. Grants an analyst permission to query BigQuery.
# 8. Creates a BigQuery row-level security policy.
# 9. Verifies the row-level security policy.
#
# IMPORTANT:
# This script changes IAM permissions and BigQuery security.
# Review the configuration before executing it.
# ============================================================


# ============================================================
# 0. SCRIPT EXECUTION SETTINGS
# ============================================================

# Stop execution when a command fails.
set -Eeuo pipefail

# Display the line number and failed command when an unexpected
# command fails.
trap 'echo "ERROR: Script failed near line $LINENO. Check the command above."' ERR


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

# Store the Google Cloud project ID.
PROJECT_ID="bigquery-practice-lab"

# Store the GCP region.
REGION="us-central1"

# Store the existing Cloud Storage bucket.
BUCKET_NAME="bigquery-practice-lab-data-lake"

# Store the processed BigQuery dataset name.
DATASET_NAME="processed"

# Store the final BigQuery orders table name.
TABLE_NAME="orders"

# Store the complete BigQuery table identifier.
BQ_TABLE="$PROJECT_ID:$DATASET_NAME.$TABLE_NAME"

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
echo "Starting governance and security setup..."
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

# Display a message when both tools are available.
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

# Check whether an active Google account exists.
if [[ -z "$ACTIVE_ACCOUNT" ]]; then

    echo "ERROR: No active GCP account found."
    echo "Run: gcloud auth login"
    exit 1

fi

# Verify that the authenticated account can access the project.
gcloud projects describe "$PROJECT_ID" >/dev/null

# Set the active Google Cloud project.
gcloud config set project "$PROJECT_ID" >/dev/null

# Set the default Compute Engine region.
gcloud config set compute/region "$REGION" >/dev/null

# Display authentication information.
echo "Authenticated account: $ACTIVE_ACCOUNT"
echo "Active GCP project: $PROJECT_ID"
echo "GCP region: $REGION"


# ============================================================
# 6. VERIFY REQUIRED GCP RESOURCES
# ============================================================

# Verify that the Cloud Storage bucket exists.
gcloud storage buckets describe "gs://$BUCKET_NAME" \
    --project="$PROJECT_ID" >/dev/null

# Verify that the Cloud Run service account exists.
gcloud iam service-accounts describe "$CLOUD_RUN_SA" \
    --project="$PROJECT_ID" >/dev/null

# Verify that the Dataflow worker service account exists.
gcloud iam service-accounts describe "$DATAFLOW_SA" \
    --project="$PROJECT_ID" >/dev/null

# Verify that the Pub/Sub topic exists.
gcloud pubsub topics describe "$TOPIC_NAME" \
    --project="$PROJECT_ID" >/dev/null

# Verify that the Pub/Sub subscription exists.
gcloud pubsub subscriptions describe "$SUBSCRIPTION_NAME" \
    --project="$PROJECT_ID" >/dev/null

# Verify that the processed BigQuery dataset exists.
bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show --dataset "$PROJECT_ID:$DATASET_NAME" >/dev/null

# Verify that the raw BigQuery dataset exists.
bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show --dataset "$PROJECT_ID:$RAW_DATASET" >/dev/null

# Verify that the processed orders table exists.
bq --project_id="$PROJECT_ID" \
    show "$BQ_TABLE" >/dev/null

# Verify that the streaming staging table exists.
bq --project_id="$PROJECT_ID" \
    show "$BQ_STREAM_TABLE" >/dev/null

# Verify that the error records table exists.
bq --project_id="$PROJECT_ID" \
    show "$BQ_ERROR_TABLE" >/dev/null

# Display a message when the required resources are available.
echo "Required GCP resources are available."


# ============================================================
# 7. GRANT CLOUD RUN PUB/SUB PERMISSION
# ============================================================

# Grant the Cloud Run service account permission to publish
# messages to the specific Pub/Sub topic.
gcloud pubsub topics add-iam-policy-binding "$TOPIC_NAME" \
    --project="$PROJECT_ID" \
    --member="serviceAccount:$CLOUD_RUN_SA" \
    --role="roles/pubsub.publisher" \
    --quiet

# Display a message after granting publisher permission.
echo "Cloud Run Pub/Sub publisher permission configured."


# ============================================================
# 8. GRANT DATAFLOW WORKER PERMISSIONS
# ============================================================

# Grant the Dataflow service account permission to execute
# Dataflow worker operations.
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/dataflow.worker" \
    --quiet

# Grant the Dataflow service account permission to create
# BigQuery query and load jobs.
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/bigquery.jobUser" \
    --quiet

# Grant the Dataflow service account permission to consume
# messages from the specific Pub/Sub subscription.
gcloud pubsub subscriptions add-iam-policy-binding "$SUBSCRIPTION_NAME" \
    --project="$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/pubsub.subscriber" \
    --quiet

# Display a message after configuring Dataflow permissions.
echo "Dataflow worker and Pub/Sub subscriber permissions configured."


# ============================================================
# 9. GRANT DATAFLOW BIGQUERY TABLE PERMISSIONS
# ============================================================

# Grant Dataflow permission to write into the streaming
# staging table.
bq add-iam-policy-binding \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/bigquery.dataEditor" \
    "$BQ_STREAM_TABLE"

# Grant Dataflow permission to write into the error records table.
bq add-iam-policy-binding \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/bigquery.dataEditor" \
    "$BQ_ERROR_TABLE"

# Display a message after granting BigQuery write permissions.
echo "Dataflow BigQuery table permissions configured."


# ============================================================
# 10. GRANT DATAFLOW CLOUD STORAGE PERMISSION
# ============================================================

# Grant the Dataflow service account permission to create,
# read, update and delete its own Cloud Storage objects.
#
# roles/storage.objectUser is narrower than objectAdmin.
# It does not grant bucket administration permissions.
gcloud storage buckets add-iam-policy-binding "gs://$BUCKET_NAME" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/storage.objectUser" \
    --project="$PROJECT_ID"

# Display a message after granting bucket-level access.
echo "Dataflow Cloud Storage permission configured."


# ============================================================
# 11. VERIFY PROCESSED BIGQUERY TABLE
# ============================================================

# Display the schema and metadata of the processed orders table.
bq --project_id="$PROJECT_ID" \
    show "$BQ_TABLE"

# Display a message after checking the table.
echo "Processed orders table is available."


# ============================================================
# 12. GRANT ANALYST BIGQUERY QUERY PERMISSION
# ============================================================

# Grant the analyst permission to create BigQuery query jobs.
# This permission is granted at project level.
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="user:$RLS_USER_EMAIL" \
    --role="roles/bigquery.jobUser" \
    --quiet

# Grant the analyst permission to read the processed orders table.
# BigQuery row-level security will filter the visible records.
bq add-iam-policy-binding \
    --member="user:$RLS_USER_EMAIL" \
    --role="roles/bigquery.dataViewer" \
    "$BQ_TABLE"

# Display a message after configuring analyst permissions.
echo "Analyst BigQuery query and table permissions configured."


# ============================================================
# 13. CREATE OR REPLACE ROW-LEVEL SECURITY POLICY
# ============================================================

# Display a message before creating the RLS policy.
echo "Creating BigQuery row-level security policy..."

# Create or replace the row access policy.
#
# Policy name:
# north_region_analyst_policy
#
# Authorized analyst:
# RLS_USER_EMAIL
#
# Filter condition:
# region = 'NORTH'
#
# This means the analyst can only view NORTH region records.
bq query \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    --use_legacy_sql=false \
    "
    CREATE OR REPLACE ROW ACCESS POLICY $RLS_POLICY_NAME
    ON \`$PROJECT_ID.$DATASET_NAME.$TABLE_NAME\`
    GRANT TO ('user:$RLS_USER_EMAIL')
    FILTER USING (region = '$ALLOWED_REGION');
    "

# Display a message after the SQL command succeeds.
echo "Row-level security policy created or updated."


# ============================================================
# 14. VERIFY ROW-LEVEL SECURITY POLICY
# ============================================================

# Display a message before checking the policy.
echo "Verifying BigQuery row-level security policy..."

# Query BigQuery metadata to retrieve the RLS configuration.
bq query \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    --use_legacy_sql=false \
    "
    SELECT
        policy_name,
        grantee_list,
        filter_predicate
    FROM
        \`$PROJECT_ID.$DATASET_NAME.INFORMATION_SCHEMA.ROW_ACCESS_POLICIES\`
    WHERE
        table_name = '$TABLE_NAME';
    "

# Display a message after the verification query succeeds.
echo "Row-level security verification completed."


# ============================================================
# 15. DISPLAY FINAL SECURITY CONFIGURATION
# ============================================================

# Print a separator.
echo "================================================"

# Display the final completion message.
echo "GOVERNANCE AND SECURITY SETUP SCRIPT FINISHED"

# Display the Cloud Run service account.
echo "Cloud Run service account: $CLOUD_RUN_SA"

# Display the Dataflow worker service account.
echo "Dataflow service account: $DATAFLOW_SA"

# Display the analyst who received filtered access.
echo "RLS analyst: $RLS_USER_EMAIL"

# Display the protected BigQuery table.
echo "Protected BigQuery table: $BQ_TABLE"

# Display the RLS policy name.
echo "RLS policy: $RLS_POLICY_NAME"

# Display the allowed region.
echo "Allowed region: $ALLOWED_REGION"

# Print the final separator.
echo "================================================"