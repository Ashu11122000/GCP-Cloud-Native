#!/bin/bash

# ============================================================
# FILE: 02_batch_ingestion.sh
# PROJECT: GCP Cloud-Native Data Platform
#
# PURPOSE:
# Upload locally generated Parquet and Avro files to GCS
# and load them into a BigQuery staging table.
#
# WORKING FLOW:
#
# Local Parquet file  --------\
#                              \
#                               --> GCS Bucket
#                              /         |
# Local Avro file  -----------/          |
#                                         |
#                                         v
#                              BigQuery raw dataset
#                                         |
#                                         v
#                              orders_batch_staging
#
# IMPORTANT:
# 1. Uploads Parquet and Avro files to GCS.
# 2. Creates the BigQuery raw dataset if it does not exist.
# 3. Loads Parquet first, replacing existing staging data.
# 4. Loads Avro second, appending its records.
# 5. Requires compatible Parquet and Avro schemas.
#
# WARNING:
# Existing GCS objects with the same names are overwritten.
# Existing BigQuery staging table data is replaced by Parquet.
#
# RUN ONLY AFTER REVIEWING THE OVERWRITE BEHAVIOR.
# ============================================================


# ============================================================
# STEP 1: CONFIGURE GOOGLE CLOUD AUTHENTICATION
# ============================================================

# Use the Windows Google Cloud configuration when available.
# This allows WSL Bash to use the account authenticated
# through Google Cloud CLI in Windows PowerShell.

WINDOWS_GCLOUD_CONFIG="/mnt/c/Users/Ashish/AppData/Roaming/gcloud"

if [[ -d "$WINDOWS_GCLOUD_CONFIG" ]]; then

    export CLOUDSDK_CONFIG="$WINDOWS_GCLOUD_CONFIG"

    echo "Using Windows Google Cloud authentication configuration."

elif [[ -n "${CLOUDSDK_CONFIG:-}" ]]; then

    echo "Using existing Google Cloud configuration: $CLOUDSDK_CONFIG"

else

    echo "Using the default Google Cloud configuration."

fi


# ============================================================
# STEP 2: ENABLE SCRIPT SAFETY SETTINGS
# ============================================================

# Stop execution when a command fails.
set -e

# Stop execution when an undefined variable is used.
set -u

# Make pipelines fail if any command inside them fails.
set -o pipefail

# Display the approximate location of an execution failure.
trap 'echo "ERROR: Batch ingestion failed near line $LINENO."; echo "Failed command: $BASH_COMMAND"' ERR


# ============================================================
# STEP 3: IDENTIFY THE PROJECT DIRECTORY
# ============================================================

# Find the directory containing this shell script.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

# The scripts directory is inside the main project directory.
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"

# Move into the main project directory.
cd "$PROJECT_ROOT"

# All relative file paths will now be resolved from PROJECT_ROOT.


# ============================================================
# STEP 4: DEFINE GCP PROJECT CONFIGURATION
# ============================================================

# Store the GCP project ID.
PROJECT_ID="bigquery-practice-lab"

# Define the BigQuery dataset location.
REGION="us-central1"

# Store the existing Cloud Storage bucket name.
BUCKET_NAME="bigquery-practice-lab-data-lake"

# Define the BigQuery dataset.
DATASET_NAME="raw"

# Define the BigQuery staging table.
TABLE_NAME="orders_batch_staging"

# Define the local Parquet file path.
PARQUET_FILE="data/orders_batch.parquet"

# Define the local Avro file path.
AVRO_FILE="data/orders_batch.avro"

# Define the GCS folder for batch files.
GCS_BATCH_PATH="gs://$BUCKET_NAME/batch/"

# Define the complete BigQuery table identifier.
# Format: PROJECT_ID:DATASET_NAME.TABLE_NAME
BQ_TABLE="$PROJECT_ID:$DATASET_NAME.$TABLE_NAME"

# Define the fully qualified table name for SQL queries.
BQ_TABLE_SQL="$PROJECT_ID.$DATASET_NAME.$TABLE_NAME"


# ============================================================
# STEP 5: DISPLAY INGESTION CONFIGURATION
# ============================================================

echo ""
echo "============================================================"
echo "Starting GCP batch data ingestion..."
echo "============================================================"

echo "Project:     $PROJECT_ID"
echo "Region:      $REGION"
echo "Bucket:      $BUCKET_NAME"
echo "Dataset:     $DATASET_NAME"
echo "Table:       $TABLE_NAME"
echo "Project dir: $PROJECT_ROOT"


# ============================================================
# STEP 6: VERIFY REQUIRED COMMAND-LINE TOOLS
# ============================================================

# Check whether Google Cloud CLI is installed.
if ! command -v gcloud >/dev/null 2>&1; then

    echo "ERROR: Google Cloud CLI is not installed."
    exit 1

fi

# Check whether BigQuery CLI is installed.
if ! command -v bq >/dev/null 2>&1; then

    echo "ERROR: BigQuery CLI is not installed."
    exit 1

fi

# Check whether the ls command is available.
if ! command -v ls >/dev/null 2>&1; then

    echo "ERROR: ls command is not available."
    exit 1

fi

echo "Required command-line tools verified."


# ============================================================
# STEP 7: VERIFY GOOGLE CLOUD AUTHENTICATION
# ============================================================

# Retrieve the active authenticated Google Cloud account.
ACTIVE_ACCOUNT="$(gcloud config get-value account 2>/dev/null)"

# Check whether an account is configured.
if [[ -z "$ACTIVE_ACCOUNT" || "$ACTIVE_ACCOUNT" == "(unset)" ]]; then

    echo "ERROR: No active Google Cloud account found."
    echo "Run: gcloud auth login"
    exit 1

