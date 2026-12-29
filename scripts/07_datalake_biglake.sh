
#!/bin/bash

# ==========================================================
# PURPOSE:
# Create BigLake external tables using Parquet and Avro files
# stored in Google Cloud Storage.
#
# BigLake allows BigQuery to query files directly from GCS
# without copying those files into native BigQuery tables.
#
# This script:
# 1. Configures GCP authentication.
# 2. Checks the required GCP resources.
# 3. Enables the required Google Cloud APIs.
# 4. Creates a BigQuery Cloud Resource Connection.
# 5. Retrieves the connection service account.
# 6. Grants the connection service account GCS read access.
# 7. Creates BigLake Parquet and Avro external tables.
# 8. Verifies and tests both tables.
# ==========================================================


# ==========================================================
# 0. BASH CONFIGURATION AND ERROR HANDLING
# ==========================================================

set -Eeuo pipefail

# Display the line number when a command fails.
trap 'status=$?; echo "ERROR: BigLake setup failed near line $LINENO (exit code: $status). Check the command above."; exit "$status"' ERR


# ==========================================================
# 2. GCP PROJECT CONFIGURATION
# ==========================================================

PROJECT_ID="bigquery-practice-lab"
REGION="us-central1"

BUCKET_NAME="bigquery-practice-lab-data-lake"
GCS_URI="gs://$BUCKET_NAME"


# ==========================================================
# 3. BIGQUERY CONFIGURATION
# ==========================================================

RAW_DATASET="raw"

CONNECTION_ID="orders-biglake-connection"

CONNECTION_FULL_NAME="$PROJECT_ID.$REGION.$CONNECTION_ID"

PARQUET_TABLE="bl_orders_parquet"
AVRO_TABLE="bl_orders_avro"


# ==========================================================
# 4. CLOUD STORAGE FILE CONFIGURATION
# ==========================================================

# IMPORTANT:
# The batch files are stored inside the batch/ folder.
# They are NOT stored directly in the bucket root.

GCS_BATCH_FOLDER="$GCS_URI/batch"

PARQUET_URI="$GCS_BATCH_FOLDER/orders_batch.parquet"
AVRO_URI="$GCS_BATCH_FOLDER/orders_batch.avro"


# ==========================================================
# 5. STARTING MESSAGE
# ==========================================================

echo "=========================================="
echo "STARTING BIGLAKE INTEGRATION SETUP"
echo "=========================================="

echo "GCP Project: $PROJECT_ID"
echo "GCP Region: $REGION"
echo "GCS Bucket: $GCS_URI"

echo "Parquet file: $PARQUET_URI"
echo "Avro file: $AVRO_URI"


# ==========================================================
# 6. CHECK REQUIRED COMMAND-LINE TOOLS
# ==========================================================

echo "Checking required command-line tools..."

for COMMAND in gcloud bq python; do

    if ! command -v "$COMMAND" >/dev/null 2>&1; then

        echo "ERROR: Required command not found: $COMMAND"
        exit 1

    fi

done

echo "Required command-line tools are available."


# ==========================================================
# 6. VERIFY GCP AUTHENTICATION
# ==========================================================

echo "Checking Google Cloud authentication..."

ACTIVE_ACCOUNT=$(gcloud auth list \
    --filter="status:ACTIVE" \
    --format="value(account)")

if [[ -z "$ACTIVE_ACCOUNT" ]]; then

    echo "ERROR: No active Google Cloud account found."
    echo "Run: gcloud auth login"

    exit 1

fi

gcloud projects describe "$PROJECT_ID" >/dev/null

gcloud config set project "$PROJECT_ID"

echo "Authenticated account: $ACTIVE_ACCOUNT"
echo "Active project: $PROJECT_ID"


# ==========================================================
# 8. ENABLE REQUIRED GOOGLE CLOUD APIS
# ==========================================================

echo "Enabling required Google Cloud APIs..."

gcloud services enable \
    bigquery.googleapis.com \
    bigqueryconnection.googleapis.com \
    storage.googleapis.com \
    --project="$PROJECT_ID"

echo "Required Google Cloud APIs are enabled."


# ==========================================================
# 8. VERIFY BIGQUERY RAW DATASET
# ==========================================================

echo "Checking BigQuery raw dataset..."

if ! bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show --dataset "$PROJECT_ID:$RAW_DATASET" \
    >/dev/null 2>&1; then

    echo "ERROR: BigQuery dataset '$RAW_DATASET' does not exist."
    echo "Create the raw dataset before running this script."

    exit 1

fi

echo "BigQuery raw dataset exists."


# ==========================================================
# 9. VERIFY CLOUD STORAGE PARQUET FILE
# ==========================================================

echo "Checking Cloud Storage bucket..."

# Verify that the Cloud Storage bucket exists.
if ! gcloud storage buckets describe "$GCS_URI" \
    --project="$PROJECT_ID" >/dev/null 2>&1; then

if ! gcloud storage ls "$PARQUET_URI" >/dev/null 2>&1; then

    echo "ERROR: Parquet file not found:"
    echo "$PARQUET_URI"

    echo "Available objects under the batch folder:"

    gcloud storage ls "$GCS_BATCH_FOLDER/" || true

    echo "Check the actual object name and location."

    exit 1

fi

echo "Parquet file found."


# ==========================================================
# 10. VERIFY CLOUD STORAGE AVRO FILE
# ==========================================================

echo "Checking Avro file in Cloud Storage..."

if ! gcloud storage ls "$AVRO_URI" >/dev/null 2>&1; then

    echo "ERROR: Avro file not found:"
    echo "$AVRO_URI"

    echo "Available objects under the batch folder:"

    gcloud storage ls "$GCS_BATCH_FOLDER/" || true

    echo "Check the actual object name and location."

    exit 1

fi

echo "Avro file found."


# ==========================================================
# 11. CREATE OR REUSE BIGQUERY CLOUD RESOURCE CONNECTION
# ==========================================================

echo "Checking BigQuery Cloud Resource Connection..."

if bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show --connection "$CONNECTION_FULL_NAME" \
    >/dev/null 2>&1; then

    echo "BigQuery connection already exists:"
    echo "$CONNECTION_FULL_NAME"

else

    echo "Creating BigQuery Cloud Resource Connection..."

    bq mk --connection \
        --location="$REGION" \
        --project_id="$PROJECT_ID" \
        --connection_type=CLOUD_RESOURCE \
        "$CONNECTION_ID"

    echo "BigQuery connection created."

fi

echo "BigQuery connection is available."


# ==========================================================
# 12. RETRIEVE CONNECTION SERVICE ACCOUNT
# ==========================================================

echo "Retrieving BigQuery connection service account..."

CONNECTION_DETAILS=$(bq show \
    --connection \
    --format=prettyjson \
    "$CONNECTION_FULL_NAME")"


# Extract the service account email from the connection JSON.
#
# Different CLI/API response representations may expose the
# service account under cloudResource or properties.
# Check both representations.

