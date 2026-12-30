
#!/usr/bin/env bash

# ============================================================
# FILE: scripts/09_cloud_dlp_scan.sh
# PROJECT: GCP Cloud-Native Data Platform
#
# PURPOSE:
# 1. Validate GCP authentication and project configuration.
# 2. Validate Sensitive Data Protection API.
# 3. Validate Python dependencies.
# 4. Validate BigQuery dataset and table.
# 5. Validate customer_email using the BigQuery Python client.
# 6. Verify the DLP service agent's row access policy.
# 7. Execute the Python DLP scanner.
#
# NOTE:
# The scanner inspects the complete table.
# MAX_ROWS limits the number of rows inspected.
# TARGET_COLUMN is validated but does not restrict scanning.
# ============================================================

set -Eeuo pipefail

# ------------------------------------------------------------
# 1. Configuration
# ------------------------------------------------------------

PROJECT_ID="bigquery-practice-lab"
REGION="us-central1"

DATASET_NAME="processed"
TABLE_NAME="orders"
TARGET_COLUMN="customer_email"

MAX_ROWS="1000"

DLP_POLICY_ID="dlp_service_agent_full_access"
DLP_SERVICE_AGENT="service-602118101700@dlp-api.iam.gserviceaccount.com"

TABLE_REFERENCE="${PROJECT_ID}:${DATASET_NAME}.${TABLE_NAME}"

# ------------------------------------------------------------
# 2. Error handling
# ------------------------------------------------------------

error_handler() {
    local exit_code=$?
    local line_number=$1

    echo
    echo "ERROR: DLP scan failed near line ${line_number}."
    echo "Exit code: ${exit_code}."

    exit "$exit_code"
}

trap 'error_handler $LINENO' ERR

# ------------------------------------------------------------
# 3. Locate project directory and scanner
# ------------------------------------------------------------

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

SCANNER_FILE="${PROJECT_ROOT}/src/dlp_scanner.py"

# ------------------------------------------------------------
# 4. Display configuration
# ------------------------------------------------------------

echo
echo "=================================================="
echo " STARTING SENSITIVE DATA PROTECTION SCAN"
echo "=================================================="

echo "Project Directory: ${PROJECT_ROOT}"
echo "Project: ${PROJECT_ID}"
echo "Region: ${REGION}"
echo "Dataset: ${DATASET_NAME}"
echo "Table: ${TABLE_NAME}"
echo "Validated column: ${TARGET_COLUMN}"
echo "Maximum rows: ${MAX_ROWS}"
echo "DLP RLS policy: ${DLP_POLICY_ID}"
echo "DLP service agent: ${DLP_SERVICE_AGENT}"

echo
echo "NOTE: The scanner inspects the complete table."
echo "MAX_ROWS limits the number of rows inspected."
echo "The target column is validated but does not restrict"
echo "the scan to that individual column."
echo

# ------------------------------------------------------------
# 5. Validate configuration
# ------------------------------------------------------------

echo "Validating configuration..."

if [[ -z "$PROJECT_ID" ||
      -z "$REGION" ||
      -z "$DATASET_NAME" ||
      -z "$TABLE_NAME" ||
      -z "$TARGET_COLUMN" ||
      -z "$DLP_POLICY_ID" ||
      -z "$DLP_SERVICE_AGENT" ]]; then

    echo "ERROR: Required configuration is missing."
    exit 1
fi

if ! [[ "$MAX_ROWS" =~ ^[1-9][0-9]*$ ]]; then
    echo "ERROR: MAX_ROWS must be a positive integer."
    exit 1
fi

echo "Configuration is valid."

# ------------------------------------------------------------
# 6. Check required command-line tools
# ------------------------------------------------------------

echo
echo "Checking required command-line tools..."

for COMMAND in gcloud bq grep; do
    if ! command -v "$COMMAND" >/dev/null 2>&1; then
        echo "ERROR: Required command not found: ${COMMAND}"
        exit 1
    fi
done

echo "Google Cloud CLI, BigQuery CLI, and grep are available."

# ------------------------------------------------------------
# 7. Detect Python interpreter
# ------------------------------------------------------------

echo
echo "Detecting Python interpreter..."

PYTHON_CMD=""

VENV_PATH="${VIRTUAL_ENV:-}"

