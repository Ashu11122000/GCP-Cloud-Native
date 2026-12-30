
#!/bin/bash

# ==========================================================
# FILE: scripts/08_schema_registry.sh
# PROJECT: GCP Cloud-Native Data Platform
#
# PURPOSE:
# Configure Google Cloud Pub/Sub Schema Registry.
#
# This script:
# 1. Checks required command-line tools.
# 2. Detects a usable Python interpreter.
# 3. Locates and validates the local Avro schema.
# 4. Sets and verifies the active GCP project.
# 5. Enables the Pub/Sub API.
# 6. Creates the Pub/Sub topic if it does not exist.
# 7. Creates the Avro schema if it does not exist.
# 8. Verifies an existing schema against the local definition.
# 9. Attaches the schema to the Pub/Sub topic.
# 10. Configures JSON message encoding.
# 11. Verifies the final configuration.
#
# IMPORTANT:
# Existing topics and matching schemas are reused.
# Existing schema definitions are never overwritten.
# A different existing schema definition causes a safe failure.
# ==========================================================


# ==========================================================
# 0. BASH CONFIGURATION AND ERROR HANDLING
# ==========================================================

set -Eeuo pipefail

trap 'status=$?; echo "ERROR: Script failed near line $LINENO (exit code: $status). Check the command above."; exit "$status"' ERR


# ==========================================================
# 1. GCP PROJECT CONFIGURATION
# ==========================================================

PROJECT_ID="bigquery-practice-lab"

TOPIC_NAME="orders-stream-topic"

SCHEMA_ID="orders-event-schema"

SCHEMA_TYPE="AVRO"

MESSAGE_ENCODING="JSON"


# ==========================================================
# 2. FIND PROJECT DIRECTORY
# ==========================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

SCHEMA_FILE="$PROJECT_ROOT/schemas/order_event.avsc"


# ==========================================================
# 3. STARTING MESSAGE
# ==========================================================

echo "=========================================="
echo "Starting Pub/Sub Schema Registry Setup"
echo "=========================================="

echo "Project Directory: $PROJECT_ROOT"
echo "GCP Project: $PROJECT_ID"
echo "Pub/Sub Topic: $TOPIC_NAME"
echo "Schema ID: $SCHEMA_ID"
echo "Schema Type: $SCHEMA_TYPE"
echo "Message Encoding: $MESSAGE_ENCODING"

echo "=========================================="


# ==========================================================
# 4. CHECK REQUIRED COMMAND-LINE TOOLS
# ==========================================================

echo "Checking required command-line tools..."

for COMMAND in gcloud grep; do

    if ! command -v "$COMMAND" >/dev/null 2>&1; then
        echo "ERROR: Required command not found: $COMMAND"
        exit 1
    fi

done

echo "Google Cloud CLI and grep are available."


# ==========================================================
# 5. DETECT PYTHON INTERPRETER
# ==========================================================

echo "Detecting Python interpreter..."

PYTHON_CMD=""

# Prefer the active virtual environment.
if [[ -n "${VIRTUAL_ENV:-}" ]]; then

    if [[ -x "$VIRTUAL_ENV/Scripts/python.exe" ]]; then
        PYTHON_CMD="$VIRTUAL_ENV/Scripts/python.exe"

    elif [[ -x "$VIRTUAL_ENV/bin/python" ]]; then
        PYTHON_CMD="$VIRTUAL_ENV/bin/python"

    fi

fi

# Check common project virtual-environment locations.
if [[ -z "$PYTHON_CMD" && -x "$PROJECT_ROOT/.venv/Scripts/python.exe" ]]; then
    PYTHON_CMD="$PROJECT_ROOT/.venv/Scripts/python.exe"
fi

if [[ -z "$PYTHON_CMD" && -x "$PROJECT_ROOT/venv/Scripts/python.exe" ]]; then
    PYTHON_CMD="$PROJECT_ROOT/venv/Scripts/python.exe"
fi

if [[ -z "$PYTHON_CMD" && -x "$PROJECT_ROOT/.venv-wsl/bin/python" ]]; then
    PYTHON_CMD="$PROJECT_ROOT/.venv-wsl/bin/python"
fi

# Fall back to Python available on PATH.
if [[ -z "$PYTHON_CMD" ]]; then

    if command -v python >/dev/null 2>&1; then
        PYTHON_CMD="$(command -v python)"

    elif command -v python3 >/dev/null 2>&1; then
        PYTHON_CMD="$(command -v python3)"

    fi

fi

if [[ -z "$PYTHON_CMD" ]]; then
    echo "ERROR: Python was not found."
    echo "Install Python or activate the project virtual environment."
    exit 1
fi

echo "Selected Python: $PYTHON_CMD"

"$PYTHON_CMD" --version


# ==========================================================
# 6. CONFIGURE PYTHON FOR GOOGLE CLOUD CLI
# ==========================================================

