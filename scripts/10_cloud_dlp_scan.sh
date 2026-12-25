
#!/bin/bash

# ==========================================================
# PURPOSE:
# Run Google Cloud Sensitive Data Protection against
# the BigQuery orders table using our Python DLP scanner.
#
# This script:
# 1. Checks required tools and authentication.
# 2. Enables the Sensitive Data Protection API.
# 3. Verifies the BigQuery table.
# 4. Checks the Python DLP scanner and dependencies.
# 5. Passes configuration to dlp_scanner.py.
# 6. Runs the PII inspection.
# ==========================================================


# ==========================================================
# 0. BASH CONFIGURATION
# ==========================================================

#!/bin/bash

# Stop execution when an eligible command fails.
set -e

# Display the line number when an error occurs.
trap 'echo "ERROR: DLP scan failed near line $LINENO."' ERR


# ==========================================================
# 1. GCP PROJECT CONFIGURATION
# ==========================================================

# Google Cloud project ID.
PROJECT_ID="bigquery-practice-lab"

# Google Cloud region.
REGION="us-central1"

# BigQuery dataset containing curated order records.
DATASET_NAME="processed"

# BigQuery table to inspect.
TABLE_NAME="orders"

# Column containing customer email information.
TARGET_COLUMN="customer_email"

# Maximum number of rows the Python scanner should inspect.
# Keep this limited initially to control API usage.
MAX_ROWS="1000"


# ==========================================================
# 2. PROJECT DIRECTORY CONFIGURATION
# ==========================================================

# Find the directory where this Bash script is stored.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Find the main project directory.
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Location of the Python DLP scanner.
SCANNER_FILE="$PROJECT_ROOT/src/dlp_scanner.py"


# ==========================================================
# 3. STARTING MESSAGE
# ==========================================================

echo "=========================================="
echo "Starting Sensitive Data Protection Scan"
echo "=========================================="

echo "Project: $PROJECT_ID"
echo "Region: $REGION"
echo "Dataset: $DATASET_NAME"
echo "Table: $TABLE_NAME"
echo "Target column: $TARGET_COLUMN"
echo "Maximum rows: $MAX_ROWS"


# ==========================================================
# 4. CHECK REQUIRED COMMAND-LINE TOOLS
# ==========================================================

echo "Checking required tools..."

# Check Google Cloud CLI.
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
# 5. CHECK PYTHON DLP SCANNER
# ==========================================================

echo "Checking Python DLP scanner..."

# -f checks whether the specified file exists.
if [ ! -f "$SCANNER_FILE" ]; then

    echo "ERROR: Python DLP scanner was not found."
    echo "$SCANNER_FILE"

    exit 1

fi

echo "Python DLP scanner found."


# ==========================================================
# 6. CHECK PYTHON DEPENDENCIES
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
# 7. SET ACTIVE GCP PROJECT
# ==========================================================

echo "Setting active GCP project..."

gcloud config set project "$PROJECT_ID"


# ==========================================================
# 8. CHECK GOOGLE CLOUD AUTHENTICATION
# ==========================================================

echo "Checking Application Default Credentials..."

# Python Google Cloud libraries use Application Default
# Credentials (ADC) to authenticate API requests.
#
# This command checks whether ADC can provide an access token.

if ! gcloud auth application-default print-access-token \
    >/dev/null 2>&1; then

    echo "ERROR: Application Default Credentials are unavailable."

    echo "Run this command first:"
    echo "gcloud auth application-default login"

    exit 1

fi

echo "Application Default Credentials are available."


# ==========================================================
# 9. ENABLE SENSITIVE DATA PROTECTION API
# ==========================================================

echo "Enabling Sensitive Data Protection API..."

# dlp.googleapis.com = Sensitive Data Protection API.
#
# This API allows Python code to inspect sensitive information.

gcloud services enable dlp.googleapis.com \
    --project="$PROJECT_ID"

echo "Sensitive Data Protection API enabled."


# ==========================================================
# 10. VERIFY BIGQUERY TABLE
# ==========================================================

echo "Checking BigQuery table..."

# Verify that the target table exists.
#
# Format:
# PROJECT_ID:DATASET_NAME.TABLE_NAME

if ! bq show \
    "$PROJECT_ID:$DATASET_NAME.$TABLE_NAME" \
    >/dev/null 2>&1; then

    echo "ERROR: Target BigQuery table does not exist."

    echo "$PROJECT_ID.$DATASET_NAME.$TABLE_NAME"

    exit 1

fi

echo "BigQuery table exists."


# ==========================================================
# 11. VERIFY TARGET COLUMN
# ==========================================================

echo "Checking target column..."

# Get the table schema in JSON format.
#
# Python checks whether customer_email exists in the schema.

bq show \
    --format=json \
    "$PROJECT_ID:$DATASET_NAME.$TABLE_NAME" \
    > "$PROJECT_ROOT/table_schema_temp.json"

python - "$PROJECT_ROOT/table_schema_temp.json" "$TARGET_COLUMN" <<'PYTHON'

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

# Remove the temporary schema file.
rm -f "$PROJECT_ROOT/table_schema_temp.json"


# ==========================================================
# 12. PASS CONFIGURATION TO PYTHON SCANNER
# ==========================================================

echo "Preparing DLP scanner configuration..."

# export makes these variables available to the Python process.
#
# DLP_PROJECT_ID = GCP project to use.
# DLP_DATASET_ID = BigQuery dataset to inspect.
# DLP_TABLE_ID = BigQuery table to inspect.
# DLP_TARGET_COLUMN = Column containing customer PII.
# DLP_MAX_ROWS = Maximum number of records to inspect.
# DLP_REGION = GCP region.

export DLP_PROJECT_ID="$PROJECT_ID"

export DLP_DATASET_ID="$DATASET_NAME"

export DLP_TABLE_ID="$TABLE_NAME"

export DLP_TARGET_COLUMN="$TARGET_COLUMN"

export DLP_MAX_ROWS="$MAX_ROWS"

export DLP_REGION="$REGION"


# ==========================================================
# 13. RUN PYTHON DLP SCANNER
# ==========================================================

echo "=========================================="
echo "Running Python DLP Scanner..."
echo "=========================================="

# python = Execute Python interpreter.
#
# "$SCANNER_FILE" = Execute src/dlp_scanner.py.
#
# The Python scanner must read the environment variables
# exported in the previous section.
#
# It should:
# 1. Query the configured BigQuery table.
# 2. Read the target column.
# 3. Submit values to Sensitive Data Protection.
# 4. Inspect for configured PII information types.
# 5. Display a summary of findings.

python "$SCANNER_FILE"


# ==========================================================
# 14. COMPLETION MESSAGE
# ==========================================================

echo "=========================================="
echo "SENSITIVE DATA PROTECTION SCAN FINISHED"
echo "=========================================="

echo "Project: $PROJECT_ID"

echo "Scanned table:"
echo "$PROJECT_ID.$DATASET_NAME.$TABLE_NAME"

echo "Scanned column:"
echo "$TARGET_COLUMN"

echo "Maximum rows configured:"
echo "$MAX_ROWS"

echo "=========================================="
