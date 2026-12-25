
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
# 1. This script uploads files to Google Cloud Storage.
# 2. It creates the BigQuery dataset if it does not exist.
# 3. It loads Parquet first and Avro second.
# 4. WRITE_TRUNCATE replaces existing table data.
# 5. WRITE_APPEND adds the Avro records to the table.
#
# RUN ONLY AFTER REVIEWING THE OVERWRITE WARNING.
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

# Define the GCP region where BigQuery resources are located.
REGION="us-central1"

# Store the existing Cloud Storage bucket name.
BUCKET_NAME="bigquery-practice-lab-data-lake"

# Define the BigQuery dataset where raw batch data is stored.
DATASET_NAME="raw"

# Define the BigQuery staging table name.
TABLE_NAME="orders_batch_staging"

# Define the local Parquet file path.
PARQUET_FILE="data/orders_batch.parquet"

# Define the local Avro file path.
AVRO_FILE="data/orders_batch.avro"

# Define the GCS folder where both batch files will be uploaded.
GCS_BATCH_PATH="gs://$BUCKET_NAME/batch/"

# Define the complete BigQuery table identifier.
# Format: PROJECT_ID:DATASET_NAME.TABLE_NAME
BQ_TABLE="$PROJECT_ID:$DATASET_NAME.$TABLE_NAME"

# Display the beginning of the ingestion process.
echo ""
echo "============================================================"
echo "Starting GCP batch data ingestion..."
echo "============================================================"

# Display the selected project and region.
echo "Project: $PROJECT_ID"
echo "Region:  $REGION"
echo "Bucket:  $BUCKET_NAME"
echo "Dataset: $DATASET_NAME"
echo "Table:   $TABLE_NAME"


# ============================================================
# STEP 3: VERIFY REQUIRED COMMAND-LINE TOOLS
# ============================================================

# Check whether Google Cloud CLI is installed.
# >/dev/null - Hides normal output
# 2>&1 - redirects error output to the same destination as normal output, which is /dev/null
if ! command -v gcloud >/dev/null 2>&1; then

    # Display an error if gcloud is unavailable.
    echo "ERROR: Google Cloud CLI is not installed."

    # Stop the script with an error status.
    exit 1

fi

# Check whether the BigQuery CLI is installed.
if ! command -v bq >/dev/null 2>&1; then

    # Display an error if bq is unavailable.
    echo "ERROR: BigQuery CLI is not installed."

    # Stop the script with an error status.
    exit 1

fi

# Display successful tool verification.
echo "Google Cloud CLI and BigQuery CLI verified."


# ============================================================
# STEP 4: VERIFY GOOGLE CLOUD AUTHENTICATION
# ============================================================

# Retrieve the currently active authenticated GCP account.
ACTIVE_ACCOUNT=$(
    gcloud auth list \
        --filter="status:ACTIVE" \
        --format="value(account)"
)

# Check whether the active account variable is empty.
if [[ -z "$ACTIVE_ACCOUNT" ]]; then

    # Display an authentication error.
    echo "ERROR: No active GCP account found."

    # Ask the user to authenticate.
    echo "Run: gcloud auth login"

    # Stop the script.
    exit 1

fi

# Confirm authentication without printing the account email.
echo "GCP authentication verified."


# ============================================================
# STEP 5: CONFIGURE AND VERIFY ACTIVE GCP PROJECT
# ============================================================

# Set the required GCP project as the active project.
gcloud config set project "$PROJECT_ID"

# Check whether the authenticated account can access the project.
# Output is hidden because only the command's success or failure
# matters here.
gcloud projects describe "$PROJECT_ID" >/dev/null

# Display successful project verification.
echo "GCP project access verified."


# ============================================================
# STEP 6: CHECK LOCAL BATCH FILES
# ============================================================

# Check whether the Parquet file exists in the local project.
if [[ ! -f "$PARQUET_FILE" ]]; then

    # Display the missing Parquet file path.
    echo "ERROR: Parquet file not found: $PARQUET_FILE"

    # Stop before attempting any upload.
    exit 1

fi

# Check whether the Avro file exists in the local project.
if [[ ! -f "$AVRO_FILE" ]]; then

    # Display the missing Avro file path.
    echo "ERROR: Avro file not found: $AVRO_FILE"

    # Stop before attempting any upload.
    exit 1

fi

# Confirm that both local files exist.
echo "Both Parquet and Avro files found."

# Display the sizes of both local files.
ls -lh "$PARQUET_FILE" "$AVRO_FILE"


# ============================================================
# STEP 7: VERIFY CLOUD STORAGE BUCKET
# ============================================================

# Check whether the specified GCS bucket exists and is accessible.
#
# >/dev/null hides normal output.
# 2>&1 hides error output.
# ! reverses the command's success/failure result.

if ! gcloud storage buckets describe \
    "gs://$BUCKET_NAME" >/dev/null 2>&1; then

    # Display an error if the bucket cannot be accessed.
    echo "ERROR: GCS bucket does not exist or is not accessible."

    # Ask the user to check the bucket name and permissions.
    echo "Check: gs://$BUCKET_NAME"

    # Stop the script.
    exit 1

fi

# Display successful bucket verification.
echo "Cloud Storage bucket verified."


# ============================================================
# STEP 8: UPLOAD PARQUET FILE TO CLOUD STORAGE
# ============================================================

