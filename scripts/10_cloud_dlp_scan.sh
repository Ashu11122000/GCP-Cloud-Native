
#!/bin/bash

# ==========================================================
# PURPOSE:
# Run Google Cloud Sensitive Data Protection against
# the BigQuery orders table using our Python DLP scanner.
#
# This script:
# 1. Checks required tools and authentication.
# 2. Verifies the active GCP project.
# 3. Checks the Sensitive Data Protection API.
# 4. Verifies the BigQuery table and target column.
# 5. Verifies the dedicated DLP RLS access policy.
# 6. Checks Python dependencies.
# 7. Passes configuration to dlp_scanner.py.
# 8. Runs the DLP inspection.
# 9. Cleans up temporary files.
#
# IMPORTANT:
# The current Python scanner inspects the entire table.
# TARGET_COLUMN is validated but does not restrict scanning
# to that column.
# ==========================================================


# ==========================================================
# 0. BASH CONFIGURATION AND ERROR HANDLING
# ==========================================================

# Stop on errors, undefined variables, and pipeline failures.
set -Eeuo pipefail

# Temporary schema file, populated later.
TEMP_SCHEMA_FILE=""

# Display useful error information when a command fails.
trap 'status=$?; echo "ERROR: DLP scan failed near line ${LINENO} (exit code: ${status})."; exit "$status"' ERR

# Automatically remove temporary files when the script exits.
cleanup() {

    if [[ -n "$TEMP_SCHEMA_FILE" && -f "$TEMP_SCHEMA_FILE" ]]; then

        rm -f "$TEMP_SCHEMA_FILE"

        echo "Temporary schema file removed."

    fi

}

trap cleanup EXIT


# ==========================================================
# 3. GCP PROJECT CONFIGURATION
# ==========================================================

# PROJECT_ID = Google Cloud project ID.

PROJECT_ID="bigquery-practice-lab"

# REGION = Google Cloud region.

REGION="us-central1"

# DATASET_NAME = BigQuery dataset containing curated records.

DATASET_NAME="processed"

# TABLE_NAME = BigQuery table to inspect.

TABLE_NAME="orders"

# Column containing customer email information.
# This is validated but the current scanner inspects
# the complete table.
TARGET_COLUMN="customer_email"

# Maximum number of rows to inspect.
MAX_ROWS="1000"

# DLP service agent.
DLP_SERVICE_AGENT="service-602118101700@dlp-api.iam.gserviceaccount.com"

# Dedicated RLS policy for the DLP service agent.
DLP_RLS_POLICY="dlp_service_agent_full_access"


# ==========================================================
# 4. TEMPORARY FILE CONFIGURATION
# ==========================================================

# Find the directory containing this script.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Find the project root directory.
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Python DLP scanner location.
SCANNER_FILE="$PROJECT_ROOT/src/dlp_scanner.py"


# ==========================================================
# 6. STARTING MESSAGE
# ==========================================================

echo
echo "=================================================="
echo " STARTING SENSITIVE DATA PROTECTION SCAN"
echo "=================================================="

echo "Project Directory: $PROJECT_ROOT"
echo "Project: $PROJECT_ID"
echo "Region: $REGION"
echo "Dataset: $DATASET_NAME"
echo "Table: $TABLE_NAME"
echo "Validated column: $TARGET_COLUMN"
echo "Maximum rows: $MAX_ROWS"
echo "DLP RLS policy: $DLP_RLS_POLICY"

echo
echo "NOTE: The current Python scanner inspects the"
echo "entire BigQuery table, not only one column."
echo

echo "=========================================="


# ==========================================================
# 7. VALIDATE CONFIGURATION
# ==========================================================

echo "Validating configuration..."

# Check whether MAX_ROWS contains a positive integer.

if [[ ! "$MAX_ROWS" =~ ^[1-9][0-9]*$ ]]; then

    echo "ERROR: MAX_ROWS must be a positive integer."
    exit 1

fi

echo "Configuration is valid."


# ==========================================================
# 8. CHECK REQUIRED COMMAND-LINE TOOLS
# ==========================================================

echo "Checking required command-line tools..."

# Verify Google Cloud CLI.
if ! command -v gcloud >/dev/null 2>&1; then

    echo "ERROR: Google Cloud CLI is unavailable."
    exit 1

fi

# Verify BigQuery CLI.
if ! command -v bq >/dev/null 2>&1; then

    echo "ERROR: BigQuery CLI is unavailable."
    exit 1

fi

# Verify Python.
if ! command -v python >/dev/null 2>&1; then

    echo "ERROR: Python is unavailable."
    exit 1