if [[ -n "$VENV_PATH" ]] && [[ "$VENV_PATH" == *:* ]]; then
    if command -v cygpath >/dev/null 2>&1; then
        VENV_PATH="$(cygpath -u "$VENV_PATH")"
    fi
fi

PYTHON_CANDIDATES=()

if [[ -n "$VENV_PATH" ]]; then
    PYTHON_CANDIDATES+=(
        "${VENV_PATH}/Scripts/python.exe"
        "${VENV_PATH}/bin/python"
    )
fi

PYTHON_CANDIDATES+=(
    "${PROJECT_ROOT}/venv/Scripts/python.exe"
    "${PROJECT_ROOT}/.venv/Scripts/python.exe"
    "${PROJECT_ROOT}/.venv-wsl/bin/python"
    "${PROJECT_ROOT}/venv/bin/python"
)

for CANDIDATE in "${PYTHON_CANDIDATES[@]}"; do
    if [[ -x "$CANDIDATE" ]]; then
        PYTHON_CMD="$CANDIDATE"
        break
    fi
done

if [[ -z "$PYTHON_CMD" ]]; then
    if command -v python >/dev/null 2>&1; then
        PYTHON_CMD="$(command -v python)"
    elif command -v python3 >/dev/null 2>&1; then
        PYTHON_CMD="$(command -v python3)"
    else
        echo "ERROR: Python interpreter not found."
        exit 1
    fi
fi

echo "Selected Python: ${PYTHON_CMD}"

"$PYTHON_CMD" --version

# ------------------------------------------------------------
# 8. Configure Python for Google Cloud CLI
# ------------------------------------------------------------

echo
echo "Configuring Python for Google Cloud CLI..."

CLOUDSDK_PYTHON_PATH="$PYTHON_CMD"

