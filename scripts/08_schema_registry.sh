
#!/bin/bash

# ==========================================================
# PURPOSE:
# Configure Google Cloud Pub/Sub Schema Registry.
#
# This script:
# 1. Configures Google Cloud authentication.
# 2. Checks required command-line tools.
# 3. Checks and validates the local Avro schema file.
# 4. Sets the active GCP project.
# 5. Enables the Pub/Sub API.
# 6. Checks whether the Pub/Sub topic exists.
# 7. Creates the Avro schema if it does not exist.
# 8. Attaches the schema to the Pub/Sub topic.
# 9. Configures JSON message encoding.
# 10. Verifies the schema and topic configuration.
#
# IMPORTANT:
# This script does not delete or automatically replace
# an existing Pub/Sub schema.
# ==========================================================


# ==========================================================
# 0. BASH CONFIGURATION AND ERROR HANDLING
# ==========================================================

# set -E = Allow ERR traps to be inherited by functions,
#          command substitutions, and subshell environments.
#
# set -e = Stop the script when an eligible command fails.
#
# set -u = Treat the use of an unset variable as an error.
#
# set -o pipefail = A pipeline fails if any command in it fails.

set -Eeuo pipefail

# trap = Register an action when an error occurs.
#
# $LINENO = Line number where the error occurred.
# $BASH_COMMAND = Command that was executing when the error occurred.
# ERR = Error event.
#
# Purpose:
# Display useful information when a command fails.

trap 'echo "ERROR: Schema Registry setup failed near line $LINENO. Command: $BASH_COMMAND" >&2' ERR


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
#
# Expected project structure:
#
# GCP-Cloud-Native/
# |
# |-- schemas/
# |   |-- order_event.avsc
# |
# |-- scripts/
#     |-- 08_schema_registry.sh

PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"

# Change the current working directory to the project root.

cd "$PROJECT_ROOT"


# ==========================================================
# 2. WINDOWS / WSL GOOGLE CLOUD AUTHENTICATION
# ==========================================================

# When this script runs through Git Bash or WSL on Windows,
# it may need to reuse the Google Cloud configuration created
# by the Windows Google Cloud CLI.
#
# WINDOWS_GCLOUD_CONFIG = Windows Google Cloud configuration
# directory represented using the WSL filesystem path.

WINDOWS_GCLOUD_CONFIG="/mnt/c/Users/Ashish/AppData/Roaming/gcloud"

# -d = Check whether the specified directory exists.
#
# If it exists, use it as the Google Cloud configuration folder.

if [[ -d "$WINDOWS_GCLOUD_CONFIG" ]]; then

    export CLOUDSDK_CONFIG="$WINDOWS_GCLOUD_CONFIG"

fi


# ==========================================================
# 3. GCP PROJECT CONFIGURATION
# ==========================================================

# PROJECT_ID = Google Cloud project ID.

PROJECT_ID="bigquery-practice-lab"

# TOPIC_NAME = Existing Pub/Sub streaming topic.

TOPIC_NAME="orders-stream-topic"

# SCHEMA_ID = Name of the Pub/Sub Avro schema.

SCHEMA_ID="orders-event-schema"

# SCHEMA_TYPE = Schema format.

SCHEMA_TYPE="AVRO"

# MESSAGE_ENCODING = Encoding used by published messages.
#
# JSON = Messages are published as JSON.

MESSAGE_ENCODING="JSON"

# SCHEMA_FILE = Local Avro schema file.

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

# command -v = Check whether a command exists.
#
# ! = Reverse the result.
#
# >/dev/null = Hide normal output.
#
# 2>&1 = Redirect error output to the same destination.
#
# If gcloud is unavailable, stop the script.

if ! command -v gcloud >/dev/null 2>&1; then

    echo "ERROR: Google Cloud CLI is not installed."
    exit 1

fi

# Python is required to validate the Avro JSON file.

if ! command -v python >/dev/null 2>&1; then

    echo "ERROR: Python is required to validate the Avro schema."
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

# -f = Check whether the specified path is a regular file.

if [[ ! -f "$SCHEMA_FILE" ]]; then

    echo "ERROR: Avro schema file not found."
    echo "Expected location: $SCHEMA_FILE"

    exit 1

fi

echo "Avro schema file found: $SCHEMA_FILE"


# ==========================================================
# 8. VALIDATE AVRO SCHEMA FILE FORMAT
# ==========================================================

echo "Validating Avro schema JSON syntax..."

# Avro schema definitions use JSON syntax.
#
# python -c = Execute Python code directly.
#
# json = Python JSON module.
#
# json.load() = Read and parse JSON data from a file.
#
# sys.argv[1] = First argument passed to the Python command.
#
# IMPORTANT:
# This validates JSON syntax and basic Avro record structure.
# Pub/Sub performs its own schema validation during creation.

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

for index, field in enumerate(schema["fields"]):

    if not isinstance(field, dict):
        raise SystemExit(
            f"ERROR: Field at position {index} must be a JSON object."
        )

    if not field.get("name"):
        raise SystemExit(
            f"ERROR: Field at position {index} is missing its name."
        )

    if "type" not in field:
        raise SystemExit(
            f"ERROR: Field {field.get(chr(110)+chr(97)+chr(109)+chr(101))} is missing its type."
        )

print("Avro schema JSON syntax is valid.")
print("Avro record name:", schema["name"])
print("Number of fields:", len(schema["fields"]))
' "$SCHEMA_FILE"

echo "Avro schema validation completed."


# ==========================================================
# 9. SET ACTIVE GCP PROJECT
# ==========================================================

echo "Setting active GCP project..."