fi

# Verify grep.
if ! command -v grep >/dev/null 2>&1; then

    echo "ERROR: grep is unavailable."
    exit 1

fi

echo "Required command-line tools are available."


# ==========================================================
# 9. CHECK GOOGLE CLOUD AUTHENTICATION
# ==========================================================

echo "Checking Google Cloud authentication..."

# gcloud auth list = Display authenticated Google Cloud accounts.
#
# --filter=status:ACTIVE = Select the active account.
#
# --format=value(account) = Display only the account email.

ACTIVE_ACCOUNT="$(gcloud auth list \
    --filter=status:ACTIVE \
    --format='value(account)')"

if [[ -z "$ACTIVE_ACCOUNT" ]]; then

    echo "ERROR: No active Google Cloud account found."
    echo "Run: gcloud auth login"

    exit 1

fi

echo "Authenticated account: $ACTIVE_ACCOUNT"


# ==========================================================
# 10. CHECK PYTHON DLP SCANNER
# ==========================================================

echo
echo "Checking Python DLP scanner..."

if [[ ! -f "$SCANNER_FILE" ]]; then

    echo "ERROR: Python DLP scanner was not found."
    echo "Expected location: $SCANNER_FILE"

    exit 1

fi

echo "Python DLP scanner found."


# ==========================================================
# 11. CHECK PYTHON DEPENDENCIES
# ==========================================================

echo
echo "Checking Python dependencies..."

# Check Google Cloud DLP library.
if ! python -c "from google.cloud import dlp_v2" \
    >/dev/null 2>&1; then

    echo "ERROR: google-cloud-dlp is not installed."

    echo "Install using:"
    echo "python -m pip install google-cloud-dlp"

    exit 1

fi

# Check Google Cloud BigQuery library.
if ! python -c "from google.cloud import bigquery" \
    >/dev/null 2>&1; then

    echo "ERROR: google-cloud-bigquery is not installed."

    echo "Install using:"
    echo "python -m pip install google-cloud-bigquery"

    exit 1

fi

echo "Python dependencies are available."


# ==========================================================
# 7. SET AND VERIFY ACTIVE GCP PROJECT
# ==========================================================

echo
echo "Configuring active GCP project..."

gcloud config set project "$PROJECT_ID"

# Verify that the configured project is correct.
ACTIVE_PROJECT="$(gcloud config get-value project 2>/dev/null)"

if [[ "$ACTIVE_PROJECT" != "$PROJECT_ID" ]]; then

    echo "ERROR: Active GCP project does not match."
    echo "Expected: $PROJECT_ID"
    echo "Actual: $ACTIVE_PROJECT"

    exit 1

fi

# Verify project access.
gcloud projects describe "$PROJECT_ID" >/dev/null

echo "Active GCP project verified: $ACTIVE_PROJECT"


# ==========================================================
# 8. CHECK GOOGLE CLOUD AUTHENTICATION
# ==========================================================

echo
echo "Checking Application Default Credentials..."

# Python Google Cloud libraries use ADC.
if ! gcloud auth application-default print-access-token \
    >/dev/null 2>&1; then

    echo "ERROR: Application Default Credentials unavailable."

    echo "Run:"
    echo "gcloud auth application-default login"

    exit 1

fi

echo "Application Default Credentials are available."


# ==========================================================
# 9. CHECK SENSITIVE DATA PROTECTION API
# ==========================================================

echo
echo "Checking Sensitive Data Protection API..."

# Check whether the API is already enabled.
if gcloud services list \
    --enabled \
    --project="$PROJECT_ID" \
    --filter="config.name=dlp.googleapis.com" \
    --format="value(config.name)" \
    | grep -Fxq "dlp.googleapis.com"; then

    echo "Sensitive Data Protection API is already enabled."

else

    echo "Sensitive Data Protection API is not enabled."

    echo "Enabling the API..."

    gcloud services enable dlp.googleapis.com \
        --project="$PROJECT_ID"

    echo "Sensitive Data Protection API enabled."

fi


# ==========================================================
# 15. VERIFY BIGQUERY TABLE
# ==========================================================

echo
echo "Checking BigQuery table..."

TABLE_REFERENCE="$PROJECT_ID:$DATASET_NAME.$TABLE_NAME"

# Verify that the table exists.
if ! bq show "$TABLE_REFERENCE" >/dev/null 2>&1; then

    echo "ERROR: Target BigQuery table does not exist."
    echo "$TABLE_REFERENCE"

    exit 1

fi

