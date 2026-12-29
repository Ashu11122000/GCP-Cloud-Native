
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

# Stop when an eligible command fails.
# -E = Inherit ERR traps in functions and subshells.
# -e = Exit when an eligible command fails.
# -u = Treat undefined variables as errors.
# -o pipefail = Fail a pipeline if any command in it fails.
set -Eeuo pipefail

# Display the line number and failed command when an error occurs.
trap 'echo "ERROR: BigLake setup failed near line $LINENO. Command: $BASH_COMMAND"' ERR


# ==========================================================
# 1. FIND PROJECT ROOT AND CONFIGURE GCP AUTHENTICATION
# ==========================================================

# Find the directory containing this script.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

# Move one directory above scripts/ to find the project root.
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"

# Change the current working directory to the project root.
cd "$PROJECT_ROOT"

# Define the Windows Google Cloud configuration directory.
WINDOWS_GCLOUD_CONFIG="/mnt/c/Users/Ashish/AppData/Roaming/gcloud"

# Check whether the Windows Google Cloud configuration exists.
if [[ -d "$WINDOWS_GCLOUD_CONFIG" ]]; then

    # Use the existing Windows Google Cloud authentication.
    export CLOUDSDK_CONFIG="$WINDOWS_GCLOUD_CONFIG"

    echo "Using Windows Google Cloud authentication."

else

    # Use the default Google Cloud configuration.
    echo "Using the default Google Cloud authentication."

fi


# ==========================================================
# 2. GCP PROJECT CONFIGURATION
# ==========================================================

# Store the Google Cloud project ID.
PROJECT_ID="bigquery-practice-lab"

# Store the GCP region.
REGION="us-central1"

# Store the existing Cloud Storage bucket name.
BUCKET_NAME="bigquery-practice-lab-data-lake"

# Store the complete Cloud Storage bucket URI.
GCS_URI="gs://$BUCKET_NAME"


# ==========================================================
# 3. BIGQUERY CONFIGURATION
# ==========================================================

# Store the existing BigQuery raw dataset name.
RAW_DATASET="raw"

# Store the BigQuery Cloud Resource Connection ID.
CONNECTION_ID="orders-biglake-connection"

# Store the complete connection identifier.
# Format: PROJECT_ID.REGION.CONNECTION_ID
CONNECTION_FULL_NAME="$PROJECT_ID.$REGION.$CONNECTION_ID"

# Store the BigLake Parquet external table name.
PARQUET_TABLE="bl_orders_parquet"

# Store the BigLake Avro external table name.
AVRO_TABLE="bl_orders_avro"


# ==========================================================
# 4. CLOUD STORAGE FILE CONFIGURATION
# ==========================================================

# Store the Parquet object name.
#
# Default assumption:
# The file is stored directly in the bucket root.
#
# If the file is inside a folder, change this value.
# Example: batch/orders_batch.parquet
PARQUET_OBJECT="${PARQUET_OBJECT:-orders_batch.parquet}"

# Store the Avro object name.
#
# Default assumption:
# The file is stored directly in the bucket root.
#
# If the file is inside a folder, change this value.
# Example: batch/orders_batch.avro
AVRO_OBJECT="${AVRO_OBJECT:-orders_batch.avro}"

# Construct the complete Parquet file URI.
PARQUET_URI="$GCS_URI/$PARQUET_OBJECT"

# Construct the complete Avro file URI.
AVRO_URI="$GCS_URI/$AVRO_OBJECT"


# ==========================================================
# 5. STARTING MESSAGE
# ==========================================================

echo "=========================================="
echo "Starting BigLake Integration Setup"
echo "=========================================="

# Display project configuration.
echo "GCP Project: $PROJECT_ID"
echo "GCP Region: $REGION"
echo "GCS Bucket: $GCS_URI"

# Display source file locations.
echo "Parquet file: $PARQUET_URI"
echo "Avro file: $AVRO_URI"


# ==========================================================
# 6. CHECK REQUIRED COMMAND-LINE TOOLS
# ==========================================================

echo "Checking required command-line tools..."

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

# Check whether Python is installed.
# Python will extract the service account from connection JSON.
if ! command -v python >/dev/null 2>&1; then

    echo "ERROR: Python is required to read connection details."
    exit 1

