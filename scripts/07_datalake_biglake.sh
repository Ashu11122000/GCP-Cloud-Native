
#!/bin/bash

# ==========================================================
# PURPOSE:
# Create BigLake external tables using Parquet and Avro files
# stored in Google Cloud Storage.
#
# BigLake allows BigQuery to query files directly from GCS
# without copying those files into native BigQuery tables.
# ==========================================================


# ==========================================================
# 0. BASH CONFIGURATION AND ERROR HANDLING
# ==========================================================

#!/bin/bash
# #! = Shebang symbol.
# /bin/bash = Bash interpreter location.
# It tells the operating system to execute this script using Bash.

set -e
# set = Configure Bash execution behavior.
# -e = Stop the script when an eligible command fails.
# Purpose: Prevent the script from continuing after an important error.

trap 'echo "ERROR: BigLake setup failed near line $LINENO. Check the command above."' ERR
# trap = Register an action for a particular event.
# echo = Display a message in the terminal.
# $LINENO = Bash variable containing the current line number.
# ERR = Error event.
# Purpose: Display an error message when an eligible command fails.


# ==========================================================
# 1. GCP PROJECT CONFIGURATION
# ==========================================================

# PROJECT_ID = Variable containing your GCP project ID.
PROJECT_ID="bigquery-practice-lab"

# REGION = Region used by your GCP resources.
REGION="us-central1"

# BUCKET_NAME = Existing Cloud Storage bucket name.
BUCKET_NAME="bigquery-practice-lab-data-lake"

# GCS_URI = Complete address of the Cloud Storage bucket.
# gs:// = Cloud Storage URI prefix.
GCS_URI="gs://$BUCKET_NAME"


# ==========================================================
# 2. BIGQUERY CONFIGURATION
# ==========================================================

# RAW_DATASET = Existing BigQuery dataset.
# The BigLake external tables will be created inside this dataset.
RAW_DATASET="raw"

# CONNECTION_ID = Name of the BigQuery Cloud Resource Connection.
# This connection provides access to the GCS files.
CONNECTION_ID="orders-biglake-connection"

# CONNECTION_FULL_NAME = Complete connection identifier.
# Format: PROJECT_ID.REGION.CONNECTION_ID
CONNECTION_FULL_NAME="$PROJECT_ID.$REGION.$CONNECTION_ID"

# PARQUET_TABLE = Name of the BigLake Parquet external table.
PARQUET_TABLE="bl_orders_parquet"

# AVRO_TABLE = Name of the BigLake Avro external table.
AVRO_TABLE="bl_orders_avro"


# ==========================================================
# 3. CLOUD STORAGE FILE CONFIGURATION
# ==========================================================

# PARQUET_URI = Complete path to the existing Parquet file.
# ASSUMPTION: The file is stored directly in the bucket root.
PARQUET_URI="$GCS_URI/orders_batch.parquet"

# AVRO_URI = Complete path to the existing Avro file.
# ASSUMPTION: The file is stored directly in the bucket root.
AVRO_URI="$GCS_URI/orders_batch.avro"


# ==========================================================
# 4. STARTING MESSAGE
# ==========================================================

echo "=========================================="
echo "Starting BigLake Integration Setup"
echo "=========================================="

# Display the project and region being used.
echo "GCP Project: $PROJECT_ID"
echo "GCP Region: $REGION"
echo "GCS Bucket: $GCS_URI"


# ==========================================================
# 5. CHECK REQUIRED COMMAND-LINE TOOLS
# ==========================================================

echo "Checking required command-line tools..."

# command -v = Check whether a command is available.
# ! = Reverse the command's success/failure result.
# >/dev/null = Hide normal output.
# 2>&1 = Hide error output too.
#
# If gcloud is unavailable, stop the script with an error.
if ! command -v gcloud >/dev/null 2>&1; then

    echo "ERROR: Google Cloud CLI is not installed or accessible."
    exit 1

fi

# Check whether the BigQuery command-line tool is available.
if ! command -v bq >/dev/null 2>&1; then

    echo "ERROR: BigQuery CLI (bq) is not installed or accessible."
    exit 1

