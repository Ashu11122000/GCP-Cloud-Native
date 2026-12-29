
#!/bin/bash

# ==========================================================
# PURPOSE:
# Run Google Cloud Sensitive Data Protection against
# the BigQuery orders table using our Python DLP scanner.
#
# This script:
# 1. Configures Google Cloud authentication.
# 2. Checks required command-line tools.
# 3. Checks the Python DLP scanner.
# 4. Checks Python dependencies.
# 5. Verifies Application Default Credentials.
# 6. Enables the Sensitive Data Protection API.
# 7. Verifies the BigQuery table and target column.
# 8. Passes configuration to dlp_scanner.py.
# 9. Runs the PII inspection.
#
# IMPORTANT:
# The current Python scanner performs inspection on the
# configured BigQuery table. DLP_TARGET_COLUMN is validated
# but does not restrict inspection to that column.
# ==========================================================


# ==========================================================
# 0. BASH CONFIGURATION AND ERROR HANDLING
# ==========================================================

# -E = Allow ERR traps to be inherited by functions and subshells.
# -e = Stop when an eligible command fails.
# -u = Treat unset variables as errors.
# pipefail = A pipeline fails if any command in it fails.

set -Eeuo pipefail

# Display an error message when an eligible command fails.

trap 'echo "ERROR: DLP scan failed near line $LINENO. Command: $BASH_COMMAND" >&2' ERR


# ==========================================================
# 1. FIND PROJECT DIRECTORY
# ==========================================================

# BASH_SOURCE[0] = Path of the currently executing script.
#
# dirname = Extract the directory containing the script.
#
# SCRIPT_DIR = Absolute path of the scripts directory.

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

# PROJECT_ROOT = Parent directory of the scripts folder.

PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"

# Change the current working directory to the project root.

cd "$PROJECT_ROOT"


# ==========================================================
# 2. WINDOWS / WSL GOOGLE CLOUD AUTHENTICATION
# ==========================================================

# Reuse the Windows Google Cloud configuration when
# this script is running in WSL and that directory exists.

WINDOWS_GCLOUD_CONFIG="/mnt/c/Users/Ashish/AppData/Roaming/gcloud"

if [[ -d "$WINDOWS_GCLOUD_CONFIG" ]]; then

    export CLOUDSDK_CONFIG="$WINDOWS_GCLOUD_CONFIG"

fi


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

# TARGET_COLUMN = Column expected to contain customer email data.
#
# The current scanner validates this column but performs
# inspection on the configured table.

TARGET_COLUMN="customer_email"

# MAX_ROWS = Maximum number of rows the scanner should inspect.
#
# Keep this limited initially to control API usage.

MAX_ROWS="1000"

# SCANNER_FILE = Location of the Python DLP scanner.

SCANNER_FILE="$PROJECT_ROOT/src/dlp_scanner.py"


# ==========================================================
# 4. TEMPORARY FILE CONFIGURATION
# ==========================================================

# TEMP_DIR = Temporary directory used to store table metadata.

TEMP_DIR=""

# SCHEMA_FILE = Temporary JSON file containing BigQuery schema.

SCHEMA_FILE=""


# ==========================================================
# 5. TEMPORARY FILE CLEANUP
# ==========================================================

# cleanup = Function to remove temporary files.

cleanup() {

    if [[ -n "$TEMP_DIR" && -d "$TEMP_DIR" ]]; then

        rm -rf -- "$TEMP_DIR"

        echo "Temporary files cleaned up."

    fi

}

# EXIT = Execute cleanup when the script finishes.

trap cleanup EXIT


# ==========================================================
# 6. STARTING MESSAGE
# ==========================================================

echo "=========================================="
echo "Starting Sensitive Data Protection Scan"
echo "=========================================="

echo "Project Directory: $PROJECT_ROOT"
echo "Project: $PROJECT_ID"
echo "Region: $REGION"
echo "Dataset: $DATASET_NAME"
echo "Table: $TABLE_NAME"
echo "Target column: $TARGET_COLUMN"
echo "Maximum rows: $MAX_ROWS"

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