fi

# Verify that valid credentials can generate an access token.
if ! gcloud auth print-access-token >/dev/null 2>&1; then

    echo "ERROR: Google Cloud authentication failed."
    echo "Run: gcloud auth login"
    exit 1

fi

echo "Google Cloud authentication verified."


# ============================================================
# STEP 8: CONFIGURE AND VERIFY ACTIVE GCP PROJECT
# ============================================================

# Set the required GCP project.
gcloud config set project "$PROJECT_ID" --quiet

# Verify that the authenticated account can access the project.
gcloud projects describe "$PROJECT_ID" \
    --project="$PROJECT_ID" \
    >/dev/null

echo "GCP project access verified."


# ============================================================
# STEP 9: VERIFY LOCAL BATCH FILES
# ============================================================

# Check whether the Parquet file exists and is not empty.
if [[ ! -s "$PARQUET_FILE" ]]; then

    echo "ERROR: Parquet file is missing or empty:"
    echo "$PARQUET_FILE"

    exit 1

fi

# Check whether the Avro file exists and is not empty.
if [[ ! -s "$AVRO_FILE" ]]; then

    echo "ERROR: Avro file is missing or empty:"
    echo "$AVRO_FILE"

    exit 1

fi

echo "Both Parquet and Avro files are available."

# Display the local file sizes.
ls -lh "$PARQUET_FILE" "$AVRO_FILE"


# ============================================================
# STEP 10: VERIFY CLOUD STORAGE BUCKET
# ============================================================

# Check whether the GCS bucket exists and is accessible.
if ! gcloud storage buckets describe \
    "gs://$BUCKET_NAME" \
    --project="$PROJECT_ID" \
    >/dev/null 2>&1; then

    echo "ERROR: GCS bucket does not exist or is not accessible."
    echo "Check: gs://$BUCKET_NAME"

    exit 1

fi

echo "Cloud Storage bucket verified."


# ============================================================
# STEP 11: UPLOAD PARQUET FILE TO CLOUD STORAGE
# ============================================================

echo ""
echo "Uploading Parquet file to GCS..."

# Upload the local Parquet file to the GCS batch folder.
# An existing object with the same name will be overwritten.

gcloud storage cp \
    "$PARQUET_FILE" \
    "$GCS_BATCH_PATH"

echo "Parquet file uploaded successfully."


# ============================================================
# STEP 12: UPLOAD AVRO FILE TO CLOUD STORAGE
# ============================================================

echo ""
echo "Uploading Avro file to GCS..."

# Upload the local Avro file to the same GCS batch folder.
# An existing object with the same name will be overwritten.

gcloud storage cp \
    "$AVRO_FILE" \
    "$GCS_BATCH_PATH"

echo "Avro file uploaded successfully."


# ============================================================
# STEP 13: VERIFY UPLOADED FILES IN GCS
# ============================================================

# Verify that both uploaded objects exist.

gcloud storage ls \
    "gs://$BUCKET_NAME/batch/orders_batch.parquet" \
    "gs://$BUCKET_NAME/batch/orders_batch.avro"

echo "Both batch files verified in GCS."


# ============================================================
# STEP 14: CHECK BIGQUERY DATASET
# ============================================================

# Check whether the raw BigQuery dataset exists.
if ! bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show --dataset "$PROJECT_ID:$DATASET_NAME" \
    >/dev/null 2>&1; then

    echo "BigQuery raw dataset does not exist."
    echo "Creating the dataset..."

    # Create the raw BigQuery dataset in us-central1.
    bq --project_id="$PROJECT_ID" \
        --location="$REGION" \
        mk --dataset "$PROJECT_ID:$DATASET_NAME"

else

    echo "BigQuery raw dataset already exists."

fi

echo "BigQuery dataset verified."


# ============================================================
# STEP 15: LOAD PARQUET DATA INTO BIGQUERY
# ============================================================

echo ""
echo "Loading Parquet data into BigQuery..."

# Load Parquet data into the staging table.
#
# --source_format=PARQUET:
# Identifies the source file format.
#
# --autodetect:
# Allows BigQuery to infer the table schema.
#
# --replace:
# Replaces existing table data.
#
# This is equivalent to WRITE_TRUNCATE behavior.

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
# STEP 16: APPEND AVRO DATA INTO BIGQUERY
# ============================================================

echo ""
echo "Loading Avro data into BigQuery..."

# Load Avro data into the same staging table.
#
# --source_format=AVRO:
# Identifies the source file format.
#
# --noreplace:
# Prevents replacement of existing table data.
# Existing Parquet records are preserved.
#
# Avro records are appended to the Parquet records.

bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    load \
    --source_format=AVRO \
    --noreplace \
    "$BQ_TABLE" \
    "gs://$BUCKET_NAME/batch/orders_batch.avro"

echo "Avro data appended into BigQuery."


# ============================================================
# STEP 17: VERIFY BIGQUERY STAGING TABLE
# ============================================================

echo ""
echo "Checking BigQuery staging table..."

# Retrieve the BigQuery table metadata.
bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show "$BQ_TABLE"

echo "BigQuery staging table verified."


# ============================================================
# STEP 18: CHECK TOTAL RECORD COUNT
# ============================================================

echo ""
echo "Checking total records in the staging table..."

# Count the records loaded from both source files.
bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    query \
    --use_legacy_sql=false \
    "SELECT COUNT(*) AS total_records
     FROM \`$BQ_TABLE_SQL\`"


# ============================================================
# STEP 19: DISPLAY COMPLETION SUMMARY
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
# END OF BATCH INGESTION SCRIPT
# ============================================================