fi

# Check whether Python is available.
# Python is used to extract the BigQuery connection service account.
if ! command -v python >/dev/null 2>&1; then

    echo "ERROR: Python is required to read the connection details."
    exit 1

fi

echo "Required command-line tools are available."


# ==========================================================
# 6. SET ACTIVE GCP PROJECT
# ==========================================================

echo "Setting active GCP project..."

# gcloud = Google Cloud command-line tool.
# config = Access gcloud configuration.
# set = Set a configuration value.
# project = Select the active GCP project.
# "$PROJECT_ID" = Read the project ID stored in the variable.
gcloud config set project "$PROJECT_ID"


# ==========================================================
# 7. ENABLE REQUIRED GOOGLE CLOUD APIS
# ==========================================================

echo "Enabling required Google Cloud APIs..."

# services enable = Enable Google Cloud APIs.
#
# bigquery.googleapis.com
# = BigQuery API for creating and querying BigQuery tables.
#
# bigqueryconnection.googleapis.com
# = BigQuery Connection API for creating Cloud Resource Connections.
#
# storage.googleapis.com
# = Cloud Storage API for accessing bucket resources.
#
# --project = Specify the GCP project.
#
# Enabling an API does not itself create a billable BigLake table.
gcloud services enable \
    bigquery.googleapis.com \
    bigqueryconnection.googleapis.com \
    storage.googleapis.com \
    --project="$PROJECT_ID"


# ==========================================================
# 8. CHECK EXISTING BIGQUERY DATASET
# ==========================================================

echo "Checking BigQuery raw dataset..."

# bq = BigQuery command-line tool.
# show = Display details of an existing BigQuery resource.
# "$PROJECT_ID:$RAW_DATASET" = Project and dataset identifier.
#
# >/dev/null = Hide normal output.
# 2>&1 = Hide error output.
#
# If the dataset exists, continue.
# Otherwise, display an error and stop the script.

if ! bq show "$PROJECT_ID:$RAW_DATASET" \
    > /dev/null 2>&1; then

    echo "ERROR: BigQuery dataset '$RAW_DATASET' does not exist."
    echo "Create the raw dataset before running this script."

    exit 1

fi

echo "BigQuery raw dataset exists."


# ==========================================================
# 9. CHECK EXISTING GCS PARQUET FILE
# ==========================================================

echo "Checking Parquet file in Cloud Storage..."

# gcloud storage ls = List or check a Cloud Storage object.
# "$PARQUET_URI" = Complete path to the Parquet file.
#
# If the file exists, continue.
# If the file does not exist, stop the script.

if ! gcloud storage ls "$PARQUET_URI" \
    > /dev/null 2>&1; then

    echo "ERROR: Parquet file not found:"
    echo "$PARQUET_URI"

    echo "Check the bucket and file location."

    exit 1

fi

echo "Parquet file found."


# ==========================================================
# 10. CHECK EXISTING GCS AVRO FILE
# ==========================================================

echo "Checking Avro file in Cloud Storage..."

# Check whether the Avro object exists in the bucket.
if ! gcloud storage ls "$AVRO_URI" \
    > /dev/null 2>&1; then

    echo "ERROR: Avro file not found:"
    echo "$AVRO_URI"

    echo "Check the bucket and file location."

    exit 1

fi

echo "Avro file found."


# ==========================================================
# 11. CREATE BIGQUERY CLOUD RESOURCE CONNECTION
# ==========================================================

echo "Checking BigQuery Cloud Resource Connection..."

# bq show --connection = Check whether a connection exists.
# "$CONNECTION_FULL_NAME" = Complete connection identifier.
#
# If the connection does not exist, create it.

