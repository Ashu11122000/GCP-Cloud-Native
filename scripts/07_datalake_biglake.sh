
#!/bin/bash

# ==========================================================
# FILE: scripts/07_datalake_biglake.sh
# PROJECT: GCP Cloud-Native Data Platform
#
# PURPOSE:
# 1. Configure GCP authentication.
# 2. Configure Python for Google Cloud CLI and BigQuery CLI.
# 3. Verify the required GCP resources.
# 4. Enable required Google Cloud APIs.
# 5. Create or reuse a BigQuery Cloud Resource Connection.
# 6. Retrieve the connection service account.
# 7. Grant the service account GCS object read access.
# 8. Create BigLake Parquet and Avro external tables.
# 9. Verify and query both tables.
#
# ARCHITECTURE:
#
# GCS Bucket
#    |
#    |-- batch/orders_batch.parquet
#    |          |
#    |          v
#    |    BigLake Parquet Table
#    |
#    |-- batch/orders_batch.avro
#               |
#               v
#         BigLake Avro Table
#
# Both tables are created in the BigQuery raw dataset.
#
# IMPORTANT:
# BigLake external tables query files directly in GCS.
# The source files are not copied into native BigQuery tables.
# ==========================================================

set -Eeuo pipefail

trap 'status=$?; echo "ERROR: BigLake setup failed near line $LINENO (exit code: $status). Check the command above." >&2; exit "$status"' ERR


# ==========================================================
# 1. FIND PROJECT ROOT
# ==========================================================

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"

cd "$PROJECT_ROOT"

echo "Project directory: $PROJECT_ROOT"


# ==========================================================
# 2. CONFIGURE GOOGLE CLOUD AUTHENTICATION
# ==========================================================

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


# ==========================================================
# 3. CONFIGURE PYTHON FOR GOOGLE CLOUD CLI
# ==========================================================

echo
echo "Configuring Python interpreter..."

PYTHON_CANDIDATE=""

# First preference: activated virtual environment.
if [[ -n "${VIRTUAL_ENV:-}" ]]; then

    if [[ -x "$VIRTUAL_ENV/Scripts/python.exe" ]]; then

        PYTHON_CANDIDATE="$VIRTUAL_ENV/Scripts/python.exe"

    elif [[ -x "$VIRTUAL_ENV/bin/python" ]]; then

        PYTHON_CANDIDATE="$VIRTUAL_ENV/bin/python"

    fi

fi

# Second preference: project .venv.
if [[ -z "$PYTHON_CANDIDATE" ]] &&
   [[ -x "$PROJECT_ROOT/.venv/Scripts/python.exe" ]]; then

    PYTHON_CANDIDATE="$PROJECT_ROOT/.venv/Scripts/python.exe"

fi

# Third preference: project venv.
if [[ -z "$PYTHON_CANDIDATE" ]] &&
   [[ -x "$PROJECT_ROOT/venv/Scripts/python.exe" ]]; then

    PYTHON_CANDIDATE="$PROJECT_ROOT/venv/Scripts/python.exe"

fi

# Fourth preference: WSL virtual environment.
if [[ -z "$PYTHON_CANDIDATE" ]] &&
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

    echo "ERROR: Python interpreter not found."
    exit 1

fi

# Convert Python path for Windows Google Cloud SDK.
if command -v cygpath >/dev/null 2>&1; then

    CLOUDSDK_PYTHON_PATH="$(cygpath -w "$PYTHON_CANDIDATE")"

else

    CLOUDSDK_PYTHON_PATH="$PYTHON_CANDIDATE"

fi

export CLOUDSDK_PYTHON="$CLOUDSDK_PYTHON_PATH"

echo "Selected Python: $PYTHON_CANDIDATE"
echo "CLOUDSDK_PYTHON: $CLOUDSDK_PYTHON"

"$PYTHON_CANDIDATE" --version


# ==========================================================
# 4. GCP PROJECT CONFIGURATION
# ==========================================================

PROJECT_ID="bigquery-practice-lab"
REGION="us-central1"

BUCKET_NAME="bigquery-practice-lab-data-lake"
GCS_URI="gs://$BUCKET_NAME"


# ==========================================================
# 5. BIGQUERY CONFIGURATION
# ==========================================================

RAW_DATASET="raw"

CONNECTION_ID="orders-biglake-connection"

CONNECTION_FULL_NAME="$PROJECT_ID.$REGION.$CONNECTION_ID"

PARQUET_TABLE="bl_orders_parquet"
AVRO_TABLE="bl_orders_avro"


# ==========================================================
# 6. CLOUD STORAGE FILE CONFIGURATION
# ==========================================================

GCS_BATCH_FOLDER="$GCS_URI/batch"