# command -v = Check whether a command exists.
#
# ! = Reverse the result.
#
# >/dev/null = Hide normal output.
#
# 2>&1 = Hide error output too.

if ! command -v gcloud >/dev/null 2>&1; then

    echo "ERROR: Google Cloud CLI is not installed."
    exit 1

fi

# Check BigQuery CLI.

if ! command -v bq >/dev/null 2>&1; then

    echo "ERROR: BigQuery CLI is not installed."
    exit 1

fi

# Check Python.

if ! command -v python >/dev/null 2>&1; then

    echo "ERROR: Python is not installed."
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

echo "Checking Python DLP scanner..."

# -f = Check whether a regular file exists.

if [[ ! -f "$SCANNER_FILE" ]]; then

    echo "ERROR: Python DLP scanner was not found."
    echo "Expected location: $SCANNER_FILE"

    exit 1

fi

echo "Python DLP scanner found."


# ==========================================================
# 11. CHECK PYTHON DEPENDENCIES
# ==========================================================

echo "Checking Python dependencies..."

# google-cloud-dlp provides the Sensitive Data Protection client.

if ! python -c "from google.cloud import dlp_v2" >/dev/null 2>&1; then

    echo "ERROR: google-cloud-dlp is not installed."

    echo "Install it using:"
    echo "python -m pip install google-cloud-dlp"

    exit 1

fi

# google-cloud-bigquery allows the scanner to query BigQuery.

if ! python -c "from google.cloud import bigquery" >/dev/null 2>&1; then

    echo "ERROR: google-cloud-bigquery is not installed."

    echo "Install it using:"
    echo "python -m pip install google-cloud-bigquery"

    exit 1

fi

echo "Python dependencies are available."


# ==========================================================
# 12. CHECK APPLICATION DEFAULT CREDENTIALS
# ==========================================================

echo "Checking Application Default Credentials..."

# Application Default Credentials (ADC) are used by
# Google Cloud Python libraries to authenticate API requests.
#
# This command checks whether ADC can provide an access token.
#
# This is separate from checking the active gcloud account.

if ! gcloud auth application-default print-access-token \
    >/dev/null 2>&1; then

    echo "ERROR: Application Default Credentials are unavailable."

    echo "Run this command first:"
    echo "gcloud auth application-default login"

    exit 1

fi

echo "Application Default Credentials are available."


# ==========================================================
# 13. SET ACTIVE GCP PROJECT
# ==========================================================

echo "Setting active GCP project..."

# gcloud config set project = Select the active project.
#
# --quiet = Avoid interactive confirmation prompts.

gcloud config set project "$PROJECT_ID" --quiet

# Verify the active project.

ACTIVE_PROJECT="$(gcloud config get-value project 2>/dev/null)"

if [[ "$ACTIVE_PROJECT" != "$PROJECT_ID" ]]; then

    echo "ERROR: Active GCP project does not match."
    echo "Expected: $PROJECT_ID"
    echo "Actual: $ACTIVE_PROJECT"

    exit 1

fi

echo "Active GCP project verified: $ACTIVE_PROJECT"


# ==========================================================
# 14. ENABLE SENSITIVE DATA PROTECTION API
# ==========================================================

echo "Enabling Sensitive Data Protection API..."

# dlp.googleapis.com = Sensitive Data Protection API.
#
# This API allows Python code to inspect sensitive information.

gcloud services enable dlp.googleapis.com \
    --project="$PROJECT_ID" \
    --quiet

echo "Sensitive Data Protection API enabled."


# ==========================================================
# 15. VERIFY BIGQUERY TABLE
# ==========================================================

echo "Checking BigQuery table..."

# bq show = Display information about a BigQuery resource.
#
# Format:
# PROJECT_ID:DATASET_NAME.TABLE_NAME