fi

# Display a message when all required tools are available.
echo "Required command-line tools are available."


# ==========================================================
# 7. CHECK GCP AUTHENTICATION AND PROJECT ACCESS
# ==========================================================

echo "Checking GCP authentication..."

# Retrieve the active authenticated Google account.
ACTIVE_ACCOUNT="$(gcloud auth list \
    --filter="status:ACTIVE" \
    --format="value(account)")"

# Check whether an active account exists.
if [[ -z "$ACTIVE_ACCOUNT" ]]; then

    echo "ERROR: No active GCP account found."
    echo "Run: gcloud auth login"
    exit 1

fi

# Verify that the account can access the GCP project.
gcloud projects describe "$PROJECT_ID" >/dev/null

# Set the active GCP project.
gcloud config set project "$PROJECT_ID" >/dev/null

# Set the default Compute Engine region.
gcloud config set compute/region "$REGION" >/dev/null

# Display the authenticated account.
echo "Authenticated account: $ACTIVE_ACCOUNT"
echo "Active GCP project: $PROJECT_ID"


# ==========================================================
# 8. ENABLE REQUIRED GOOGLE CLOUD APIS
# ==========================================================

echo "Enabling required Google Cloud APIs..."

# Enable the BigQuery API.
# This API allows BigQuery tables and queries to be managed.
#
# Enable the BigQuery Connection API.
# This API allows Cloud Resource Connections to be created.
#
# Enable the Cloud Storage API.
# This API allows access to GCS buckets and objects.
gcloud services enable \
    bigquery.googleapis.com \
    bigqueryconnection.googleapis.com \
    storage.googleapis.com \
    --project="$PROJECT_ID"

echo "Required Google Cloud APIs are enabled."


# ==========================================================
# 9. CHECK EXISTING BIGQUERY DATASET
# ==========================================================

echo "Checking BigQuery raw dataset..."

# Verify that the raw dataset exists.
if ! bq --project_id="$PROJECT_ID" \
    show --dataset "$PROJECT_ID:$RAW_DATASET" >/dev/null 2>&1; then

    echo "ERROR: BigQuery dataset '$RAW_DATASET' does not exist."
    echo "Create the raw dataset before running this script."

    exit 1

fi

echo "BigQuery raw dataset exists."


# ==========================================================
# 10. CHECK CLOUD STORAGE BUCKET
# ==========================================================

echo "Checking Cloud Storage bucket..."

# Verify that the Cloud Storage bucket exists.
if ! gcloud storage buckets describe "$GCS_URI" \
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    echo "ERROR: Cloud Storage bucket does not exist."
    echo "$GCS_URI"

    exit 1

fi

echo "Cloud Storage bucket exists."


# ==========================================================
# 11. VERIFY BIGQUERY DATASET AND GCS BUCKET LOCATIONS
# ==========================================================

echo "Checking BigQuery dataset and GCS bucket locations..."

# Retrieve the Cloud Storage bucket location.
BUCKET_LOCATION="$(gcloud storage buckets describe "$GCS_URI" \
    --project="$PROJECT_ID" \
    --format="value(location)")"

# Retrieve the BigQuery dataset location.
#
# bq show --format=prettyjson returns dataset metadata.
# Python extracts the location property from the JSON.
DATASET_LOCATION="$(bq --project_id="$PROJECT_ID" \
    show --format=prettyjson "$PROJECT_ID:$RAW_DATASET" |
    python -c '
import json
import sys

data = json.load(sys.stdin)
print(data.get("location", ""))
')"

# Convert both location values to uppercase for comparison.
BUCKET_LOCATION_NORMALIZED="${BUCKET_LOCATION^^}"
DATASET_LOCATION_NORMALIZED="${DATASET_LOCATION^^}"

# Display both locations.
echo "GCS bucket location: $BUCKET_LOCATION"
echo "BigQuery dataset location: $DATASET_LOCATION"

# Check whether location information was retrieved.
if [[ -z "$BUCKET_LOCATION" || -z "$DATASET_LOCATION" ]]; then

    echo "ERROR: Could not determine the bucket or dataset location."
    exit 1

