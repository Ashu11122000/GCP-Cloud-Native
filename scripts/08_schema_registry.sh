
#!/bin/bash

# ==========================================================
# PURPOSE:
# Configure Google Cloud Pub/Sub Schema Registry.
#
# This script:
# 1. Checks required command-line tools.
# 2. Validates the local Avro schema file.
# 3. Sets the active GCP project.
# 4. Enables the Pub/Sub API.
# 5. Creates the Pub/Sub topic if it does not exist.
# 6. Creates the Avro schema if it does not exist.
# 7. Attaches the schema to the topic.
# 8. Configures JSON message encoding.
# 9. Verifies the final configuration.
#
# IMPORTANT:
# Existing topics and schemas are reused.
# Existing schema definitions are not overwritten.
# ==========================================================


# ==========================================================
# 0. BASH CONFIGURATION AND ERROR HANDLING
# ==========================================================

set -Eeuo pipefail

# Stop the script on eligible command failures.
# Display the line number and exit code when a command fails.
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
# 1. FIND PROJECT DIRECTORY
# ==========================================================

# Locate the directory containing this script.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Locate the root directory of the project.
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Locate the local Avro schema definition.
SCHEMA_FILE="$PROJECT_ROOT/schemas/order_event.avsc"


# ==========================================================
# 4. STARTING MESSAGE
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
# 5. CHECK REQUIRED COMMAND-LINE TOOLS
# ==========================================================

echo "Checking required command-line tools..."

# Check Google Cloud CLI.
if ! command -v gcloud >/dev/null 2>&1; then
    echo "ERROR: Google Cloud CLI is not installed."
    exit 1
fi

# Check Python.
if ! command -v python >/dev/null 2>&1; then
    echo "ERROR: Python is required to validate the Avro schema."
    exit 1
fi

# Check grep.
if ! command -v grep >/dev/null 2>&1; then
    echo "ERROR: grep is required to check existing Pub/Sub topics."
    exit 1
fi

echo "Required command-line tools are available."


# ==========================================================
# 6. CHECK GOOGLE CLOUD AUTHENTICATION
# ==========================================================

echo "Checking Google Cloud authentication..."

# gcloud auth list = Display authenticated Google Cloud accounts.
#
# --filter=status:ACTIVE = Select the active account.
#
# --format=value(account) = Display only the account email.
#
# If no active account is available, stop the script.

ACTIVE_ACCOUNT="$(gcloud auth list \
    --filter=status:ACTIVE \
    --format='value(account)')"

if [[ -z "$ACTIVE_ACCOUNT" ]]; then

    echo "ERROR: No active Google Cloud account found."
    echo "Authenticate using: gcloud auth login"

    exit 1

fi

echo "Authenticated Google Cloud account: $ACTIVE_ACCOUNT"


# ==========================================================
# 7. CHECK AVRO SCHEMA FILE
# ==========================================================

echo "Checking Avro schema file..."

if [[ ! -f "$SCHEMA_FILE" ]]; then
    echo "ERROR: Avro schema file not found."
    echo "Expected location: $SCHEMA_FILE"
    exit 1
fi

echo "Avro schema file found: $SCHEMA_FILE"


# ==========================================================
# 6. VALIDATE AVRO SCHEMA JSON SYNTAX
# ==========================================================

echo "Validating Avro schema JSON syntax..."

# Avro schema definitions use JSON syntax.
# This checks the JSON structure before uploading it to Pub/Sub.

python -c '
import json
import sys

with open(sys.argv[1], "r", encoding="utf-8") as schema_file:
    schema = json.load(schema_file)

if not isinstance(schema, dict):
    raise SystemExit("ERROR: Avro schema must be a JSON object.")

if schema.get("type") != "record":
    raise SystemExit("ERROR: Expected an Avro record schema.")

if not schema.get("name"):
    raise SystemExit("ERROR: Avro schema is missing its record name.")

if not isinstance(schema.get("fields"), list):
    raise SystemExit("ERROR: Avro schema fields must be a list.")