PARQUET_URI="$GCS_BATCH_FOLDER/orders_batch.parquet"
AVRO_URI="$GCS_BATCH_FOLDER/orders_batch.avro"


# ==========================================================
# 7. STARTING MESSAGE
# ==========================================================

echo
echo "=========================================================="
echo "STARTING BIGLAKE INTEGRATION SETUP"
echo "=========================================================="

echo "Project: $PROJECT_ID"
echo "Region: $REGION"
echo "Bucket: $GCS_URI"

echo "Parquet file: $PARQUET_URI"
echo "Avro file: $AVRO_URI"

echo "Connection: $CONNECTION_FULL_NAME"


# ==========================================================
# 8. CHECK REQUIRED COMMAND-LINE TOOLS
# ==========================================================

echo
echo "Checking required command-line tools..."

for COMMAND in gcloud bq; do

    if ! command -v "$COMMAND" >/dev/null 2>&1; then

        echo "ERROR: Required command not found: $COMMAND"
        exit 1

    fi

    echo "Available command: $COMMAND"

done

echo "Python interpreter: $PYTHON_CANDIDATE"


# ==========================================================
# 9. VERIFY GOOGLE CLOUD CLI AND BIGQUERY CLI
# ==========================================================

echo
echo "Checking Google Cloud CLI..."

gcloud --version

echo
echo "Checking BigQuery CLI..."

bq version

echo "Google Cloud CLI and BigQuery CLI are operational."


# ==========================================================
# 10. VERIFY GCP AUTHENTICATION
# ==========================================================

echo
echo "Checking Google Cloud authentication..."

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

gcloud projects describe "$PROJECT_ID" >/dev/null

gcloud config set project "$PROJECT_ID" --quiet >/dev/null

echo "Authenticated account: $ACTIVE_ACCOUNT"
echo "Active project: $PROJECT_ID"


# ==========================================================
# 11. ENABLE REQUIRED GOOGLE CLOUD APIS
# ==========================================================

echo
echo "Enabling required Google Cloud APIs..."

gcloud services enable \
    bigquery.googleapis.com \
    bigqueryconnection.googleapis.com \
    storage.googleapis.com \
    --project="$PROJECT_ID"

echo "Required Google Cloud APIs are enabled."


# ==========================================================
# 12. VERIFY BIGQUERY RAW DATASET
# ==========================================================

echo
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
# 13. VERIFY CLOUD STORAGE BUCKET
# ==========================================================

echo
echo "Checking Cloud Storage bucket..."

if ! gcloud storage buckets describe "$GCS_URI" \
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    echo "ERROR: Cloud Storage bucket does not exist:"
    echo "$GCS_URI"

    exit 1

fi

echo "Cloud Storage bucket exists."


# ==========================================================
# 14. VERIFY PARQUET FILE
# ==========================================================

echo
echo "Checking Parquet file..."

if ! gcloud storage ls "$PARQUET_URI" >/dev/null 2>&1; then

    echo "ERROR: Parquet file not found:"
    echo "$PARQUET_URI"

    echo
    echo "Available objects under batch folder:"

    gcloud storage ls "$GCS_BATCH_FOLDER/" || true

    exit 1

fi

echo "Parquet file found: $PARQUET_URI"


# ==========================================================
# 15. VERIFY AVRO FILE
# ==========================================================

echo
echo "Checking Avro file..."

if ! gcloud storage ls "$AVRO_URI" >/dev/null 2>&1; then

    echo "ERROR: Avro file not found:"
    echo "$AVRO_URI"

    echo
    echo "Available objects under batch folder:"

    gcloud storage ls "$GCS_BATCH_FOLDER/" || true

    exit 1

fi

echo "Avro file found: $AVRO_URI"


# ==========================================================
# 16. CREATE OR REUSE BIGQUERY CLOUD RESOURCE CONNECTION
# ==========================================================

echo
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
# 17. RETRIEVE CONNECTION SERVICE ACCOUNT
# ==========================================================

echo
echo "Retrieving connection service account..."

CONNECTION_DETAILS="$(
    bq show \
        --connection \
        --format=prettyjson \
        "$CONNECTION_FULL_NAME"
)"

# Extract service account from the connection JSON.
# Supports common API/CLI field representations.

CONNECTION_SERVICE_ACCOUNT="$(
    printf '%s\n' "$CONNECTION_DETAILS" |
    "$PYTHON_CANDIDATE" -c '
import json
import sys

data = json.load(sys.stdin)

