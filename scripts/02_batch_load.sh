
#!/bin/bash

# ============================================================
# FILE: 02_batch_load.sh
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
# 2. Creates the BigQuery raw dataset if necessary.
# 3. Loads Parquet first and Avro second.
# 4. --replace replaces existing table data.
# 5. Omitting --replace appends Avro records.
# 6. Configures the Python runtime used by the BigQuery CLI.
#
# WARNING:
# Re-running this script replaces the existing staging table
# contents with Parquet data before appending Avro data.
# ============================================================


# ============================================================
# STEP 1: ENABLE SCRIPT SAFETY SETTINGS
# ============================================================

# Stop the script if a command fails.
set -e

# Stop if an undefined variable is used.
set -u

# Make a pipeline fail if any command inside it fails.
set -o pipefail

# Display an error message when a command fails.
trap 'echo "ERROR: Batch ingestion failed near line $LINENO."' ERR


# ============================================================
# STEP 2: DEFINE GCP PROJECT CONFIGURATION
# ============================================================

# Store the GCP project ID.
PROJECT_ID="bigquery-practice-lab"

# Define the GCP region.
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

# Define the GCS destination folder.
GCS_BATCH_PATH="gs://$BUCKET_NAME/batch/"

# Define the complete BigQuery table identifier.
# Format: PROJECT_ID:DATASET_NAME.TABLE_NAME
BQ_TABLE="$PROJECT_ID:$DATASET_NAME.$TABLE_NAME"

# Define the complete BigQuery SQL table identifier.
BQ_SQL_TABLE="$PROJECT_ID.$DATASET_NAME.$TABLE_NAME"


# Display the beginning of ingestion.
echo ""
echo "============================================================"
echo "Starting GCP batch data ingestion..."
echo "============================================================"

# Display the selected configuration.
echo "Project: $PROJECT_ID"
echo "Region:  $REGION"
echo "Bucket:  $BUCKET_NAME"
echo "Dataset: $DATASET_NAME"
echo "Table:   $TABLE_NAME"


# ============================================================
# STEP 3: VERIFY REQUIRED COMMAND-LINE TOOLS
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

# Confirm that both tools are available.
echo "Google Cloud CLI and BigQuery CLI verified."


# ============================================================
# STEP 4: CONFIGURE PYTHON FOR GOOGLE CLOUD CLI
# ============================================================

# Find the Python executable available in Git Bash.
#
# Prefer python, then try python3 if necessary.

PYTHON_EXECUTABLE=""

if command -v python >/dev/null 2>&1; then

    PYTHON_EXECUTABLE="$(command -v python)"

elif command -v python3 >/dev/null 2>&1; then

    PYTHON_EXECUTABLE="$(command -v python3)"

else

    echo "ERROR: Python was not found in Git Bash."
    echo "Activate your Python virtual environment first."
    exit 1

fi

# Verify that the discovered Python executable works.
echo ""
echo "Checking Python runtime..."

"$PYTHON_EXECUTABLE" --version

# Convert the Git Bash Python path into a Windows path.
if command -v cygpath >/dev/null 2>&1; then

    CLOUDSDK_PYTHON_PATH="$(cygpath -w "$PYTHON_EXECUTABLE")"

else

    CLOUDSDK_PYTHON_PATH="$PYTHON_EXECUTABLE"

fi

# Tell Google Cloud CLI which Python executable to use.
#
# This prevents errors such as:
# python3.14: command not found

export CLOUDSDK_PYTHON="$CLOUDSDK_PYTHON_PATH"

# Display the configured Python executable.
echo "Configured Cloud SDK Python runtime:"
echo "$CLOUDSDK_PYTHON"

# Test the BigQuery CLI before performing cloud operations.
echo ""
echo "Checking BigQuery CLI Python compatibility..."

bq version

echo "BigQuery CLI runtime verified."


# ============================================================
# STEP 5: VERIFY GOOGLE CLOUD AUTHENTICATION
# ============================================================

# Retrieve the active authenticated GCP account.
ACTIVE_ACCOUNT=$(
    gcloud auth list \
        --filter="status:ACTIVE" \
        --format="value(account)"
)

# Check whether the active account variable is empty.
if [[ -z "$ACTIVE_ACCOUNT" ]]; then

    echo "ERROR: No active GCP account found."
    echo "Run: gcloud auth login"
    exit 1

fi

# Confirm authentication without printing the account email.
echo "GCP authentication verified."


# ============================================================
# STEP 6: CONFIGURE AND VERIFY ACTIVE GCP PROJECT
# ============================================================

# Set the required GCP project as the active project.
gcloud config set project "$PROJECT_ID"

# Verify access to the selected GCP project.
gcloud projects describe "$PROJECT_ID" >/dev/null

echo "GCP project access verified."


# ============================================================
# STEP 7: CHECK LOCAL BATCH FILES
# ============================================================