if command -v cygpath >/dev/null 2>&1; then
    if [[ "$PYTHON_CMD" == /* ]]; then
        CLOUDSDK_PYTHON_PATH="$(cygpath -w "$PYTHON_CMD")"
    fi
fi

export CLOUDSDK_PYTHON="$CLOUDSDK_PYTHON_PATH"

echo "CLOUDSDK_PYTHON=${CLOUDSDK_PYTHON}"

# ------------------------------------------------------------
# 9. Validate DLP scanner file
# ------------------------------------------------------------

echo
echo "Checking Python DLP scanner..."

if [[ ! -f "$SCANNER_FILE" ]]; then
    echo "ERROR: DLP scanner file not found:"
    echo "$SCANNER_FILE"
    exit 1
fi

echo "Python DLP scanner found: ${SCANNER_FILE}"

# ------------------------------------------------------------
# 10. Check Google Cloud authentication
# ------------------------------------------------------------

echo
echo "Checking Google Cloud authentication..."

ACTIVE_ACCOUNT="$(gcloud auth list \
    --filter="status:ACTIVE" \
    --format="value(account)")"

if [[ -z "$ACTIVE_ACCOUNT" ]]; then
    echo "ERROR: No active Google Cloud account."
    echo "Run: gcloud auth login"
    exit 1
fi

echo "Authenticated account: ${ACTIVE_ACCOUNT}"

# ------------------------------------------------------------
# 11. Configure active GCP project
# ------------------------------------------------------------

echo
echo "Configuring active GCP project..."

gcloud config set project "$PROJECT_ID" --quiet

ACTIVE_PROJECT="$(gcloud config get-value project 2>/dev/null)"

if [[ "$ACTIVE_PROJECT" != "$PROJECT_ID" ]]; then
    echo "ERROR: Active project verification failed."
    exit 1
fi

echo "Active GCP project verified: ${ACTIVE_PROJECT}"

# ------------------------------------------------------------
# 12. Check Application Default Credentials
# ------------------------------------------------------------

echo
echo "Checking Application Default Credentials..."

if ! gcloud auth application-default print-access-token >/dev/null 2>&1; then
    echo "ERROR: Application Default Credentials unavailable."
    echo "Run: gcloud auth application-default login"
    exit 1
fi

echo "Application Default Credentials are available."

# ------------------------------------------------------------
# 13. Check Sensitive Data Protection API
# ------------------------------------------------------------

echo
echo "Checking Sensitive Data Protection API..."

ENABLED_APIS="$(gcloud services list \
    --enabled \
    --project="$PROJECT_ID" \
    --format="value(config.name)")"

if ! grep -Fxq "dlp.googleapis.com" <<< "$ENABLED_APIS"; then

    echo "Enabling Sensitive Data Protection API..."

    gcloud services enable dlp.googleapis.com \
        --project="$PROJECT_ID" \
        --quiet
else
    echo "Sensitive Data Protection API is already enabled."
fi

# ------------------------------------------------------------
# 14. Check Python dependencies
# ------------------------------------------------------------

echo
echo "Checking Python dependencies..."

"$PYTHON_CMD" - <<'PY'
import importlib
import sys

required_modules = [
    "google.cloud.dlp_v2",
    "google.cloud.bigquery",
    "google.auth",
    "google.auth.transport.requests",
    "requests",
    "google.api_core.exceptions",
]

missing = []

for module_name in required_modules:
    try:
        importlib.import_module(module_name)
    except ImportError:
        missing.append(module_name)

if missing:
    print("ERROR: Missing Python dependencies:")

    for module_name in missing:
        print(f"  - {module_name}")

    sys.exit(1)

print("Required Python dependencies are available.")
PY

# ------------------------------------------------------------
# 15. Check BigQuery dataset
# ------------------------------------------------------------

echo
echo "Checking BigQuery dataset..."

if ! bq show \
    --project_id="$PROJECT_ID" \
    "${PROJECT_ID}:${DATASET_NAME}" >/dev/null 2>&1; then

    echo "ERROR: BigQuery dataset does not exist."
    exit 1
fi

echo "BigQuery dataset exists."

# ------------------------------------------------------------
# 16. Check BigQuery table
# ------------------------------------------------------------

echo
echo "Checking BigQuery table..."

if ! bq show \
    --project_id="$PROJECT_ID" \
    "$TABLE_REFERENCE" >/dev/null 2>&1; then

    echo "ERROR: BigQuery table does not exist:"
    echo "$TABLE_REFERENCE"
    exit 1
fi

echo "BigQuery table exists: ${TABLE_REFERENCE}"

# ------------------------------------------------------------
# 17. Validate target column directly using BigQuery client
#
# No temporary metadata file.
# No Data Catalog dependency.
# ------------------------------------------------------------

echo
echo "Checking target column..."

export DLP_PROJECT_ID="$PROJECT_ID"
export DLP_DATASET_NAME="$DATASET_NAME"
export DLP_TABLE_NAME="$TABLE_NAME"
export DLP_TARGET_COLUMN="$TARGET_COLUMN"

"$PYTHON_CMD" - <<'PY'
import os
import sys

from google.cloud import bigquery

project_id = os.environ["DLP_PROJECT_ID"]
dataset_name = os.environ["DLP_DATASET_NAME"]
table_name = os.environ["DLP_TABLE_NAME"]
target_column = os.environ["DLP_TARGET_COLUMN"]

try:
    client = bigquery.Client(project=project_id)

    table_reference = f"{project_id}.{dataset_name}.{table_name}"

    table = client.get_table(table_reference)

    column_names = {
        field.name
        for field in table.schema
    }

    if target_column not in column_names:
        print(f"ERROR: Column '{target_column}' does not exist.")
        print("Available columns:")

        for column in sorted(column_names):
            print(f"  - {column}")

        sys.exit(1)

    print(f"Target column '{target_column}' exists.")
    print("BigQuery schema validation completed.")

except Exception as error:
    print(f"ERROR: BigQuery schema validation failed: {error}")
    sys.exit(1)
PY

# ------------------------------------------------------------
# 18. Verify DLP Row-Level Security policy using REST API
#
# Avoids list_row_access_policies(), which is unavailable
# in the installed BigQuery Python Client.
# ------------------------------------------------------------

echo
echo "Checking DLP Row-Level Security policy..."

"$PYTHON_CMD" - \
    "$PROJECT_ID" \
    "$DATASET_NAME" \
    "$TABLE_NAME" \
    "$DLP_POLICY_ID" \
    "$DLP_SERVICE_AGENT" <<'PY'

import sys
import requests
import google.auth

from google.auth.transport.requests import AuthorizedSession

project_id = sys.argv[1]
dataset_id = sys.argv[2]
table_id = sys.argv[3]
expected_policy_id = sys.argv[4]
service_agent = sys.argv[5]

scope = "https://www.googleapis.com/auth/cloud-platform"

try:
    credentials, _ = google.auth.default(scopes=[scope])

    session = AuthorizedSession(credentials)

    url = (
        "https://bigquery.googleapis.com/bigquery/v2/"
        f"projects/{project_id}/datasets/{dataset_id}/"
        f"tables/{table_id}/rowAccessPolicies"
    )

    policies = []
    page_token = None

    while True:
        params = {"pageSize": 1000}

        if page_token:
            params["pageToken"] = page_token

        response = session.get(
            url,
            params=params,
            timeout=60,
        )

        if not response.ok:
            print("ERROR: Unable to retrieve row access policies.")
            print(f"HTTP status: {response.status_code}")
            print(f"API response: {response.text}")
            print(
                "Check bigquery.rowAccessPolicies.list permission."
            )
            sys.exit(1)

        data = response.json()

        policies.extend(data.get("rowAccessPolicies", []))

        page_token = data.get("nextPageToken")

        if not page_token:
            break

    matching_policy = None

    for policy in policies:
        reference = policy.get("rowAccessPolicyReference", {})

        if reference.get("policyId") == expected_policy_id:
            matching_policy = policy
            break

    if matching_policy is None:
        print(
            f"ERROR: Policy '{expected_policy_id}' "
            "was not found on the target table."
        )

        if policies:
            print("Existing policies:")

            for policy in policies:
                reference = policy.get("rowAccessPolicyReference", {})
                print(f"  - {reference.get('policyId', '(unknown)')}")

        sys.exit(1)

    grantees = matching_policy.get("grantees", [])

    accepted_values = {
        service_agent,
        f"serviceAccount:{service_agent}",
    }

    if not any(grantee in accepted_values for grantee in grantees):
        print("ERROR: DLP service agent is not a policy grantee.")
        print(f"Expected: {service_agent}")
        print("Current grantees:")

        for grantee in grantees:
            print(f"  - {grantee}")

        sys.exit(1)

    print(f"Row access policy found: {expected_policy_id}")
    print(f"DLP service agent verified: {service_agent}")
    print("Row access policy verification completed.")

except requests.RequestException as error:
    print(f"ERROR: BigQuery REST API request failed: {error}")
    sys.exit(1)

except Exception as error:
    print(f"ERROR: Policy verification failed: {error}")
    sys.exit(1)

PY

# ------------------------------------------------------------
# 19. Export DLP scanner configuration
# ------------------------------------------------------------

echo
echo "Preparing DLP scanner configuration..."

export GCP_PROJECT_ID="$PROJECT_ID"
export GOOGLE_CLOUD_PROJECT="$PROJECT_ID"
export PROJECT_ID="$PROJECT_ID"

export BIGQUERY_DATASET="$DATASET_NAME"
export DATASET_NAME="$DATASET_NAME"
export DATASET_ID="$DATASET_NAME"

export BIGQUERY_TABLE="$TABLE_NAME"
export TABLE_NAME="$TABLE_NAME"
export TABLE_ID="$TABLE_NAME"

export DLP_LOCATION="$REGION"
export DLP_MAX_ROWS="$MAX_ROWS"
export MAX_ROWS="$MAX_ROWS"

echo "Project: ${PROJECT_ID}"
echo "Dataset: ${DATASET_NAME}"
echo "Table: ${TABLE_NAME}"
echo "DLP location: ${REGION}"
echo "Maximum rows: ${MAX_ROWS}"

# ------------------------------------------------------------
# 20. Execute Python DLP scanner
# ------------------------------------------------------------

echo
echo "=================================================="
echo " RUNNING PYTHON DLP SCANNER"
echo "=================================================="

"$PYTHON_CMD" "$SCANNER_FILE" \
    --project "$PROJECT_ID" \
    --dataset "$DATASET_NAME" \
    --table "$TABLE_NAME" \
    --location "$REGION" \
    --max-rows "$MAX_ROWS"

# ------------------------------------------------------------
# 21. Completion
# ------------------------------------------------------------

echo
echo "=================================================="
echo " DLP SCAN COMMAND COMPLETED"
echo "=================================================="
