
#!/bin/bash

# ==========================================================
# PURPOSE:
# Configure Google Cloud Pub/Sub Schema Registry.
#
# This script:
# 1. Enables Pub/Sub API.
# 2. Checks the existing Avro schema file.
# 3. Checks the existing Pub/Sub topic.
# 4. Creates an Avro schema in Pub/Sub.
# 5. Attaches the schema to the Pub/Sub topic.
# 6. Configures JSON message encoding.
# 7. Verifies the schema and topic configuration.
# ==========================================================


# ==========================================================
# 0. BASH CONFIGURATION AND ERROR HANDLING
# ==========================================================

#!/bin/bash
# #! = Shebang symbol.
# /bin/bash = Location of Bash interpreter.
# Purpose: Execute this script using Bash.

set -e
# set = Configure Bash execution behavior.
# -e = Stop the script when an eligible command fails.

trap 'echo "ERROR: Schema Registry setup failed near line $LINENO. Check the command above."' ERR
# trap = Register an action for an event.
# echo = Display a message.
# $LINENO = Line number where the error occurred.
# ERR = Error event.
# Purpose: Display an error message when an eligible command fails.


# ==========================================================
# 1. GCP PROJECT CONFIGURATION
# ==========================================================

# PROJECT_ID = Your Google Cloud project ID.
PROJECT_ID="bigquery-practice-lab"

# TOPIC_NAME = Existing Pub/Sub topic.
TOPIC_NAME="orders-stream-topic"

# SCHEMA_ID = Name of the Pub/Sub Avro schema.
SCHEMA_ID="orders-event-schema"

# SCHEMA_TYPE = Schema format.
# AVRO = Apache Avro data serialization format.
SCHEMA_TYPE="AVRO"

# MESSAGE_ENCODING = Encoding used by published messages.
# JSON = Messages are published as JSON.
MESSAGE_ENCODING="JSON"


# ==========================================================
# 2. FIND PROJECT DIRECTORY AND SCHEMA FILE
# ==========================================================

# BASH_SOURCE[0] = Path of the currently executing script.
# dirname = Extract the directory containing the script.
# cd = Change directory.
# pwd = Display the absolute current directory.
#
# SCRIPT_DIR = Absolute path of the scripts directory.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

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

PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# SCHEMA_FILE = Absolute path to the Avro schema file.
SCHEMA_FILE="$PROJECT_ROOT/schemas/order_event.avsc"


# ==========================================================
# 3. STARTING MESSAGE
# ==========================================================

echo "=========================================="
echo "Starting Pub/Sub Schema Registry Setup"
echo "=========================================="

echo "GCP Project: $PROJECT_ID"
echo "Pub/Sub Topic: $TOPIC_NAME"
echo "Schema ID: $SCHEMA_ID"
echo "Schema Type: $SCHEMA_TYPE"
echo "Message Encoding: $MESSAGE_ENCODING"


# ==========================================================
# 4. CHECK REQUIRED COMMAND-LINE TOOLS
# ==========================================================

echo "Checking required command-line tools..."

# command -v = Check whether a command exists.
# ! = Reverse the result.
# >/dev/null = Hide normal output.
# 2>&1 = Hide error output too.

if ! command -v gcloud >/dev/null 2>&1; then

    echo "ERROR: Google Cloud CLI is not installed."
    exit 1

fi

# Check whether the Avro schema file can be validated as JSON.
if ! command -v python >/dev/null 2>&1; then

    echo "ERROR: Python is required to validate the Avro schema file."
    exit 1

fi

echo "Required command-line tools are available."


# ==========================================================
# 5. CHECK AVRO SCHEMA FILE
# ==========================================================

echo "Checking Avro schema file..."

# -f = Check whether the specified path is a regular file.
# "$SCHEMA_FILE" = Absolute path of order_event.avsc.

if [ ! -f "$SCHEMA_FILE" ]; then

    echo "ERROR: Avro schema file not found."
    echo "Expected location: $SCHEMA_FILE"

    exit 1

fi

echo "Avro schema file found."


# ==========================================================
# 6. VALIDATE AVRO SCHEMA FILE FORMAT
# ==========================================================

echo "Validating Avro schema JSON syntax..."

# Avro schema definitions use JSON syntax.
#
# python -c = Execute Python code directly.
# json = Python JSON module.
# load = Read and parse JSON data.
# open = Open the schema file.
#
# This checks JSON syntax only.
# Pub/Sub performs its own Avro schema validation when creating it.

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

print("Avro schema JSON syntax is valid.")
print("Avro record name:", schema["name"])
print("Number of fields:", len(schema["fields"]))
' "$SCHEMA_FILE"