echo "Configuring Python for Google Cloud CLI..."

# Convert Windows Python paths when running Git Bash.
if command -v cygpath >/dev/null 2>&1; then

    PYTHON_WINDOWS_PATH="$(cygpath -w "$PYTHON_CMD")"

    export CLOUDSDK_PYTHON="$PYTHON_WINDOWS_PATH"

else

    export CLOUDSDK_PYTHON="$PYTHON_CMD"

fi

echo "CLOUDSDK_PYTHON=$CLOUDSDK_PYTHON"


# ==========================================================
# 7. CHECK GOOGLE CLOUD AUTHENTICATION
# ==========================================================

echo "Checking Google Cloud authentication..."

ACTIVE_ACCOUNT="$(gcloud auth list \
    --filter="status:ACTIVE" \
    --format="value(account)")"

if [[ -z "$ACTIVE_ACCOUNT" ]]; then

    echo "ERROR: No active Google Cloud account found."
    echo "Authenticate using: gcloud auth login"

    exit 1

fi

echo "Authenticated Google Cloud account: $ACTIVE_ACCOUNT"


# ==========================================================
# 8. CHECK AVRO SCHEMA FILE
# ==========================================================

echo "Checking Avro schema file..."

if [[ ! -f "$SCHEMA_FILE" ]]; then

    echo "ERROR: Avro schema file not found."
    echo "Expected location: $SCHEMA_FILE"

    exit 1

fi

echo "Avro schema file found: $SCHEMA_FILE"


# ==========================================================
# 9. VALIDATE AVRO SCHEMA JSON SYNTAX
# ==========================================================

echo "Validating Avro schema JSON syntax..."

"$PYTHON_CMD" -c '
import json
import sys

schema_path = sys.argv[1]

with open(schema_path, "r", encoding="utf-8") as schema_file:
    schema = json.load(schema_file)

if not isinstance(schema, dict):
    raise SystemExit("ERROR: Avro schema must be a JSON object.")

if schema.get("type") != "record":
    raise SystemExit("ERROR: Expected an Avro record schema.")

if not isinstance(schema.get("name"), str) or not schema["name"].strip():
    raise SystemExit("ERROR: Avro schema is missing its record name.")

if not isinstance(schema.get("fields"), list):
    raise SystemExit("ERROR: Avro schema fields must be a list.")

if not schema["fields"]:
    raise SystemExit("ERROR: Avro schema must contain at least one field.")

for index, field in enumerate(schema["fields"]):

    if not isinstance(field, dict):
        raise SystemExit(
            f"ERROR: Avro field at index {index} must be an object."
        )

    if not isinstance(field.get("name"), str) or not field["name"].strip():
        raise SystemExit(
            f"ERROR: Avro field at index {index} has no valid name."
        )

    if "type" not in field:
        raise SystemExit(
            f"ERROR: Avro field {field['name']} is missing its type."
        )

print("Avro schema JSON syntax is valid.")
print("Avro record name:", schema["name"])
print("Number of fields:", len(schema["fields"]))
' "$SCHEMA_FILE"

echo "Avro schema validation completed."


# ==========================================================
# 10. SET AND VERIFY ACTIVE GCP PROJECT
# ==========================================================

echo "Setting active GCP project..."

gcloud config set project "$PROJECT_ID" --quiet

echo "Verifying GCP project access..."

gcloud projects describe "$PROJECT_ID" >/dev/null

echo "GCP project access verified."

CURRENT_PROJECT="$(gcloud config get-value project 2>/dev/null)"

if [[ "$CURRENT_PROJECT" != "$PROJECT_ID" ]]; then

    echo "ERROR: Active project does not match expected project."
    echo "Expected: $PROJECT_ID"
    echo "Actual: $CURRENT_PROJECT"

    exit 1

fi

echo "Active GCP project: $CURRENT_PROJECT"


# ==========================================================
# 11. ENABLE PUB/SUB API
# ==========================================================

echo "Enabling Pub/Sub API..."

gcloud services enable pubsub.googleapis.com \
    --project="$PROJECT_ID" \
    --quiet

echo "Pub/Sub API enabled."


# ==========================================================
# 12. CHECK AND CREATE PUB/SUB TOPIC
# ==========================================================

echo "Checking Pub/Sub topic..."

EXPECTED_TOPIC_PATH="projects/$PROJECT_ID/topics/$TOPIC_NAME"

EXISTING_TOPIC="$(gcloud pubsub topics list \
    --project="$PROJECT_ID" \
    --format="value(name)" |
    grep -Fx "$EXPECTED_TOPIC_PATH" || true)"

if [[ -z "$EXISTING_TOPIC" ]]; then

    echo "Pub/Sub topic does not exist."
    echo "Creating topic: $TOPIC_NAME"

    gcloud pubsub topics create "$TOPIC_NAME" \
        --project="$PROJECT_ID"

    echo "Pub/Sub topic created successfully."