echo "BigQuery table exists: $TABLE_REFERENCE"


# ==========================================================
# 16. PREPARE TEMPORARY SCHEMA FILE
# ==========================================================

echo
echo "Checking target column..."

# Create a temporary file for the table schema.
TEMP_SCHEMA_FILE="$(mktemp)"

# Retrieve the BigQuery table schema.
bq show \
    --format=json \
    "$TABLE_REFERENCE" \
    > "$TEMP_SCHEMA_FILE"

# Use Python to verify the requested column.
python - "$TEMP_SCHEMA_FILE" "$TARGET_COLUMN" <<'PYTHON'

import json
import sys

# Read command-line arguments.
schema_file = sys.argv[1]
target_column = sys.argv[2]

# Load BigQuery table metadata.
with open(schema_file, "r", encoding="utf-8") as file:
    table = json.load(file)

# Extract schema fields.
fields = table.get("schema", {}).get("fields", [])

# Extract column names.
column_names = [
    field.get("name")
    for field in fields
]

# Verify that the requested column exists.
if target_column not in column_names:

    raise SystemExit(
        f"ERROR: Column '{target_column}' was not found."
    )

print(
    f"Target column '{target_column}' exists."
)

print(
    "NOTE: Column validation does not restrict "
    "the current whole-table DLP inspection."
)

PYTHON

# Remove the temporary schema file.
rm -f "$TEMP_SCHEMA_FILE"

TEMP_SCHEMA_FILE=""

echo "Target column verification completed."


# ==========================================================
# 12. VERIFY DLP ROW-LEVEL SECURITY POLICY
# ==========================================================

echo
echo "Checking DLP Row-Level Security policy..."

# Retrieve existing row access policies.
RLS_POLICIES="$(bq ls --row_access_policies "$TABLE_REFERENCE")"

# Verify the dedicated policy name.
if ! printf '%s\n' "$RLS_POLICIES" \
    | grep -Fq "$DLP_RLS_POLICY"; then

    echo "ERROR: Dedicated DLP RLS policy was not found."

    echo "Expected policy: $DLP_RLS_POLICY"

    echo "Do not run the DLP scanner until the policy is configured."

    exit 1

fi

# Verify the DLP service agent is a grantee.
if ! printf '%s\n' "$RLS_POLICIES" \
    | grep -Fq "$DLP_SERVICE_AGENT"; then

    echo "ERROR: DLP service agent is not listed as an RLS grantee."

    echo "Expected service agent: $DLP_SERVICE_AGENT"

    exit 1

fi

echo "Dedicated DLP RLS policy exists."
echo "DLP service agent is listed as a policy grantee."


# ==========================================================
# 13. PASS CONFIGURATION TO PYTHON SCANNER
# ==========================================================

echo
echo "Preparing DLP scanner configuration..."

# Pass the GCP project ID.
export DLP_PROJECT_ID="$PROJECT_ID"

# Pass the BigQuery dataset.
export DLP_DATASET_ID="$DATASET_NAME"

# Pass the BigQuery table.
export DLP_TABLE_ID="$TABLE_NAME"

# Pass the target column for configuration/validation.
export DLP_TARGET_COLUMN="$TARGET_COLUMN"

# Pass the maximum number of rows.
export DLP_MAX_ROWS="$MAX_ROWS"

# Pass the DLP region.
export DLP_REGION="$REGION"

echo "DLP scanner configuration prepared."


# ==========================================================
# 14. RUN PYTHON DLP SCANNER
# ==========================================================

echo
echo "=================================================="
echo " RUNNING PYTHON DLP SCANNER"
echo "=================================================="

# Execute the Python scanner.
#
# --location explicitly selects the DLP processing region.
#
# This submits a NEW DLP inspection job.
# It may incur additional cloud charges.

python "$SCANNER_FILE" \
    --location "$REGION"


# ==========================================================
# 15. COMPLETION MESSAGE
# ==========================================================

echo
echo "=================================================="
echo " SENSITIVE DATA PROTECTION SCAN FINISHED"
echo "=================================================="

echo "Project: $PROJECT_ID"
echo "Dataset: $DATASET_NAME"
echo "Table: $TABLE_NAME"
echo "Validated column: $TARGET_COLUMN"
echo "Maximum rows configured: $MAX_ROWS"
echo "DLP region: $REGION"

echo
echo "DLP scanner process completed successfully."
echo "Check the Python scanner output for:"
echo "- Final job state"
echo "- Bytes processed"
echo "- Sensitive information findings"
echo "- DLP job errors"

echo "=================================================="