# Display the beginning of the Parquet upload.
echo ""
echo "Uploading Parquet file to GCS..."

# Upload the local Parquet file to the batch folder in GCS.
#
# Source: local Parquet file.
# Destination: GCS bucket/batch/ folder.
#
# If an object with the same name already exists,
# this upload replaces that object.

gcloud storage cp \
    "$PARQUET_FILE" \
    "$GCS_BATCH_PATH"

# Display successful Parquet upload.
echo "Parquet file uploaded successfully."


# ============================================================
# STEP 9: UPLOAD AVRO FILE TO CLOUD STORAGE
# ============================================================

# Display the beginning of the Avro upload.
echo ""
echo "Uploading Avro file to GCS..."

# Upload the local Avro file to the same GCS batch folder.
#
# Source: local Avro file.
# Destination: GCS bucket/batch/ folder.
#
# If an object with the same name already exists,
# this upload replaces that object.

gcloud storage cp \
    "$AVRO_FILE" \
    "$GCS_BATCH_PATH"

# Display successful Avro upload.
echo "Avro file uploaded successfully."


# ============================================================
# STEP 10: VERIFY UPLOADED FILES IN GCS
# ============================================================

# List the two expected files in the GCS batch folder.
#
# This confirms that both uploaded objects are accessible.

gcloud storage ls \
    "gs://$BUCKET_NAME/batch/orders_batch.parquet" \
    "gs://$BUCKET_NAME/batch/orders_batch.avro"

# Display successful GCS upload verification.
echo "Both batch files verified in GCS."


# ============================================================
# STEP 11: CHECK BIGQUERY DATASET
# ============================================================

# Check whether the raw BigQuery dataset already exists.
#
# --project_id specifies the GCP project.
# --location specifies the dataset's location.
# --dataset identifies the resource as a dataset.
#
# Output is hidden because we only need to know whether
# the dataset exists and is accessible.

if ! bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show --dataset "$PROJECT_ID:$DATASET_NAME" \
    >/dev/null 2>&1; then

    # Display a message that the dataset needs to be created.
    echo "BigQuery dataset does not exist. Creating it..."

    # Create the raw BigQuery dataset.
    bq --project_id="$PROJECT_ID" \
        --location="$REGION" \
        mk --dataset "$PROJECT_ID:$DATASET_NAME"

else

    # Display a message if the dataset already exists.
    echo "BigQuery raw dataset already exists."

fi

# Confirm that the dataset is available.
echo "BigQuery dataset verified."


# ============================================================
# STEP 12: LOAD PARQUET DATA INTO BIGQUERY
# ============================================================

# Display the beginning of the Parquet loading process.
echo ""
echo "Loading Parquet data into BigQuery..."

# Load the Parquet file from GCS into the BigQuery staging table.
bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    load \

    # Specify that the source file format is Parquet.
    --source_format=PARQUET \

    # Let BigQuery automatically detect the Parquet schema.
    --autodetect \

    # IMPORTANT:
    # Replace the existing table contents with the Parquet data.
    --write_disposition=WRITE_TRUNCATE \

    # Specify the destination BigQuery staging table.
    "$BQ_TABLE" \

    # Specify the Parquet file's GCS location.
    "gs://$BUCKET_NAME/batch/orders_batch.parquet"

# Display successful Parquet loading.
echo "Parquet data loaded into BigQuery."


# ============================================================
# STEP 13: APPEND AVRO DATA INTO BIGQUERY
# ============================================================

# Display the beginning of the Avro loading process.
echo ""
echo "Loading Avro data into BigQuery..."

# Load the Avro file from GCS into the same BigQuery table.
bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    load \

    # Specify that the source file format is Avro.
    --source_format=AVRO \

    # Append Avro records to the existing Parquet records.
    --write_disposition=WRITE_APPEND \

    # Use the same destination table as the Parquet load.
    "$BQ_TABLE" \

    # Specify the Avro file's GCS location.
    "gs://$BUCKET_NAME/batch/orders_batch.avro"

# Display successful Avro loading.
echo "Avro data appended into BigQuery."


# ============================================================
# STEP 14: VERIFY BIGQUERY STAGING TABLE
# ============================================================

# Display the beginning of BigQuery table verification.
echo ""
echo "Checking BigQuery staging table..."

# Retrieve the table metadata.
# This confirms that the destination table exists and is accessible.

bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show "$BQ_TABLE"

# Display the number of records currently in the table.
echo ""
echo "Checking total records in the staging table..."

bq --project_id="$PROJECT_ID" \
    query \
    --location="$REGION" \
    --use_legacy_sql=false \
    "SELECT COUNT(*) AS total_records
     FROM \`$PROJECT_ID.$DATASET_NAME.$TABLE_NAME\`"

# Display successful batch ingestion.
echo ""
echo "============================================================"
echo "BATCH INGESTION COMPLETED SUCCESSFULLY!"
echo "============================================================"

# Display the final source and destination information.
echo "Parquet source: $PARQUET_FILE"
echo "Avro source:    $AVRO_FILE"
echo "GCS location:   $GCS_BATCH_PATH"
echo "BigQuery table: $BQ_TABLE"


# ============================================================
# END OF BATCH INGESTION SCRIPT
# ============================================================
