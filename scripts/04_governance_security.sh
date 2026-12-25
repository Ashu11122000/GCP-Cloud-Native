
#!/bin/bash

# PURPOSE:
# This script configures IAM permissions and BigQuery row-level security.
# It controls which GCP services can access resources and which rows
# an authorized BigQuery user can view.

# Stop the script when a command fails.
set -Eeuo pipefail

# Display the line number if an unexpected command fails.
# trap is a built-in command used to execute a specific action when a particular event or signal occurs.
trap 'echo "ERROR: Script failed near line $LINENO. Check the command above."' ERR


# ============================================================
# 1. GCP CONFIGURATION
# ============================================================

# Store the Google Cloud project ID.
PROJECT_ID="bigquery-practice-lab"

# Store the GCP region used by the project.
REGION="us-central1"

# Store the existing Cloud Storage bucket name.
BUCKET_NAME="bigquery-practice-lab-data-lake"

# Store the BigQuery dataset containing curated orders.
DATASET_NAME="processed"

# Store the final orders table name.
TABLE_NAME="orders"

# Store the complete BigQuery table identifier.
BQ_TABLE="$PROJECT_ID:$DATASET_NAME.$TABLE_NAME"

# Store the Dataflow streaming output table.
DATAFLOW_OUTPUT_TABLE="raw.orders_stream_staging"

# Store the Dataflow error output table.
DATAFLOW_ERROR_TABLE="raw.error_records"

# Display the beginning of the security setup.
echo "================================================"
echo "Starting governance and security setup..."
echo "================================================"


# ============================================================
# 2. CHECK REQUIRED COMMAND-LINE TOOLS
# ============================================================

# Check whether Google Cloud CLI is installed.
# command -v gcloud - checks whether gcloud command exists and is accessible.
# ! - means not. It reverses the result.
# >/dev/null - redirects normal output to /dev/null which means it hides the output.
# 2>&1 - redirect error output to the same destination as normal output which means hides error messages too.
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
# 3. CHECK GCP AUTHENTICATION AND PROJECT ACCESS
# ============================================================

# Retrieve the currently active authenticated Google account.
ACTIVE_ACCOUNT=$(gcloud auth list --filter="status:ACTIVE" --format="value(account)")

# Check whether an active Google account exists.
if [[ -z "$ACTIVE_ACCOUNT" ]]; then
    echo "ERROR: No active GCP account found."
    echo "Run: gcloud auth login"
    exit 1
fi

# Verify that the authenticated account can access the project.
gcloud projects describe "$PROJECT_ID" >/dev/null

# Set the active GCP project for subsequent commands.
gcloud config set project "$PROJECT_ID"

# Display the authenticated account and project.
echo "Authenticated account: $ACTIVE_ACCOUNT"
echo "Active GCP project: $PROJECT_ID"


# ============================================================
# 4. CHECK REQUIRED ENVIRONMENT VARIABLES
# ============================================================

# CLOUD_RUN_SA identifies the service account used by Cloud Run.
# It must be provided before running this script.
CLOUD_RUN_SA="${CLOUD_RUN_SA:-}"

# DATAFLOW_SA identifies the service account used by Dataflow workers.
# It must be provided before running this script.
DATAFLOW_SA="${DATAFLOW_SA:-}"

# RLS_USER_EMAIL identifies the analyst who will receive filtered access.
# It must be provided before running this script.
RLS_USER_EMAIL="${RLS_USER_EMAIL:-}"

# Stop if the Cloud Run service account variable is empty.
if [[ -z "$CLOUD_RUN_SA" ]]; then
    echo "ERROR: Set CLOUD_RUN_SA to your Cloud Run service account email."
    exit 1
fi

# Stop if the Dataflow service account variable is empty.
if [[ -z "$DATAFLOW_SA" ]]; then
    echo "ERROR: Set DATAFLOW_SA to your Dataflow worker service account email."
    exit 1
fi

# Stop if the BigQuery analyst email variable is empty.
if [[ -z "$RLS_USER_EMAIL" ]]; then
    echo "ERROR: Set RLS_USER_EMAIL to the analyst's Google account email."
    exit 1
fi

# Display a message when all three variables are provided.
echo "Required service account and analyst variables are configured."


# ============================================================
# 5. VERIFY SERVICE ACCOUNTS
# ============================================================

# Check whether the Cloud Run service account exists in this project.
gcloud iam service-accounts describe "$CLOUD_RUN_SA" \
    --project="$PROJECT_ID" >/dev/null

# Check whether the Dataflow service account exists in this project.
gcloud iam service-accounts describe "$DATAFLOW_SA" \
    --project="$PROJECT_ID" >/dev/null

# Display a message when both service accounts are found.
echo "Cloud Run and Dataflow service accounts are available."


# ============================================================
# 6. GRANT CLOUD RUN PUB/SUB PERMISSION
# ============================================================

# Store the Pub/Sub topic name used by the Cloud Run producer.
TOPIC_NAME="orders-stream-topic"

# Verify that the Pub/Sub topic exists.
gcloud pubsub topics describe "$TOPIC_NAME" \
    --project="$PROJECT_ID" >/dev/null

# Grant the Cloud Run service account permission to publish messages.
# This permission is applied only to the required Pub/Sub topic.
gcloud pubsub topics add-iam-policy-binding "$TOPIC_NAME" \
    --project="$PROJECT_ID" \
    --member="serviceAccount:$CLOUD_RUN_SA" \
    --role="roles/pubsub.publisher" \
    --quiet

# Display a message after granting publisher permission.
echo "Cloud Run Pub/Sub publisher permission configured."