CONNECTION_SERVICE_ACCOUNT=$(printf '%s\n' "$CONNECTION_DETAILS" |
python -c '
import json
import sys

data = json.load(sys.stdin)

def parse_object(value):
    if isinstance(value, str):
        try:
            return json.loads(value)
        except json.JSONDecodeError:
            return {}
    if isinstance(value, dict):
        return value
    return {}

properties = parse_object(data.get("properties", {}))
cloud_resource = parse_object(data.get("cloudResource", {}))

service_account = (
    cloud_resource.get("serviceAccountId")
    or properties.get("serviceAccountId")
    or parse_object(properties.get("cloudResource", {})).get("serviceAccountId")
    or data.get("serviceAccountId")
)

if not service_account:
    print("ERROR: Connection service account was not found.",
          file=sys.stderr)
    sys.exit(1)

print(service_account)
')"


if [[ -z "$CONNECTION_SERVICE_ACCOUNT" ]]; then

    echo "ERROR: BigQuery connection service account is empty."
    exit 1

fi

echo "BigQuery Connection Service Account:"
echo "$CONNECTION_SERVICE_ACCOUNT"


# ==========================================================
# 13. GRANT CLOUD STORAGE READ PERMISSIONS
# ==========================================================

echo "Granting Cloud Storage read permissions..."

# The BigQuery connection service account needs permission
# to read the Parquet and Avro objects from the bucket.
#
# roles/storage.objectViewer grants object listing and reading.
# It does not grant permission to delete objects.

gcloud storage buckets add-iam-policy-binding "$GCS_URI" \
    --member="serviceAccount:$CONNECTION_SERVICE_ACCOUNT" \
    --role="roles/storage.objectViewer" \
    --project="$PROJECT_ID"

echo "Cloud Storage read permission configured."


# ==========================================================
# 17. WAIT FOR IAM PERMISSION PROPAGATION
# ==========================================================

echo "Waiting for IAM permission propagation..."

sleep 30

echo "Continuing BigLake setup..."


# ==========================================================
# 18. CREATE BIGLAKE PARQUET EXTERNAL TABLE
# ==========================================================

echo "Creating BigLake Parquet external table..."

PARQUET_SQL="
CREATE OR REPLACE EXTERNAL TABLE
\`$PROJECT_ID.$RAW_DATASET.$PARQUET_TABLE\`

WITH CONNECTION
\`$CONNECTION_FULL_NAME\`

OPTIONS (
    format = 'PARQUET',
    uris = ['$PARQUET_URI']
);
"

bq query \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    --use_legacy_sql=false \
    "$PARQUET_SQL"

echo "BigLake Parquet table created successfully."


# ==========================================================
# 19. CREATE BIGLAKE AVRO EXTERNAL TABLE
# ==========================================================

echo "Creating BigLake Avro external table..."

AVRO_SQL="
CREATE OR REPLACE EXTERNAL TABLE
\`$PROJECT_ID.$RAW_DATASET.$AVRO_TABLE\`

WITH CONNECTION
\`$CONNECTION_FULL_NAME\`

OPTIONS (
    format = 'AVRO',
    uris = ['$AVRO_URI']
);
"

bq query \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    --use_legacy_sql=false \
    "$AVRO_SQL"

echo "BigLake Avro table created successfully."


# ==========================================================
# 20. VERIFY BIGLAKE PARQUET TABLE
# ==========================================================

echo "=========================================="
echo "VERIFYING BIGLAKE PARQUET TABLE"
echo "=========================================="

bq show \
    --project_id="$PROJECT_ID" \
    --format=prettyjson \
    "$PROJECT_ID:$RAW_DATASET.$PARQUET_TABLE"


# ==========================================================
# 21. VERIFY BIGLAKE AVRO TABLE
# ==========================================================

echo "=========================================="
echo "VERIFYING BIGLAKE AVRO TABLE"
echo "=========================================="

bq show \
    --project_id="$PROJECT_ID" \
    --format=prettyjson \
    "$PROJECT_ID:$RAW_DATASET.$AVRO_TABLE"


# ==========================================================
# 22. TEST BIGLAKE PARQUET TABLE
# ==========================================================

echo "=========================================="
echo "TESTING BIGLAKE PARQUET TABLE"
echo "=========================================="

bq query \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    --use_legacy_sql=false \
    "SELECT * FROM \`$PROJECT_ID.$RAW_DATASET.$PARQUET_TABLE\` LIMIT 5;"

echo "Parquet table query completed."


# ==========================================================
# 23. TEST BIGLAKE AVRO TABLE
# ==========================================================

echo "=========================================="
echo "TESTING BIGLAKE AVRO TABLE"
echo "=========================================="

bq query \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    --use_legacy_sql=false \
    "SELECT * FROM \`$PROJECT_ID.$RAW_DATASET.$AVRO_TABLE\` LIMIT 5;"

echo "Avro table query completed."


# ==========================================================
# 24. COMPLETION MESSAGE
# ==========================================================

echo "=========================================="
echo "BIGLAKE INTEGRATION COMPLETED SUCCESSFULLY"
echo "=========================================="

echo "Project: $PROJECT_ID"
echo "Region: $REGION"

echo "BigQuery Connection:"
echo "$CONNECTION_FULL_NAME"

# Display the connection service account.
echo "Connection Service Account: $CONNECTION_SERVICE_ACCOUNT"

# Display the Parquet table.
echo "BigLake Parquet Table:"
echo "$PROJECT_ID.$RAW_DATASET.$PARQUET_TABLE"

# Display the Avro table.
echo "BigLake Avro Table:"
echo "$PROJECT_ID.$RAW_DATASET.$AVRO_TABLE"

# Display the GCS bucket.
echo "GCS Bucket: $GCS_URI"

# Display the source file locations.
echo "Parquet File: $PARQUET_URI"
echo "Avro File: $AVRO_URI"

echo "Parquet Source:"
echo "$PARQUET_URI"

echo "Avro Source:"
echo "$AVRO_URI"

echo "=========================================="
echo "BIGLAKE SETUP AND VERIFICATION COMPLETED"
echo "=========================================="