# ==========================================================
# 7. SET ACTIVE GCP PROJECT
# ==========================================================

echo "Setting active GCP project..."

# gcloud = Google Cloud command-line tool.
# config = Access configuration settings.
# set = Set a configuration value.
# project = Select active GCP project.
# "$PROJECT_ID" = Project ID stored in the variable.

gcloud config set project "$PROJECT_ID"


# ==========================================================
# 8. ENABLE PUB/SUB API
# ==========================================================

echo "Enabling Pub/Sub API..."

# services enable = Enable a Google Cloud API.
# pubsub.googleapis.com = Google Cloud Pub/Sub API.
# --project = Specify the GCP project.

gcloud services enable pubsub.googleapis.com \
    --project="$PROJECT_ID"

echo "Pub/Sub API enabled."


# ==========================================================
# 9. CHECK EXISTING PUB/SUB TOPIC
# ==========================================================

echo "Checking Pub/Sub topic..."

# topics describe = Check whether a topic exists.
# "$TOPIC_NAME" = Existing streaming topic.
# --project = Specify the GCP project.
# >/dev/null = Hide normal output.
# 2>&1 = Hide error output.

if ! gcloud pubsub topics describe "$TOPIC_NAME" \
    --project="$PROJECT_ID" \
    > /dev/null 2>&1; then

    echo "ERROR: Pub/Sub topic does not exist."
    echo "Expected topic: $TOPIC_NAME"

    echo "Create the topic before running this script."

    exit 1

fi

echo "Pub/Sub topic exists."


# ==========================================================
# 10. CHECK EXISTING PUB/SUB SCHEMA
# ==========================================================

echo "Checking Pub/Sub schema..."

# schemas describe = Check whether a schema exists.
# "$SCHEMA_ID" = Schema name to check.
# --project = GCP project.
#
# If the schema does not exist, create it.

if ! gcloud pubsub schemas describe "$SCHEMA_ID" \
    --project="$PROJECT_ID" \
    > /dev/null 2>&1; then

    echo "Creating Pub/Sub Avro schema..."

    # schemas create = Create a new Pub/Sub schema.
    # "$SCHEMA_ID" = Name of the schema.
    # --type=AVRO = Specify Apache Avro schema format.
    # --definition-file = Read the schema definition from a file.
    # "$SCHEMA_FILE" = Path to order_event.avsc.
    # --project = GCP project.
    #
    # Pub/Sub stores this schema centrally.
    # It does not create another local schema file.

    gcloud pubsub schemas create "$SCHEMA_ID" \
        --type="$SCHEMA_TYPE" \
        --definition-file="$SCHEMA_FILE" \
        --project="$PROJECT_ID"

    echo "Pub/Sub Avro schema created."

else

    echo "Pub/Sub schema already exists."

    # IMPORTANT:
    # This script does not automatically replace an existing schema.
    # Review existing schema revisions before making changes.

fi


# ==========================================================
# 11. ATTACH SCHEMA TO PUB/SUB TOPIC
# ==========================================================

echo "Attaching Avro schema to Pub/Sub topic..."

# topics update = Update an existing Pub/Sub topic.
#
# "$TOPIC_NAME" = Existing streaming topic.
#
# --schema = Associate the topic with the registered schema.
#
# --message-encoding=JSON
# = Tell Pub/Sub that incoming messages use JSON encoding.
#
# --project = GCP project.
#
# After this configuration, Pub/Sub validates published
# messages against the associated schema.

gcloud pubsub topics update "$TOPIC_NAME" \
    --schema="$SCHEMA_ID" \
    --message-encoding="$MESSAGE_ENCODING" \
    --project="$PROJECT_ID"

echo "Schema successfully attached to Pub/Sub topic."


# ==========================================================
# 12. VERIFY PUB/SUB SCHEMA
# ==========================================================

echo "=========================================="
echo "Verifying registered Avro schema..."
echo "=========================================="

# schemas describe = Display registered schema details.
# --format=yaml = Display details in readable YAML format.

gcloud pubsub schemas describe "$SCHEMA_ID" \
    --project="$PROJECT_ID" \
    --format=yaml


# ==========================================================
# 13. VERIFY PUB/SUB TOPIC CONFIGURATION
# ==========================================================

echo "=========================================="
echo "Verifying Pub/Sub topic configuration..."
echo "=========================================="

# topics describe = Display topic details.
# --format=yaml = Display the topic configuration.
#
# Check the schemaSettings section.
# It should show the associated schema and JSON encoding.

gcloud pubsub topics describe "$TOPIC_NAME" \
    --project="$PROJECT_ID" \
    --format=yaml


# ==========================================================
# 14. CLEANUP COMPLETION MESSAGE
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