# Check whether the Parquet file exists.
if [[ ! -f "$PARQUET_FILE" ]]; then

    echo "ERROR: Parquet file not found: $PARQUET_FILE"
    exit 1

fi

# Check whether the Avro file exists.
if [[ ! -f "$AVRO_FILE" ]]; then

    echo "ERROR: Avro file not found: $AVRO_FILE"
    exit 1

fi

# Confirm that both local files exist.
echo "Both Parquet and Avro files found."

# Display the sizes of both files.
ls -lh "$PARQUET_FILE" "$AVRO_FILE"


# ============================================================
# STEP 8: VERIFY CLOUD STORAGE BUCKET
# ============================================================

# Check whether the GCS bucket exists and is accessible.
if ! gcloud storage buckets describe \
    "gs://$BUCKET_NAME" >/dev/null 2>&1; then

    echo "ERROR: GCS bucket does not exist or is not accessible."
    echo "Check: gs://$BUCKET_NAME"
    exit 1

fi

echo "Cloud Storage bucket verified."


# ============================================================
# STEP 9: UPLOAD PARQUET FILE TO CLOUD STORAGE
# ============================================================

echo ""
echo "Uploading Parquet file to GCS..."

# Upload the Parquet file to the GCS batch folder.
#
# An existing object with the same name is replaced.

gcloud storage cp \
    "$PARQUET_FILE" \
    "$GCS_BATCH_PATH"

echo "Parquet file uploaded successfully."


# ============================================================
# STEP 10: UPLOAD AVRO FILE TO CLOUD STORAGE
# ============================================================

echo ""
echo "Uploading Avro file to GCS..."

# Upload the Avro file to the GCS batch folder.
#
# An existing object with the same name is replaced.

gcloud storage cp \
    "$AVRO_FILE" \
    "$GCS_BATCH_PATH"

echo "Avro file uploaded successfully."


# ============================================================
# STEP 11: VERIFY UPLOADED FILES IN GCS
# ============================================================

# List both uploaded files to verify their availability.

gcloud storage ls \
    "gs://$BUCKET_NAME/batch/orders_batch.parquet" \
    "gs://$BUCKET_NAME/batch/orders_batch.avro"

echo "Both batch files verified in GCS."


# ============================================================
# STEP 12: CHECK BIGQUERY DATASET
# ============================================================

# Check whether the raw BigQuery dataset already exists.

if ! bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show --dataset "$PROJECT_ID:$DATASET_NAME" \
    >/dev/null 2>&1; then

    # Create the dataset if it does not exist.
    echo "BigQuery dataset does not exist. Creating it..."

    bq --project_id="$PROJECT_ID" \
        --location="$REGION" \
        mk --dataset "$PROJECT_ID:$DATASET_NAME"

else

    echo "BigQuery raw dataset already exists."

fi

echo "BigQuery dataset verified."


# ============================================================
# STEP 13: LOAD PARQUET DATA INTO BIGQUERY
# ============================================================

echo ""
echo "Loading Parquet data into BigQuery..."

# Load Parquet data into the staging table.
#
# --source_format=PARQUET:
# Identifies the source file format.
#
# --autodetect:
# Lets BigQuery detect the table schema.
#
# --replace:
# Replaces existing table data with Parquet records.
#
# This is the BigQuery CLI equivalent of replacing
# the destination table's existing contents.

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
# STEP 14: APPEND AVRO DATA INTO BIGQUERY
# ============================================================

echo ""
echo "Loading Avro data into BigQuery..."

# Load Avro data into the same staging table.
#
# --source_format=AVRO:
# Identifies the source file format.
#
# No --replace flag is used.
#
# Existing Parquet records are preserved.
# Avro records are appended to the staging table.
#
# BigQuery reads the schema from the Avro file.

bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    load \
    --source_format=AVRO \
    "$BQ_TABLE" \
    "gs://$BUCKET_NAME/batch/orders_batch.avro"

echo "Avro data appended into BigQuery."


# ============================================================
# STEP 15: VERIFY BIGQUERY STAGING TABLE
# ============================================================

echo ""
echo "Checking BigQuery staging table..."

# Retrieve the BigQuery table metadata.
bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show "$BQ_TABLE"

echo "BigQuery staging table verified."


# ============================================================
# STEP 16: VERIFY TOTAL RECORD COUNT
# ============================================================

echo ""
echo "Checking total records in the staging table..."

# Count all records loaded from Parquet and Avro.
bq --project_id="$PROJECT_ID" \
    query \
    --location="$REGION" \
    --use_legacy_sql=false \
    "SELECT COUNT(*) AS total_records
     FROM \`$BQ_SQL_TABLE\`"


# ============================================================
# STEP 17: DISPLAY FINAL INGESTION SUMMARY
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
echo "Expected record count: 8 (4 Parquet + 4 Avro)"
echo "Verify the actual count displayed above."


# ============================================================
# END OF BATCH INGESTION SCRIPT
# ============================================================