if ! bq show --connection "$CONNECTION_FULL_NAME" \
    > /dev/null 2>&1; then

    echo "Creating BigQuery Cloud Resource Connection..."

    # bq mk = Create a BigQuery resource.
    # --connection = Create a connection resource.
    # --location = Region where the connection will exist.
    # --project_id = GCP project that owns the connection.
    # --connection_type=CLOUD_RESOURCE
    # = Create a Cloud Resource Connection.
    # "$CONNECTION_ID" = Name of the connection.
    #
    # Google Cloud automatically creates a service account
    # associated with this connection.

    bq mk --connection \
        --location="$REGION" \
        --project_id="$PROJECT_ID" \
        --connection_type=CLOUD_RESOURCE \
        "$CONNECTION_ID"

else

    echo "BigQuery connection already exists."

fi


# ==========================================================
# 12. RETRIEVE BIGQUERY CONNECTION SERVICE ACCOUNT
# ==========================================================

echo "Retrieving BigQuery connection service account..."

# A Cloud Resource Connection has its own automatically
# generated Google-managed service account.
#
# This account will access the GCS bucket on behalf of BigQuery.
#
# CONNECTION_DETAILS = Variable storing the connection details.
#
# bq show = Display connection information.
# --connection = Identify the resource as a connection.
# --format=prettyjson = Return information in readable JSON.
# "$CONNECTION_FULL_NAME" = Complete connection identifier.

CONNECTION_DETAILS=$(bq show \
    --connection \
    --format=prettyjson \
    "$CONNECTION_FULL_NAME")


# Extract the service account email from the JSON response.
#
# python -c = Execute Python code directly from the terminal.
# json = Python module for reading JSON.
# sys.stdin = Read the JSON supplied through the pipe.
# json.load = Convert JSON text into a Python dictionary.
#
# The properties object can contain the serviceAccountId.
# The fallback also checks the cloudResource structure.