if not schema["fields"]:
    raise SystemExit("ERROR: Avro schema must contain at least one field.")

print("Avro schema JSON syntax is valid.")
print("Avro record name:", schema["name"])
print("Number of fields:", len(schema["fields"]))
' "$SCHEMA_FILE"

echo "Avro schema validation completed."


# ==========================================================
# 7. SET AND VERIFY ACTIVE GCP PROJECT
# ==========================================================

echo "Setting active GCP project..."

gcloud config set project "$PROJECT_ID"

echo "Verifying GCP project access..."

gcloud projects describe "$PROJECT_ID" >/dev/null

echo "GCP project access verified."


# ==========================================================
# 8. CHECK AUTHENTICATED GCP ACCOUNT
# ==========================================================

echo "Checking authenticated GCP account..."

ACTIVE_ACCOUNT="$(gcloud auth list \
    --filter="status:ACTIVE" \
    --format="value(account)")"

if [[ -z "$ACTIVE_ACCOUNT" ]]; then
    echo "ERROR: No active authenticated GCP account found."
    exit 1
fi

echo "Authenticated account: $ACTIVE_ACCOUNT"


# ==========================================================
# 9. ENABLE PUB/SUB API
# ==========================================================

echo "Enabling Pub/Sub API..."

gcloud services enable pubsub.googleapis.com \
    --project="$PROJECT_ID" \
    --quiet

echo "Pub/Sub API enabled."


# ==========================================================
# 10. CHECK AND CREATE PUB/SUB TOPIC
# ==========================================================

echo "Checking Pub/Sub topic..."

# Get the full resource name of existing topics.
# grep -Fx checks for an exact matching line.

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
# 11. CHECK AND CREATE PUB/SUB AVRO SCHEMA
# ==========================================================

echo "Checking Pub/Sub schema..."

if ! gcloud pubsub schemas describe "$SCHEMA_ID" \
    --project="$PROJECT_ID" \
    >/dev/null 2>&1; then

    echo "Pub/Sub schema does not exist."
    echo "Creating Avro schema: $SCHEMA_ID"

    gcloud pubsub schemas create "$SCHEMA_ID" \
        --type="$SCHEMA_TYPE" \
        --definition-file="$SCHEMA_FILE" \
        --project="$PROJECT_ID"

    echo "Pub/Sub Avro schema created successfully."

else

    echo "Pub/Sub schema already exists."
    echo "Reusing existing schema: $SCHEMA_ID"

    echo "Existing schema will not be overwritten."

fi

# Verify that the schema is accessible.
gcloud pubsub schemas describe "$SCHEMA_ID" \
    --project="$PROJECT_ID" \
    >/dev/null

echo "Pub/Sub schema verified."


# ==========================================================
# 12. ATTACH SCHEMA TO PUB/SUB TOPIC
# ==========================================================

echo "Attaching Avro schema to Pub/Sub topic..."

# Associate the registered Avro schema with the topic.
# Configure JSON message encoding.
#
# Pub/Sub will validate published messages against
# the associated schema.

gcloud pubsub topics update "$TOPIC_NAME" \
    --schema="$SCHEMA_ID" \
    --message-encoding="$MESSAGE_ENCODING" \
    --project="$PROJECT_ID"

echo "Schema successfully attached to Pub/Sub topic."


# ==========================================================
# 13. VERIFY REGISTERED AVRO SCHEMA
# ==========================================================

echo "=========================================="
echo "Verifying registered Avro schema..."
echo "=========================================="

gcloud pubsub schemas describe "$SCHEMA_ID" \
    --project="$PROJECT_ID" \
    --format=yaml


# ==========================================================
# 14. VERIFY PUB/SUB TOPIC CONFIGURATION
# ==========================================================

echo "=========================================="
echo "Verifying Pub/Sub topic configuration..."
echo "=========================================="

gcloud pubsub topics describe "$TOPIC_NAME" \
    --project="$PROJECT_ID" \
    --format=yaml


# ==========================================================
# 15. COMPLETION MESSAGE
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