# gcloud config set project = Set the active Google Cloud project.
#
# --quiet = Avoid interactive confirmation prompts.

gcloud config set project "$PROJECT_ID" --quiet

# Verify the active project.

ACTIVE_PROJECT="$(gcloud config get-value project 2>/dev/null)"

if [[ "$ACTIVE_PROJECT" != "$PROJECT_ID" ]]; then

    echo "ERROR: Active GCP project does not match the expected project."
    echo "Expected: $PROJECT_ID"
    echo "Actual: $ACTIVE_PROJECT"

    exit 1

fi

echo "Active GCP project verified: $ACTIVE_PROJECT"


# ==========================================================
# 10. ENABLE PUB/SUB API
# ==========================================================

echo "Enabling Pub/Sub API..."

# services enable = Enable a Google Cloud API.
#
# pubsub.googleapis.com = Google Cloud Pub/Sub API.
#
# --project = Specify the GCP project.
#
# --quiet = Avoid interactive confirmation prompts.

gcloud services enable pubsub.googleapis.com \
    --project="$PROJECT_ID" \
    --quiet

echo "Pub/Sub API enabled."


# ==========================================================
# 11. CHECK EXISTING PUB/SUB TOPIC
# ==========================================================

echo "Checking Pub/Sub topic..."

# topics describe = Check whether a Pub/Sub topic exists.
#
# If the topic does not exist, stop the script.
#
# This script expects the topic to be created by the
# streaming deployment script before this script runs.

if ! gcloud pubsub topics describe "$TOPIC_NAME" \
    --project="$PROJECT_ID" \
    > /dev/null 2>&1; then

    echo "ERROR: Pub/Sub topic does not exist."
    echo "Expected topic: $TOPIC_NAME"
    echo "Create the topic before running this script."

    exit 1

fi

echo "Pub/Sub topic exists: $TOPIC_NAME"


# ==========================================================
# 12. CHECK EXISTING PUB/SUB SCHEMA
# ==========================================================

echo "Checking Pub/Sub schema..."

# schemas describe = Check whether a Pub/Sub schema exists.
#
# If the schema does not exist, create it.
#
# If it already exists, do not automatically replace it.

if ! gcloud pubsub schemas describe "$SCHEMA_ID" \
    --project="$PROJECT_ID" \
    > /dev/null 2>&1; then

    echo "Pub/Sub schema does not exist."
    echo "Creating Pub/Sub Avro schema..."

    # schemas create = Create a new Pub/Sub schema.
    #
    # --type=AVRO = Specify Apache Avro schema format.
    #
    # --definition-file = Read the schema definition from a file.
    #
    # Pub/Sub stores the schema centrally.
    # It does not create another local schema file.

    gcloud pubsub schemas create "$SCHEMA_ID" \
        --type="$SCHEMA_TYPE" \
        --definition-file="$SCHEMA_FILE" \
        --project="$PROJECT_ID"

    echo "Pub/Sub Avro schema created."

else

    echo "Pub/Sub schema already exists: $SCHEMA_ID"

    echo "IMPORTANT:"
    echo "The existing schema will not be automatically replaced."
    echo "Review its definition and revisions if it differs from the local file."

fi


# ==========================================================
# 13. ATTACH SCHEMA TO PUB/SUB TOPIC
# ==========================================================

echo "Attaching Avro schema to Pub/Sub topic..."

# topics update = Update an existing Pub/Sub topic.
#
# --schema = Associate the topic with the registered schema.
#
# --message-encoding=JSON
# = Tell Pub/Sub that incoming messages use JSON encoding.
#
# After this configuration, Pub/Sub validates published
# messages against the associated schema.

gcloud pubsub topics update "$TOPIC_NAME" \
    --schema="$SCHEMA_ID" \
    --message-encoding="$MESSAGE_ENCODING" \
    --project="$PROJECT_ID"

echo "Schema successfully attached to Pub/Sub topic."


# ==========================================================
# 14. VERIFY REGISTERED PUB/SUB SCHEMA
# ==========================================================

echo "=========================================="
echo "Verifying registered Avro schema..."
echo "=========================================="

# schemas describe = Display registered schema details.
#
# --format=yaml = Display details in readable YAML format.

gcloud pubsub schemas describe "$SCHEMA_ID" \
    --project="$PROJECT_ID" \
    --format=yaml


# ==========================================================
# 15. VERIFY PUB/SUB TOPIC CONFIGURATION
# ==========================================================

echo "=========================================="
echo "Verifying Pub/Sub topic configuration..."
echo "=========================================="

# topics describe = Display topic details.
#
# --format=yaml = Display the topic configuration.
#
# Check the schemaSettings section.
#
# It should show:
# - The associated Avro schema.
# - JSON message encoding.

gcloud pubsub topics describe "$TOPIC_NAME" \
    --project="$PROJECT_ID" \
    --format=yaml


# ==========================================================
# 16. COMPLETION MESSAGE
# ==========================================================

echo "=========================================="
echo "PUB/SUB SCHEMA REGISTRY SETUP COMPLETED"
echo "=========================================="

echo "GCP Project: $PROJECT_ID"

echo "Schema Name:"
echo "$SCHEMA_ID"

echo "Schema Type:"
echo "$SCHEMA_TYPE"

echo "Message Encoding:"
echo "$MESSAGE_ENCODING"

echo "Pub/Sub Topic:"
echo "$TOPIC_NAME"

echo "Avro Schema File:"
echo "$SCHEMA_FILE"

echo "=========================================="
echo "Schema registration and topic configuration completed."
echo "=========================================="

# End of script.
