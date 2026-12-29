
#!/bin/bash

# ============================================================
# FILE: scripts/02_batch_load.sh
# PROJECT: GCP Cloud-Native Data Platform
#
# PURPOSE:
# Upload Parquet and Avro files to GCS and load them into
# a BigQuery staging table.
#
# FLOW:
# Local Parquet + Avro
#          |
#          v
#    GCS Batch Folder
#          |
#          v
#    BigQuery raw Dataset
#          |
#          v
#    orders_batch_staging
#
# IMPORTANT:
# 1. Uploads Parquet and Avro files to GCS.
# 2. Creates the raw dataset if it does not exist.
# 3. Loads Parquet using WRITE_TRUNCATE.
# 4. Appends Avro records using WRITE_APPEND.
# 5. Verifies the final BigQuery table and record count.
#
# WARNING:
# Existing GCS objects with the same names are overwritten.
# Existing staging table data is replaced by the Parquet load.
# ============================================================


# ============================================================
# STEP 1: ENABLE SCRIPT SAFETY SETTINGS
# ============================================================

set -Eeuo pipefail

# Display the failing line and command.
trap 'STATUS=$?; echo "ERROR: Batch ingestion failed near line $LINENO (exit code: $STATUS)."; echo "Failed command: $BASH_COMMAND"; exit "$STATUS"' ERR


# ============================================================
# STEP 2: IDENTIFY PROJECT DIRECTORY
# ============================================================

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"

cd "$PROJECT_ROOT"


# ============================================================
# STEP 3: CONFIGURE PYTHON FOR GOOGLE CLOUD CLI
# ============================================================

# BigQuery CLI uses the Python interpreter configured for
# Google Cloud CLI.
#
# Git Bash may not resolve the python3.14 command expected
# by the installed Google Cloud SDK.
#
# Explicitly configure the available Python executable.

if command -v python >/dev/null 2>&1; then

    PYTHON_BIN="$(command -v python)"

elif command -v python3 >/dev/null 2>&1; then

    PYTHON_BIN="$(command -v python3)"

else

    echo "ERROR: Python interpreter not found."
    echo "Install Python or make it available in PATH."
    exit 1

fi

export CLOUDSDK_PYTHON="$PYTHON_BIN"

echo "Using Python interpreter: $CLOUDSDK_PYTHON"

"$CLOUDSDK_PYTHON" --version


# ============================================================
# STEP 4: CONFIGURE GOOGLE CLOUD AUTHENTICATION
# ============================================================

# Git Bash uses Windows-style mounted paths such as /c/Users.
# WSL uses paths such as /mnt/c/Users.
#
# Keep the currently configured Google Cloud credentials
# unless the Windows configuration is available.

if [[ -n "${APPDATA:-}" ]] && command -v cygpath >/dev/null 2>&1; then

    WINDOWS_GCLOUD_CONFIG="$(cygpath -u "$APPDATA")/gcloud"

    if [[ -d "$WINDOWS_GCLOUD_CONFIG" ]]; then

        export CLOUDSDK_CONFIG="$WINDOWS_GCLOUD_CONFIG"

        echo "Using Windows Google Cloud authentication configuration."

    else

        echo "Using the default Google Cloud configuration."

    fi

elif [[ -d "/c/Users/Ashish/AppData/Roaming/gcloud" ]]; then

    export CLOUDSDK_CONFIG="/c/Users/Ashish/AppData/Roaming/gcloud"

    echo "Using Windows Google Cloud authentication configuration."

else

    echo "Using the default Google Cloud configuration."

fi


# ============================================================
# STEP 5: DEFINE GCP CONFIGURATION
# ============================================================

PROJECT_ID="bigquery-practice-lab"

REGION="us-central1"

BUCKET_NAME="bigquery-practice-lab-data-lake"

DATASET_NAME="raw"

TABLE_NAME="orders_batch_staging"

PARQUET_FILE="data/orders_batch.parquet"

AVRO_FILE="data/orders_batch.avro"

GCS_BATCH_PATH="gs://$BUCKET_NAME/batch/"

BQ_TABLE="$PROJECT_ID:$DATASET_NAME.$TABLE_NAME"

BQ_TABLE_SQL="$PROJECT_ID.$DATASET_NAME.$TABLE_NAME"


# ============================================================
# STEP 6: DISPLAY CONFIGURATION
# ============================================================

echo ""
echo "============================================================"
echo "Starting GCP batch data ingestion..."
echo "============================================================"

echo "Project:       $PROJECT_ID"
echo "Region:        $REGION"
echo "Bucket:        $BUCKET_NAME"
echo "Dataset:       $DATASET_NAME"
echo "Table:         $TABLE_NAME"
echo "Project dir:   $PROJECT_ROOT"
echo "Python:        $CLOUDSDK_PYTHON"


# ============================================================
# STEP 7: VERIFY REQUIRED COMMAND-LINE TOOLS
# ============================================================

for COMMAND in gcloud bq ls; do

    if ! command -v "$COMMAND" >/dev/null 2>&1; then

        echo "ERROR: Required command not found: $COMMAND"
        exit 1

    fi

done

echo "Required command-line tools verified."


# ============================================================
# STEP 8: VERIFY PYTHON AND BIGQUERY CLI
# ============================================================

if ! "$CLOUDSDK_PYTHON" --version >/dev/null 2>&1; then

    echo "ERROR: Configured Python interpreter is not working."
    exit 1

fi

# Test BigQuery CLI before starting data ingestion.
# This also checks whether its Python launcher works.

if ! bq version; then

    echo "ERROR: BigQuery CLI could not start."
    echo "Check CLOUDSDK_PYTHON and Google Cloud SDK installation."
    exit 1

fi