fi

# BigLake requires the GCS bucket and BigQuery dataset
# to be in the same location.
if [[ "$BUCKET_LOCATION_NORMALIZED" != "$DATASET_LOCATION_NORMALIZED" ]]; then

    echo "ERROR: GCS bucket and BigQuery dataset locations do not match."
    echo "Bucket location: $BUCKET_LOCATION"
    echo "Dataset location: $DATASET_LOCATION"

    echo "Use a BigQuery dataset in the same location as the bucket."

    exit 1

fi

# The connection must also use the same location.
if [[ "$DATASET_LOCATION_NORMALIZED" != "${REGION^^}" ]]; then

    echo "ERROR: BigQuery dataset location does not match the configured connection region."
    echo "Dataset location: $DATASET_LOCATION"
    echo "Connection region: $REGION"

    echo "Update REGION to match the dataset and bucket location."

    exit 1

fi

echo "BigQuery dataset and GCS bucket locations match."


# ==========================================================
# 12. CHECK EXISTING GCS PARQUET FILE
# ==========================================================

echo "Checking Parquet file in Cloud Storage..."

# Check whether the Parquet object exists.
if ! gcloud storage ls "$PARQUET_URI" >/dev/null 2>&1; then

    echo "ERROR: Parquet file not found:"
    echo "$PARQUET_URI"

    echo "Check the bucket and object path."

    exit 1

fi

echo "Parquet file found."


# ==========================================================
# 13. CHECK EXISTING GCS AVRO FILE
# ==========================================================

echo "Checking Avro file in Cloud Storage..."

# Check whether the Avro object exists.
if ! gcloud storage ls "$AVRO_URI" >/dev/null 2>&1; then

    echo "ERROR: Avro file not found:"
    echo "$AVRO_URI"

    echo "Check the bucket and object path."

    exit 1

fi

echo "Avro file found."


# ==========================================================
# 14. CREATE BIGQUERY CLOUD RESOURCE CONNECTION
# ==========================================================

echo "Checking BigQuery Cloud Resource Connection..."

# Check whether the connection already exists.
if ! bq show \
    --connection \
    "$CONNECTION_FULL_NAME" >/dev/null 2>&1; then

    echo "Creating BigQuery Cloud Resource Connection..."

    # Create a Cloud Resource Connection.
    #
    # --connection = Create a connection resource.
    # --location = Region of the connection.
    # --project_id = GCP project owning the connection.
    # --connection_type=CLOUD_RESOURCE = Use a Cloud Resource Connection.
    # CONNECTION_ID = Name of the new connection.
    #
    # Google Cloud automatically generates a service account
    # for this connection.
    bq mk --connection \
        --location="$REGION" \
        --project_id="$PROJECT_ID" \
        --connection_type=CLOUD_RESOURCE \
        "$CONNECTION_ID"

else

    echo "BigQuery connection already exists."

fi

echo "BigQuery connection is available."


# ==========================================================
# 15. RETRIEVE BIGQUERY CONNECTION SERVICE ACCOUNT
# ==========================================================

echo "Retrieving BigQuery connection service account..."

# Retrieve the connection details in JSON format.
CONNECTION_DETAILS="$(bq show \
    --connection \
    --format=prettyjson \
    "$CONNECTION_FULL_NAME")"

# Extract the automatically generated service account.
#
# The serviceAccountId is stored inside the connection properties.
# Python parses the JSON and prints the service account email.
CONNECTION_SERVICE_ACCOUNT="$(printf '%s' "$CONNECTION_DETAILS" |
    python -c '
import json
import sys

data = json.load(sys.stdin)

properties = data.get("properties", {})

if isinstance(properties, str):
    properties = json.loads(properties)

service_account = properties.get("serviceAccountId")

if not service_account:
    raise SystemExit(
        "ERROR: Connection service account was not found."
    )

print(service_account)
')"

# Verify that the service account was retrieved.
if [[ -z "$CONNECTION_SERVICE_ACCOUNT" ]]; then

    echo "ERROR: BigQuery connection service account is empty."
    exit 1

fi

# Display the connection service account.
echo "BigQuery Connection Service Account:"
echo "$CONNECTION_SERVICE_ACCOUNT"