CONNECTION_SERVICE_ACCOUNT=$(echo "$CONNECTION_DETAILS" | python -c '
import json
import sys

data = json.load(sys.stdin)

properties = data.get("properties", {})

if isinstance(properties, str):
    properties = json.loads(properties)

service_account = (
    properties.get("serviceAccountId")
    or properties.get("cloudResource", {}).get("serviceAccountId")
)

if not service_account:
    raise SystemExit("ERROR: Connection service account was not found.")

print(service_account)
')

# Check whether the service account was successfully retrieved.
if [ -z "$CONNECTION_SERVICE_ACCOUNT" ]; then

    echo "ERROR: BigQuery connection service account is empty."
    exit 1

fi

# Display the generated service account.
echo "BigQuery Connection Service Account:"
echo "$CONNECTION_SERVICE_ACCOUNT"


# ==========================================================
# 13. GRANT CLOUD STORAGE ACCESS TO CONNECTION SERVICE ACCOUNT
# ==========================================================

echo "Granting Cloud Storage read permissions..."

# The BigQuery connection service account needs permission
# to read objects from the Cloud Storage bucket.
#
# gcloud storage buckets add-iam-policy-binding
# = Add an IAM permission binding to the bucket.
#
# "$GCS_URI" = Bucket receiving the permission.
#
# --member = Identity receiving the permission.
# serviceAccount: = Identifies the member as a service account.
# "$CONNECTION_SERVICE_ACCOUNT" = Generated connection account.
#
# --role=roles/storage.objectViewer
# = Grants permission to list and read bucket objects.
#
# This does not grant permission to delete bucket objects.

gcloud storage buckets add-iam-policy-binding "$GCS_URI" \
    --member="serviceAccount:$CONNECTION_SERVICE_ACCOUNT" \
    --role="roles/storage.objectViewer"

echo "Cloud Storage read permission granted."


# ==========================================================
# 14. WAIT FOR IAM PERMISSION PROPAGATION
# ==========================================================

echo "Waiting for IAM permission propagation..."

# sleep = Pause script execution.
# 30 = Wait for 30 seconds.
#
# IAM changes may take time to become effective.
# This short wait reduces immediate permission-related failures.
#
# It does not guarantee that propagation is complete.

sleep 30

echo "Continuing BigLake setup..."


# ==========================================================
# 15. CREATE BIGLAKE PARQUET EXTERNAL TABLE
# ==========================================================

echo "Creating BigLake Parquet external table..."

# PARQUET_SQL = Variable containing the BigQuery SQL statement.
#
# CREATE OR REPLACE EXTERNAL TABLE
# = Create an external table or replace its existing definition.
#
# `PROJECT.DATASET.TABLE`
# = Fully qualified BigQuery table identifier.
#
# WITH CONNECTION
# = Specify which Cloud Resource Connection accesses GCS.
#
# OPTIONS:
# format = 'PARQUET'
# = Tell BigQuery that the source file uses Parquet format.
#
# uris = ['GCS FILE PATH']
# = Specify where the external data is stored.
#
# The table references the GCS file.
# It does not copy the file into BigQuery storage.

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

# bq query = Execute a BigQuery SQL statement.
# --project_id = Specify the GCP project.
# --location = Specify the query execution location.
# --use_legacy_sql=false = Use GoogleSQL instead of Legacy SQL.
# "$PARQUET_SQL" = SQL statement stored in the variable.

bq query \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    --use_legacy_sql=false \
    "$PARQUET_SQL"

echo "BigLake Parquet table created."


# ==========================================================
# 16. CREATE BIGLAKE AVRO EXTERNAL TABLE
# ==========================================================

echo "Creating BigLake Avro external table..."

# AVRO_SQL = Variable containing the Avro table creation SQL.
#
# The structure is similar to the Parquet table.
# The important difference is:
# format = 'AVRO'
#
# This tells BigQuery to interpret the GCS source file as Avro.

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

# Execute the Avro BigLake table creation query.
bq query \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    --use_legacy_sql=false \
    "$AVRO_SQL"

echo "BigLake Avro table created."


# ==========================================================
# 17. VERIFY BIGLAKE PARQUET TABLE
# ==========================================================

echo "=========================================="
echo "Verifying BigLake Parquet table..."
echo "=========================================="

# bq show = Display table information.
# "$PROJECT_ID:$RAW_DATASET.$PARQUET_TABLE"
# = Project, dataset and table identifier.
#
# --format=prettyjson = Display detailed table metadata.

bq show \
    --format=prettyjson \
    "$PROJECT_ID:$RAW_DATASET.$PARQUET_TABLE"


# ==========================================================
# 18. VERIFY BIGLAKE AVRO TABLE
# ==========================================================

echo "=========================================="
echo "Verifying BigLake Avro table..."
echo "=========================================="

# Display details of the Avro external table.

bq show \
    --format=prettyjson \
    "$PROJECT_ID:$RAW_DATASET.$AVRO_TABLE"


# ==========================================================
# 19. TEST BIGLAKE PARQUET TABLE
# ==========================================================

echo "Testing Parquet external table..."

# SELECT = Retrieve data.
# * = Select all columns.
# LIMIT 5 = Return at most five rows.
#
# This verifies that BigQuery can read the Parquet file
# through the BigLake connection.

bq query \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    --use_legacy_sql=false \
    "SELECT * FROM \`$PROJECT_ID.$RAW_DATASET.$PARQUET_TABLE\` LIMIT 5;"


# ==========================================================
# 20. TEST BIGLAKE AVRO TABLE
# ==========================================================

echo "Testing Avro external table..."

# Test whether BigQuery can read records from the Avro file.

bq query \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    --use_legacy_sql=false \
    "SELECT * FROM \`$PROJECT_ID.$RAW_DATASET.$AVRO_TABLE\` LIMIT 5;"


# ==========================================================
# 21. COMPLETION MESSAGE
# ==========================================================

echo "=========================================="
echo "BIGLAKE INTEGRATION COMPLETED SUCCESSFULLY"
echo "=========================================="

echo "BigQuery Connection:"
echo "$CONNECTION_FULL_NAME"

echo "BigLake Parquet Table:"
echo "$PROJECT_ID.$RAW_DATASET.$PARQUET_TABLE"

echo "BigLake Avro Table:"
echo "$PROJECT_ID.$RAW_DATASET.$AVRO_TABLE"

echo "GCS Bucket:"
echo "$GCS_URI"

echo "=========================================="
echo "BigLake setup and verification completed."
echo "=========================================="

# End of the Bash script.