echo "Python and BigQuery CLI verified."


# ============================================================
# STEP 9: VERIFY GOOGLE CLOUD AUTHENTICATION
# ============================================================

ACTIVE_ACCOUNT="$(gcloud config get-value account 2>/dev/null)"

if [[ -z "$ACTIVE_ACCOUNT" || "$ACTIVE_ACCOUNT" == "(unset)" ]]; then

    echo "ERROR: No active Google Cloud account found."
    echo "Run: gcloud auth login"
    exit 1

fi

if ! gcloud auth print-access-token >/dev/null 2>&1; then

    echo "ERROR: Google Cloud authentication failed."
    echo "Run: gcloud auth login"
    exit 1

fi

echo "Google Cloud authentication verified."
echo "Authenticated account: $ACTIVE_ACCOUNT"


# ============================================================
# STEP 10: CONFIGURE AND VERIFY GCP PROJECT
# ============================================================

gcloud config set project "$PROJECT_ID" --quiet

gcloud projects describe "$PROJECT_ID" \
    --project="$PROJECT_ID" \
    >/dev/null

echo "GCP project access verified."


# ============================================================
# STEP 11: VERIFY LOCAL BATCH FILES
# ============================================================

if [[ ! -s "$PARQUET_FILE" ]]; then

    echo "ERROR: Parquet file is missing or empty:"
    echo "$PARQUET_FILE"

    exit 1

fi

if [[ ! -s "$AVRO_FILE" ]]; then

    echo "ERROR: Avro file is missing or empty:"
    echo "$AVRO_FILE"

    exit 1

fi

echo "Both Parquet and Avro files are available."

ls -lh "$PARQUET_FILE" "$AVRO_FILE"


# ============================================================
# STEP 12: VERIFY CLOUD STORAGE BUCKET
# ============================================================

if ! gcloud storage buckets describe \
    "gs://$BUCKET_NAME" \
    --project="$PROJECT_ID" \
    >/dev/null 2>&1; then

    echo "ERROR: GCS bucket does not exist or is not accessible."
    exit 1

fi

echo "Cloud Storage bucket verified."


# ============================================================
# STEP 13: UPLOAD PARQUET FILE TO GCS
# ============================================================

echo ""
echo "Uploading Parquet file to GCS..."

gcloud storage cp \
    "$PARQUET_FILE" \
    "$GCS_BATCH_PATH"

echo "Parquet file uploaded successfully."


# ============================================================
# STEP 14: UPLOAD AVRO FILE TO GCS
# ============================================================

echo ""
echo "Uploading Avro file to GCS..."

gcloud storage cp \
    "$AVRO_FILE" \
    "$GCS_BATCH_PATH"

echo "Avro file uploaded successfully."


# ============================================================
# STEP 15: VERIFY UPLOADED FILES
# ============================================================

gcloud storage ls \
    "gs://$BUCKET_NAME/batch/orders_batch.parquet" \
    "gs://$BUCKET_NAME/batch/orders_batch.avro"

echo "Both batch files verified in GCS."


# ============================================================
# STEP 16: CHECK OR CREATE BIGQUERY DATASET
# ============================================================

echo ""
echo "Checking BigQuery dataset..."

if bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show --dataset "$PROJECT_ID:$DATASET_NAME" \
    >/dev/null 2>&1; then

    echo "BigQuery raw dataset already exists."

else

    echo "BigQuery raw dataset does not exist."
    echo "Creating the dataset..."

    bq --project_id="$PROJECT_ID" \
        --location="$REGION" \
        mk --dataset "$PROJECT_ID:$DATASET_NAME"

    echo "BigQuery dataset created successfully."

fi

echo "BigQuery dataset verified."


# ============================================================
# STEP 17: LOAD PARQUET DATA INTO BIGQUERY
# ============================================================

echo ""
echo "Loading Parquet data into BigQuery..."

# WRITE_TRUNCATE:
# Replace existing staging table data.

bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    load \
    --source_format=PARQUET \
    --autodetect \
    --replace \
    "$BQ_TABLE" \
    "gs://$BUCKET_NAME/batch/orders_batch.parquet"

echo "Parquet data loaded into BigQuery."


# ============================================================
# STEP 18: APPEND AVRO DATA INTO BIGQUERY
# ============================================================

echo ""
echo "Loading Avro data into BigQuery..."

# WRITE_APPEND:
# Preserve existing Parquet records and append Avro records.

bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    load \
    --source_format=AVRO \
    --noreplace \
    "$BQ_TABLE" \
    "gs://$BUCKET_NAME/batch/orders_batch.avro"

echo "Avro data appended into BigQuery."


# ============================================================
# STEP 19: VERIFY BIGQUERY STAGING TABLE
# ============================================================

echo ""
echo "Checking BigQuery staging table..."

bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show "$BQ_TABLE"

echo "BigQuery staging table verified."


# ============================================================
# STEP 20: CHECK TOTAL RECORD COUNT
# ============================================================

echo ""
echo "Checking total records in staging table..."

bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    query \
    --use_legacy_sql=false \
    "SELECT COUNT(*) AS total_records
     FROM \`$BQ_TABLE_SQL\`"


# ============================================================
# STEP 21: DISPLAY COMPLETION SUMMARY
# ============================================================

echo ""
echo "============================================================"
echo "BATCH INGESTION COMPLETED SUCCESSFULLY!"
echo "============================================================"

echo "Parquet source: $PARQUET_FILE"
echo "Avro source:    $AVRO_FILE"
echo "GCS location:   $GCS_BATCH_PATH"
echo "BigQuery table: $BQ_TABLE"

echo ""
echo "Batch ingestion process completed."


# ============================================================
# END OF SCRIPT
# ============================================================