if ! bq show \
    "$PROJECT_ID:$DATASET_NAME.$TABLE_NAME" \
    >/dev/null 2>&1; then

    echo "ERROR: Target BigQuery table does not exist."

    echo "Expected table:"
    echo "$PROJECT_ID.$DATASET_NAME.$TABLE_NAME"

    exit 1

fi

echo "BigQuery table exists."


# ==========================================================
# 16. PREPARE TEMPORARY SCHEMA FILE
# ==========================================================

echo "Preparing temporary BigQuery schema file..."

# mktemp -d = Create a unique temporary directory.

TEMP_DIR="$(mktemp -d)"

# SCHEMA_FILE = Temporary JSON file containing table schema.

SCHEMA_FILE="$TEMP_DIR/table_schema.json"

# bq show --format=json = Retrieve table information in JSON format.
#
# > = Redirect output into the temporary schema file.

bq show \
    --format=json \
    "$PROJECT_ID:$DATASET_NAME.$TABLE_NAME" \
    > "$SCHEMA_FILE"

echo "BigQuery schema retrieved."


# ==========================================================
# 17. VERIFY TARGET COLUMN
# ==========================================================

echo "Checking target column..."

# Python reads the BigQuery schema JSON.
#
# json.load() = Read and parse JSON data.
#
# fields = List of table columns.
#
# The script checks whether TARGET_COLUMN exists.

python - "$SCHEMA_FILE" "$TARGET_COLUMN" <<'PYTHON'

import json
import sys

schema_file = sys.argv[1]
target_column = sys.argv[2]

with open(schema_file, "r", encoding="utf-8") as file:
    table = json.load(file)

fields = table.get("schema", {}).get("fields", [])

column_names = [
    field.get("name")
    for field in fields
]

if target_column not in column_names:

    raise SystemExit(
        f"ERROR: Column '{target_column}' was not found."
    )

print(f"Target column '{target_column}' exists.")

PYTHON

echo "Target column validation completed."


# ==========================================================
# 18. PASS CONFIGURATION TO PYTHON SCANNER
# ==========================================================

echo "Preparing DLP scanner configuration..."

# export = Make variables available to child processes.
#
# DLP_PROJECT_ID = GCP project to use.
#
# DLP_DATASET_ID = BigQuery dataset to inspect.
#
# DLP_TABLE_ID = BigQuery table to inspect.
#
# DLP_TARGET_COLUMN = Column validated by this script.
#
# DLP_MAX_ROWS = Maximum number of rows to inspect.
#
# DLP_REGION = Google Cloud region.

export DLP_PROJECT_ID="$PROJECT_ID"

export DLP_DATASET_ID="$DATASET_NAME"

export DLP_TABLE_ID="$TABLE_NAME"

export DLP_TARGET_COLUMN="$TARGET_COLUMN"

export DLP_MAX_ROWS="$MAX_ROWS"

export DLP_REGION="$REGION"

echo "DLP scanner configuration prepared."


# ==========================================================
# 19. RUN PYTHON DLP SCANNER
# ==========================================================

echo "=========================================="
echo "Running Python DLP Scanner..."
echo "=========================================="

# python = Execute Python interpreter.
#
# "$SCANNER_FILE" = Execute src/dlp_scanner.py.
#
# --location = Pass the Google Cloud inspection location.
#
# The Python scanner uses the environment variables exported
# above to configure the BigQuery inspection job.

python "$SCANNER_FILE" \
    --location "$REGION"


# ==========================================================
# 20. COMPLETION MESSAGE
# ==========================================================

echo "=========================================="
echo "SENSITIVE DATA PROTECTION SCAN FINISHED"
echo "=========================================="

echo "Project:"
echo "$PROJECT_ID"

echo "Scanned table:"
echo "$PROJECT_ID.$DATASET_NAME.$TABLE_NAME"

echo "Validated column:"
echo "$TARGET_COLUMN"

echo "Maximum rows configured:"
echo "$MAX_ROWS"

echo "DLP inspection location:"
echo "$REGION"

echo "=========================================="
echo "Sensitive Data Protection scan completed."
echo "=========================================="

# End of script.