# ============================================================
# 7. GRANT DATAFLOW WORKER PERMISSIONS
# ============================================================

# Store the Pub/Sub subscription name consumed by Dataflow.
SUBSCRIPTION_NAME="orders-stream-sub"

# Verify that the Pub/Sub subscription exists.
gcloud pubsub subscriptions describe "$SUBSCRIPTION_NAME" \
    --project="$PROJECT_ID" >/dev/null

# Grant the Dataflow service account permission to execute Dataflow workers.
# This role is granted at project level because Dataflow workers use
# multiple project resources while running.
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/dataflow.worker" \
    --quiet

# Grant the Dataflow service account permission to create BigQuery jobs.
# This permission is required for BigQuery operations performed by the pipeline.
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/bigquery.jobUser" \
    --quiet

# Grant the Dataflow service account permission to read messages
# from the specific Pub/Sub subscription.
gcloud pubsub subscriptions add-iam-policy-binding "$SUBSCRIPTION_NAME" \
    --project="$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/pubsub.subscriber" \
    --quiet

# Display a message after configuring Dataflow execution and Pub/Sub access.
echo "Dataflow worker and Pub/Sub subscriber permissions configured."


# ============================================================
# 8. GRANT DATAFLOW BIGQUERY TABLE PERMISSIONS
# ============================================================

# Store the fully qualified BigQuery streaming staging table identifier.
BQ_STREAM_TABLE="$PROJECT_ID:raw.orders_stream_staging"

# Store the fully qualified BigQuery error table identifier.
BQ_ERROR_TABLE="$PROJECT_ID:raw.error_records"

# Grant Dataflow permission to write records into the streaming staging table.
bq add-iam-policy-binding \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/bigquery.dataEditor" \
    "$BQ_STREAM_TABLE"

# Grant Dataflow permission to write error records into the error table.
bq add-iam-policy-binding \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/bigquery.dataEditor" \
    "$BQ_ERROR_TABLE"

# Display a message after granting BigQuery write permissions.
echo "Dataflow BigQuery table permissions configured."


# ============================================================
# 9. GRANT DATAFLOW CLOUD STORAGE PERMISSION
# ============================================================

# Grant Dataflow access to create, read, update and delete objects
# in the specific bucket used for temporary and staging files.
gcloud storage buckets add-iam-policy-binding "gs://$BUCKET_NAME" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/storage.objectAdmin" \
    --project="$PROJECT_ID"

# Display a message after granting bucket-level access.
echo "Dataflow Cloud Storage bucket permission configured."


# ============================================================
# 10. CHECK THE PROCESSED BIGQUERY TABLE
# ============================================================

# Verify that the processed BigQuery dataset exists.
bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show --dataset "$PROJECT_ID:$DATASET_NAME" >/dev/null

# Display a message when the dataset exists.
echo "Processed BigQuery dataset is available."

# Display the schema and metadata of the processed orders table.
bq --project_id="$PROJECT_ID" \
    show "$BQ_TABLE"

# Display a message after checking the table.
echo "Processed orders table is available."


# ============================================================
# 11. GRANT ANALYST BIGQUERY QUERY PERMISSION
# ============================================================

# Grant the analyst permission to create BigQuery query jobs.
# This permission is granted at project level.
gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="user:$RLS_USER_EMAIL" \
    --role="roles/bigquery.jobUser" \
    --quiet

# Grant the analyst permission to read the processed orders table.
# Row-level security will filter the rows visible to this user.
bq add-iam-policy-binding \
    --member="user:$RLS_USER_EMAIL" \
    --role="roles/bigquery.dataViewer" \
    "$BQ_TABLE"

# Display a message after granting analyst query and table access.
echo "Analyst BigQuery query and table permissions configured."


# ============================================================
# 12. CREATE OR REPLACE ROW-LEVEL SECURITY POLICY
# ============================================================

# Display a message before creating the row-level security policy.
echo "Creating BigQuery row-level security policy..."

# Create or update the policy named region_access_policy.
# The analyst will only see rows where region equals West.
bq query \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    --use_legacy_sql=false \
    "
    CREATE OR REPLACE ROW ACCESS POLICY region_access_policy
    ON \`$PROJECT_ID.$DATASET_NAME.$TABLE_NAME\`
    GRANT TO ('user:$RLS_USER_EMAIL')
    FILTER USING (region = 'West');
    "

# Display a message after the SQL command succeeds.
echo "Row-level security policy created or updated."


# ============================================================
# 13. VERIFY ROW-LEVEL SECURITY POLICY
# ============================================================

# Display a message before checking the policy.
echo "Verifying BigQuery row-level security policy..."

# Query BigQuery metadata to retrieve the policy configuration.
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
echo "Row-level security verification query completed."


# ============================================================
# 14. DISPLAY FINAL SECURITY CONFIGURATION
# ============================================================

# Print a separator for easier reading.
echo "================================================"

# Display the final completion message.
echo "GOVERNANCE AND SECURITY SETUP SCRIPT FINISHED"

# Display the Cloud Run service account.
echo "Cloud Run service account: $CLOUD_RUN_SA"

# Display the Dataflow worker service account.
echo "Dataflow service account: $DATAFLOW_SA"

# Display the analyst who received filtered access.
echo "RLS analyst: $RLS_USER_EMAIL"

# Display the BigQuery table protected by row-level security.
echo "Protected BigQuery table: $BQ_TABLE"

# Display the row filter configured for the analyst.
echo "Allowed region: West"

# Print the final separator.
echo "================================================"