def find_service_account(value):

    if isinstance(value, dict):

        for key in (
            "serviceAccountId",
            "service_account_id"
        ):

            candidate = value.get(key)

            if isinstance(candidate, str) and candidate:
                return candidate

        for nested_value in value.values():

            result = find_service_account(nested_value)

            if result:
                return result

    elif isinstance(value, list):

        for item in value:

            result = find_service_account(item)

            if result:
                return result

    return None

service_account = find_service_account(data)

if not service_account:

    print(
        "ERROR: Connection service account was not found.",
        file=sys.stderr
    )

    sys.exit(1)

print(service_account)
'
)"

if [[ -z "$CONNECTION_SERVICE_ACCOUNT" ]]; then

    echo "ERROR: BigQuery connection service account is empty."
    exit 1

fi

echo "BigQuery Connection Service Account:"
echo "$CONNECTION_SERVICE_ACCOUNT"


# ==========================================================
# 18. GRANT CLOUD STORAGE READ PERMISSIONS
# ==========================================================

echo
echo "Granting Cloud Storage read permissions..."

# BigQuery uses this service account to read source files.
#
# roles/storage.objectViewer:
# - Allows reading objects.
# - Allows listing objects.
# - Does not grant object deletion.

gcloud storage buckets add-iam-policy-binding "$GCS_URI" \
    --member="serviceAccount:$CONNECTION_SERVICE_ACCOUNT" \
    --role="roles/storage.objectViewer" \
    --project="$PROJECT_ID"

echo "Cloud Storage read permission configured."


# ==========================================================
# 19. WAIT FOR IAM PERMISSION PROPAGATION
# ==========================================================

echo
echo "Waiting for IAM permission propagation..."

sleep 30

echo "Continuing BigLake setup..."


# ==========================================================
# 20. CREATE BIGLAKE PARQUET EXTERNAL TABLE
# ==========================================================

echo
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
# 21. CREATE BIGLAKE AVRO EXTERNAL TABLE
# ==========================================================

echo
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
# 22. VERIFY BIGLAKE PARQUET TABLE
# ==========================================================

echo
echo "=========================================================="
echo "VERIFYING BIGLAKE PARQUET TABLE"
echo "=========================================================="

bq show \
    --project_id="$PROJECT_ID" \
    --format=prettyjson \
    "$PROJECT_ID:$RAW_DATASET.$PARQUET_TABLE"


# ==========================================================
# 23. VERIFY BIGLAKE AVRO TABLE
# ==========================================================

echo
echo "=========================================================="
echo "VERIFYING BIGLAKE AVRO TABLE"
echo "=========================================================="

bq show \
    --project_id="$PROJECT_ID" \
    --format=prettyjson \
    "$PROJECT_ID:$RAW_DATASET.$AVRO_TABLE"


# ==========================================================
# 24. TEST BIGLAKE PARQUET TABLE
# ==========================================================

echo
echo "=========================================================="
echo "TESTING BIGLAKE PARQUET TABLE"
echo "=========================================================="

bq query \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    --use_legacy_sql=false \
    "SELECT * FROM \`$PROJECT_ID.$RAW_DATASET.$PARQUET_TABLE\` LIMIT 5;"

echo "Parquet table query completed."


# ==========================================================
# 25. TEST BIGLAKE AVRO TABLE
# ==========================================================

echo
echo "=========================================================="
echo "TESTING BIGLAKE AVRO TABLE"
echo "=========================================================="

bq query \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    --use_legacy_sql=false \
    "SELECT * FROM \`$PROJECT_ID.$RAW_DATASET.$AVRO_TABLE\` LIMIT 5;"

echo "Avro table query completed."


# ==========================================================
# 26. COMPLETION MESSAGE
# ==========================================================

echo
echo "=========================================================="
echo "BIGLAKE INTEGRATION COMPLETED SUCCESSFULLY"
echo "=========================================================="

echo "Project: $PROJECT_ID"
echo "Region: $REGION"

echo
echo "BIGQUERY CONNECTION"
echo "$CONNECTION_FULL_NAME"

echo
echo "CONNECTION SERVICE ACCOUNT"
echo "$CONNECTION_SERVICE_ACCOUNT"

echo
echo "BIGLAKE PARQUET TABLE"
echo "$PROJECT_ID.$RAW_DATASET.$PARQUET_TABLE"

echo
echo "BIGLAKE AVRO TABLE"
echo "$PROJECT_ID.$RAW_DATASET.$AVRO_TABLE"

echo
echo "CLOUD STORAGE BUCKET"
echo "$GCS_URI"

echo
echo "PARQUET SOURCE"
echo "$PARQUET_URI"

echo
echo "AVRO SOURCE"
echo "$AVRO_URI"

echo
echo "=========================================================="
echo "BIGLAKE SETUP AND VERIFICATION COMPLETED"
echo "=========================================================="