# ==========================================================
# 16. GRANT CLOUD STORAGE READ PERMISSION
# ==========================================================

echo "Granting Cloud Storage read permissions..."

# Grant the BigQuery connection service account permission
# to list and read objects from the GCS bucket.
#
# roles/storage.objectViewer:
# Allows reading and listing bucket objects.
# Does not grant object creation or deletion permissions.
#
# This is the identity BigQuery uses to access the files
# when querying the BigLake external tables.
gcloud storage buckets add-iam-policy-binding "$GCS_URI" \
    --member="serviceAccount:$CONNECTION_SERVICE_ACCOUNT" \
    --role="roles/storage.objectViewer" \
    --project="$PROJECT_ID"

echo "Cloud Storage read permission configured."


# ==========================================================
# 17. WAIT FOR IAM PERMISSION PROPAGATION
# ==========================================================

echo "Waiting for IAM permission propagation..."

# Wait for 30 seconds.
#
# IAM changes can take some time to become effective.
# This wait reduces the chance of an immediate permission error.
#
# It does not guarantee that propagation is complete.
sleep 30

echo "Continuing BigLake setup..."


# ==========================================================
# 18. CREATE BIGLAKE PARQUET EXTERNAL TABLE
# ==========================================================

echo "Creating BigLake Parquet external table..."

# Store the SQL statement for creating the Parquet external table.
#
# CREATE OR REPLACE EXTERNAL TABLE:
# Creates the table or replaces its existing definition.
#
# WITH CONNECTION:
# Identifies the Cloud Resource Connection used to access GCS.
#
# format = 'PARQUET':
# Identifies the source file format.
#
# uris:
# Specifies the location of the Parquet file in GCS.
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

# Execute the BigQuery SQL statement.
bq query \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    --use_legacy_sql=false \
    "$PARQUET_SQL"

echo "BigLake Parquet table created."


# ==========================================================
# 19. CREATE BIGLAKE AVRO EXTERNAL TABLE
# ==========================================================

echo "Creating BigLake Avro external table..."

# Store the SQL statement for creating the Avro external table.
#
# format = 'AVRO':
# Tells BigQuery to interpret the source file as Avro.
#
# The connection provides delegated access to the GCS bucket.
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

# Execute the Avro table creation query.
bq query \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    --use_legacy_sql=false \
    "$AVRO_SQL"

echo "BigLake Avro table created."


# ==========================================================
# 20. VERIFY BIGLAKE PARQUET TABLE
# ==========================================================

echo "=========================================="
echo "Verifying BigLake Parquet table..."
echo "=========================================="

# Display the Parquet table schema and metadata.
bq show \
    --format=prettyjson \
    "$PROJECT_ID:$RAW_DATASET.$PARQUET_TABLE"


# ==========================================================
# 21. VERIFY BIGLAKE AVRO TABLE
# ==========================================================

echo "=========================================="
echo "Verifying BigLake Avro table..."
echo "=========================================="

# Display the Avro table schema and metadata.
bq show \
    --format=prettyjson \
    "$PROJECT_ID:$RAW_DATASET.$AVRO_TABLE"


# ==========================================================
# 22. TEST BIGLAKE PARQUET TABLE
# ==========================================================

echo "Testing Parquet external table..."

# SELECT * = Retrieve all available columns.
# LIMIT 5 = Return at most five records.
#
# This query verifies that BigQuery can read the Parquet
# file through the BigLake connection.
bq query \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    --use_legacy_sql=false \
    "SELECT * FROM \`$PROJECT_ID.$RAW_DATASET.$PARQUET_TABLE\` LIMIT 5;"

echo "Parquet table query completed."


# ==========================================================
# 23. TEST BIGLAKE AVRO TABLE
# ==========================================================

echo "Testing Avro external table..."

# Test whether BigQuery can read records from the Avro file.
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

# Display the GCP project.
echo "GCP Project: $PROJECT_ID"

# Display the BigQuery connection.
echo "BigQuery Connection: $CONNECTION_FULL_NAME"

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

echo "=========================================="
echo "BigLake setup and verification completed."
echo "=========================================="

# End of the Bash script.