else

    echo "Pub/Sub topic already exists."
    echo "Reusing existing topic: $TOPIC_NAME"

fi

# Verify that the topic is accessible.
gcloud pubsub topics describe "$TOPIC_NAME" \
    --project="$PROJECT_ID" \
    >/dev/null

echo "Pub/Sub topic verified."


# ==========================================================
# 13. CHECK AND CREATE PUB/SUB AVRO SCHEMA
# ==========================================================

echo "Checking Pub/Sub schema..."

SCHEMA_EXISTS="false"

if gcloud pubsub schemas describe "$SCHEMA_ID" \
    --project="$PROJECT_ID" \
    >/dev/null 2>&1; then

    SCHEMA_EXISTS="true"

fi

if [[ "$SCHEMA_EXISTS" == "false" ]]; then

    echo "Pub/Sub schema does not exist."
    echo "Creating Avro schema: $SCHEMA_ID"

    gcloud pubsub schemas create "$SCHEMA_ID" \
        --type="$SCHEMA_TYPE" \
        --definition-file="$SCHEMA_FILE" \
        --project="$PROJECT_ID"

    echo "Pub/Sub Avro schema created successfully."

else

    echo "Pub/Sub schema already exists."
    echo "Checking existing schema definition..."

    TEMP_SCHEMA_FILE="$(mktemp)"
    TEMP_LOCAL_SCHEMA_FILE="$(mktemp)"

    cleanup_schema_files() {
        rm -f "$TEMP_SCHEMA_FILE" "$TEMP_LOCAL_SCHEMA_FILE"
    }

    trap cleanup_schema_files EXIT

    gcloud pubsub schemas describe "$SCHEMA_ID" \
        --project="$PROJECT_ID" \
        --format="value(definition)" \
        > "$TEMP_SCHEMA_FILE"

    # Compare parsed JSON objects, not whitespace or indentation.
    "$PYTHON_CMD" -c '
import json
import sys

existing_path = sys.argv[1]
local_path = sys.argv[2]

with open(existing_path, "r", encoding="utf-8") as file:
    existing_text = file.read().strip()

with open(local_path, "r", encoding="utf-8") as file:
    local_text = file.read().strip()

if not existing_text:
    raise SystemExit(
        "ERROR: Could not retrieve the existing schema definition."
    )

existing_schema = json.loads(existing_text)
local_schema = json.loads(local_text)

if existing_schema != local_schema:
    raise SystemExit(
        "ERROR: Existing Pub/Sub schema differs from the local Avro schema. "
        "No overwrite was performed."
    )

print("Existing Pub/Sub schema matches the local Avro schema.")
' "$TEMP_SCHEMA_FILE" "$SCHEMA_FILE"

    cleanup_schema_files
    trap - EXIT

fi

# Verify that the schema is accessible.
gcloud pubsub schemas describe "$SCHEMA_ID" \
    --project="$PROJECT_ID" \
    >/dev/null

echo "Pub/Sub schema verified."


# ==========================================================
# 14. ATTACH SCHEMA TO PUB/SUB TOPIC
# ==========================================================

echo "Attaching Avro schema to Pub/Sub topic..."

gcloud pubsub topics update "$TOPIC_NAME" \
    --schema="$SCHEMA_ID" \
    --message-encoding="$MESSAGE_ENCODING" \
    --project="$PROJECT_ID"

echo "Schema successfully attached to Pub/Sub topic."


# ==========================================================
# 15. VERIFY REGISTERED AVRO SCHEMA
# ==========================================================

echo "=========================================="
echo "Verifying registered Avro schema..."
echo "=========================================="

gcloud pubsub schemas describe "$SCHEMA_ID" \
    --project="$PROJECT_ID" \
    --format=yaml


# ==========================================================
# 16. VERIFY PUB/SUB TOPIC CONFIGURATION
# ==========================================================

echo "=========================================="
echo "Verifying Pub/Sub topic configuration..."
echo "=========================================="

gcloud pubsub topics describe "$TOPIC_NAME" \
    --project="$PROJECT_ID" \
    --format=yaml


# ==========================================================
# 17. COMPLETION MESSAGE
# ==========================================================

echo "=========================================="
echo "PUB/SUB SCHEMA REGISTRY SETUP COMPLETED"
echo "=========================================="

echo "GCP Project: $PROJECT_ID"
echo "Authenticated account: $ACTIVE_ACCOUNT"
echo "Schema Name: $SCHEMA_ID"
echo "Schema Type: $SCHEMA_TYPE"
echo "Message Encoding: $MESSAGE_ENCODING"
echo "Pub/Sub Topic: $TOPIC_NAME"
echo "Avro Schema File: $SCHEMA_FILE"

echo "=========================================="
echo "Schema registration and topic configuration completed."
echo "=========================================="

# End of script.
