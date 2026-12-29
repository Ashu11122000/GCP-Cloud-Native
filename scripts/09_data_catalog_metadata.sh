
#!/bin/bash

# ==========================================================
# PURPOSE:
# Configure metadata governance using Google Cloud
# Knowledge Catalog (formerly Dataplex Universal Catalog).
#
# This script:
# 1. Configures Google Cloud authentication.
# 2. Checks required command-line tools.
# 3. Checks the metadata YAML configuration file.
# 4. Validates the required business metadata fields.
# 5. Checks the existing BigQuery table.
# 6. Enables the required Google Cloud APIs.
# 7. Creates a custom metadata Aspect Type if missing.
# 8. Reads business metadata from the YAML configuration.
# 9. Generates a JSON metadata payload.
# 10. Attaches metadata to the BigQuery table entry.
# 11. Verifies the Aspect Type and catalog entry.
#
# IMPORTANT:
# - Existing Aspect Types are not automatically overwritten.
# - Existing aspects with the same key are replaced by the
#   values supplied in the metadata payload.
# - Temporary files are automatically removed on exit.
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

trap 'echo "ERROR: Catalog metadata setup failed near line $LINENO. Command: $BASH_COMMAND" >&2' ERR


# ==========================================================
# 1. FIND PROJECT DIRECTORY
# ==========================================================

# BASH_SOURCE[0] = Path of the currently executing script.
# dirname = Extract the directory containing the script.
# cd = Change directory.
# pwd = Display the absolute directory path.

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

# REGION = Region of the Google Cloud resources.

REGION="us-central1"

# DATASET_NAME = Existing BigQuery dataset.

DATASET_NAME="processed"

# TABLE_NAME = Existing BigQuery table.

TABLE_NAME="orders"

# ASPECT_TYPE_ID = Unique identifier of the custom metadata template.

ASPECT_TYPE_ID="orders-governance"

# ENTRY_GROUP_ID = System entry group used for BigQuery resources.

ENTRY_GROUP_ID="@bigquery"

# CONFIG_DIR = Location of the project's configuration folder.

CONFIG_DIR="$PROJECT_ROOT/config"

# VALUES_FILE = Existing YAML file containing business metadata.

VALUES_FILE="$CONFIG_DIR/orders_aspect_values.yaml"

# ENTRY_ID = Fully qualified BigQuery catalog entry identifier.

ENTRY_ID="bigquery.googleapis.com/projects/$PROJECT_ID/datasets/$DATASET_NAME/tables/$TABLE_NAME"

# ASPECT_TYPE_REFERENCE = Fully qualified Aspect Type reference.
#
# Format:
# PROJECT_ID.LOCATION.ASPECT_TYPE_ID

ASPECT_TYPE_REFERENCE="$PROJECT_ID.$REGION.$ASPECT_TYPE_ID"


# ==========================================================
# 4. TEMPORARY FILE CONFIGURATION
# ==========================================================

# TEMP_DIR will hold temporary metadata files.
#
# It is initialized as an empty value so the cleanup
# function can safely check it if an earlier command fails.

TEMP_DIR=""

# TEMPLATE_FILE = Temporary YAML file defining metadata structure.

TEMPLATE_FILE=""

# ASPECTS_FILE = Temporary JSON file containing metadata values.

ASPECTS_FILE=""


# ==========================================================
# 5. TEMPORARY FILE CLEANUP
# ==========================================================

# cleanup = Function to remove temporary files.
#
# mktemp -d creates a temporary directory.
# rm -rf removes the temporary directory and its contents.
#
# This function runs when the script exits.

cleanup() {

    if [[ -n "$TEMP_DIR" && -d "$TEMP_DIR" ]]; then

        rm -rf -- "$TEMP_DIR"

        echo "Temporary files cleaned up."

    fi

}

# EXIT = Run cleanup when the script finishes or exits.

trap cleanup EXIT


# ==========================================================
# 6. STARTING MESSAGE
# ==========================================================

echo "=========================================="
echo "Starting Catalog Metadata Setup"
echo "=========================================="

echo "Project Directory: $PROJECT_ROOT"
echo "GCP Project: $PROJECT_ID"
echo "Region: $REGION"
echo "Dataset: $DATASET_NAME"
echo "Table: $TABLE_NAME"
echo "Aspect Type: $ASPECT_TYPE_ID"

echo "=========================================="


# ==========================================================
# 7. CHECK REQUIRED COMMAND-LINE TOOLS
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

# Check BigQuery command-line tool.

if ! command -v bq >/dev/null 2>&1; then

    echo "ERROR: BigQuery CLI is not installed."
    exit 1

fi

# Check Python availability.

if ! command -v python >/dev/null 2>&1; then

    echo "ERROR: Python is not installed."
    exit 1

fi

# Check whether Python YAML support is installed.
#
# PyYAML is the Python library used to read YAML files.

if ! python -c "import yaml" >/dev/null 2>&1; then

    echo "ERROR: PyYAML is not installed."
    echo "Install it using: python -m pip install PyYAML"

    exit 1

fi

echo "Required command-line tools are available."


# ==========================================================
# 8. CHECK GOOGLE CLOUD AUTHENTICATION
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
    echo "Authenticate using: gcloud auth login"

    exit 1

fi

echo "Authenticated account: $ACTIVE_ACCOUNT"


# ==========================================================
# 9. CHECK METADATA CONFIGURATION FILE
# ==========================================================

echo "Checking metadata configuration file..."

# -f = Check whether a regular file exists.

if [[ ! -f "$VALUES_FILE" ]]; then

    echo "ERROR: Metadata configuration file not found."
    echo "Expected location: $VALUES_FILE"

    exit 1

fi

echo "Metadata configuration file found."


# ==========================================================
# 10. VALIDATE METADATA CONFIGURATION
# ==========================================================

echo "Validating metadata configuration..."

# Python reads the YAML file and checks required fields.
#
# yaml.safe_load() = Safely convert YAML into Python data.
#
# isinstance() = Check the data type.
#
# dict = Python dictionary.
#
# required_fields = List of required metadata field names.
#
# Missing or empty fields cause the script to stop.

python - "$VALUES_FILE" <<'PYTHON'

import sys
import yaml

file_path = sys.argv[1]

with open(file_path, "r", encoding="utf-8") as file:
    metadata = yaml.safe_load(file)

required_fields = [
    "domain",
    "data_product",
    "classification",
    "format",
    "lifecycle",
    "business_area"
]

if not isinstance(metadata, dict):
    raise SystemExit(
        "ERROR: YAML must contain a key-value mapping."
    )

missing_fields = [
    field
    for field in required_fields
    if field not in metadata or metadata[field] is None
]

if missing_fields:
    raise SystemExit(
        "ERROR: Missing metadata fields: "
        + ", ".join(missing_fields)
    )

for field in required_fields:

    if not isinstance(metadata[field], str) or not metadata[field].strip():

        raise SystemExit(
            f"ERROR: Metadata field '{field}' must contain non-empty text."
        )

print("Metadata configuration is valid.")
print("Required metadata fields found:", len(required_fields))

PYTHON

echo "Metadata validation completed."


# ==========================================================
# 11. SET ACTIVE GCP PROJECT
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
# 12. ENABLE DATAPLEX AND BIGQUERY APIS
# ==========================================================

echo "Enabling required APIs..."

# dataplex.googleapis.com = Knowledge Catalog / Dataplex API.
#
# bigquery.googleapis.com = BigQuery API.
#
# services enable = Enable Google Cloud APIs.
#
# --project = Specify the GCP project.
#
# --quiet = Avoid interactive confirmation prompts.

gcloud services enable \
    dataplex.googleapis.com \
    bigquery.googleapis.com \
    --project="$PROJECT_ID" \
    --quiet

echo "Required APIs enabled."


# ==========================================================
# 13. CHECK EXISTING BIGQUERY TABLE
# ==========================================================

echo "Checking BigQuery table..."

# bq show = Display information about a BigQuery resource.
#
# PROJECT_ID:DATASET.TABLE
# = Fully qualified BigQuery table identifier.

if ! bq show \
    "$PROJECT_ID:$DATASET_NAME.$TABLE_NAME" \
    > /dev/null 2>&1; then

    echo "ERROR: BigQuery table does not exist."

    echo "Expected table:"
    echo "$PROJECT_ID.$DATASET_NAME.$TABLE_NAME"

    exit 1

fi

echo "BigQuery table exists."


# ==========================================================
# 14. CREATE TEMPORARY DIRECTORY
# ==========================================================

echo "Preparing temporary metadata files..."

# mktemp -d = Create a unique temporary directory.
#
# TEMPLATE_FILE = Temporary YAML metadata template.
#
# ASPECTS_FILE = Temporary JSON metadata payload.

TEMP_DIR="$(mktemp -d)"

TEMPLATE_FILE="$TEMP_DIR/orders_aspect_template.yaml"

ASPECTS_FILE="$TEMP_DIR/orders_aspect_payload.json"

echo "Temporary directory created."


# ==========================================================
# 15. GENERATE CUSTOM ASPECT TYPE TEMPLATE
# ==========================================================

echo "Generating metadata Aspect Type template..."

# cat = Write text into a file.
#
# > = Redirect output into a file.
#
# This template defines the structure of business metadata.
#
# type: record = Metadata contains multiple fields.
#
# recordFields = List of fields inside the metadata record.
#
# index = Unique field position.
#
# name = Field identifier.
#
# type: string = Field value must be text.
#
# annotations = Human-readable field information.
#
# displayName = Friendly field name.
#
# description = Explain the purpose of the field.

cat > "$TEMPLATE_FILE" <<'YAML'
name: OrdersGovernance
type: record
recordFields:

  - index: 1
    name: domain
    type: string
    annotations:
      displayName: Business Domain
      description: Business domain associated with the data.

  - index: 2
    name: data_product
    type: string
    annotations:
      displayName: Data Product
      description: Name of the governed data product.

  - index: 3
    name: classification
    type: string
    annotations:
      displayName: Data Classification
      description: Business sensitivity classification of the data.

  - index: 4
    name: format
    type: string
    annotations:
      displayName: Data Format
      description: Source data formats used by the data product.

  - index: 5
    name: lifecycle
    type: string
    annotations:
      displayName: Data Lifecycle
      description: Current lifecycle stage of the data.

  - index: 6
    name: business_area
    type: string
    annotations:
      displayName: Business Area
      description: Business function responsible for using the data.
YAML

echo "Metadata template generated."


# ==========================================================
# 16. CHECK EXISTING CUSTOM ASPECT TYPE
# ==========================================================

echo "Checking custom Aspect Type..."

# aspect-types describe = Check whether an Aspect Type exists.
#
# --location = Region of the Aspect Type.
#
# --project = GCP project.
#
# If it does not exist, create it.

if ! gcloud dataplex aspect-types describe "$ASPECT_TYPE_ID" \
    --location="$REGION" \
    --project="$PROJECT_ID" \
    > /dev/null 2>&1; then

    echo "Custom Aspect Type does not exist."
    echo "Creating custom Aspect Type..."

    # aspect-types create = Create a metadata template.
    #
    # --location = Region where it will be created.
    #
    # --display-name = Human-readable name.
    #
    # --description = Purpose of the metadata template.
    #
    # --metadata-template-file-name = YAML file defining metadata fields.

    gcloud dataplex aspect-types create "$ASPECT_TYPE_ID" \
        --location="$REGION" \
        --display-name="Orders Governance Metadata" \
        --description="Business and governance metadata for the Orders data product" \
        --metadata-template-file-name="$TEMPLATE_FILE" \
        --project="$PROJECT_ID"

    echo "Custom Aspect Type created."

else

    echo "Custom Aspect Type already exists."

    echo "Existing template will be reused."
    echo "It will not be automatically overwritten."

fi


# ==========================================================
# 17. GENERATE ASPECT VALUES JSON
# ==========================================================

echo "Preparing metadata values..."

# Python reads the existing YAML configuration.
#
# json.dump() = Convert Python dictionary into JSON.
#
# The JSON payload uses this structure:
#
# {
#   "PROJECT_ID.LOCATION.ASPECT_TYPE_ID": {
#       "data": {
#           "domain": "...",
#           "data_product": "...",
#           ...
#       }
#   }
# }
#
# The field names must match the Aspect Type template.

python - \
    "$VALUES_FILE" \
    "$ASPECTS_FILE" \
    "$PROJECT_ID" \
    "$REGION" \
    "$ASPECT_TYPE_ID" <<'PYTHON'

import json
import sys
import yaml

values_file = sys.argv[1]
output_file = sys.argv[2]

project_id = sys.argv[3]
location = sys.argv[4]
aspect_type_id = sys.argv[5]

with open(values_file, "r", encoding="utf-8") as file:
    metadata = yaml.safe_load(file)

required_fields = [
    "domain",
    "data_product",
    "classification",
    "format",
    "lifecycle",
    "business_area"
]

# Keep only the fields defined in the Aspect Type.

metadata = {
    field: metadata[field]
    for field in required_fields
}

# Construct the custom Aspect Type reference.

aspect_reference = (
    f"{project_id}.{location}.{aspect_type_id}"
)

# Build the aspect payload.

payload = {
    aspect_reference: {
        "data": metadata
    }
}

# Write the JSON payload into a temporary file.

with open(output_file, "w", encoding="utf-8") as file:
    json.dump(payload, file, indent=2)

print("Metadata JSON payload generated.")
print("Aspect Type:", aspect_reference)
print("Metadata fields:", len(metadata))

PYTHON

echo "Metadata values prepared."


# ==========================================================
# 18. ATTACH METADATA TO BIGQUERY CATALOG ENTRY
# ==========================================================

echo "Attaching metadata to BigQuery catalog entry..."

# BigQuery resources have catalog entries managed by Google Cloud.
#
# ENTRY_ID = Fully qualified BigQuery table entry ID.
#
# Format:
# bigquery.googleapis.com/projects/PROJECT_ID/
# datasets/DATASET_ID/tables/TABLE_ID
#
# gcloud dataplex entries update-aspects
# = Add or update metadata aspects on an existing catalog entry.
#
# --location = Catalog entry location.
#
# --entry-group=@bigquery
# = Use the system-managed BigQuery entry group.
#
# --aspects = JSON file containing metadata values.
#
# IMPORTANT:
# The values for this Aspect Type are replaced by the payload
# when the same aspect already exists.

gcloud dataplex entries update-aspects "$ENTRY_ID" \
    --location="$REGION" \
    --entry-group="$ENTRY_GROUP_ID" \
    --project="$PROJECT_ID" \
    --aspects="$ASPECTS_FILE"

echo "Business metadata attached successfully."


# ==========================================================
# 19. VERIFY CUSTOM ASPECT TYPE
# ==========================================================

echo "=========================================="
echo "Verifying custom Aspect Type..."
echo "=========================================="

# aspect-types describe = Display the Aspect Type definition.
#
# --format=yaml = Display readable YAML output.

gcloud dataplex aspect-types describe "$ASPECT_TYPE_ID" \
    --location="$REGION" \
    --project="$PROJECT_ID" \
    --format=yaml


# ==========================================================
# 20. VERIFY BIGQUERY CATALOG ENTRY
# ==========================================================

echo "=========================================="
echo "Verifying BigQuery catalog entry..."
echo "=========================================="

# entries describe = Retrieve the catalog entry and its metadata.
#
# --view=FULL = Request complete entry information,
# including attached aspects.
#
# --entry-group = Identify the BigQuery system entry group.
#
# --location = Catalog location.
#
# --project = GCP project.

gcloud dataplex entries describe "$ENTRY_ID" \
    --location="$REGION" \
    --entry-group="$ENTRY_GROUP_ID" \
    --project="$PROJECT_ID" \
    --view=FULL \
    --format=yaml


# ==========================================================
# 21. COMPLETION MESSAGE
# ==========================================================

echo "=========================================="
echo "CATALOG METADATA SETUP COMPLETED"
echo "=========================================="

echo "GCP Project:"
echo "$PROJECT_ID"

echo "BigQuery Table:"
echo "$PROJECT_ID.$DATASET_NAME.$TABLE_NAME"

echo "Aspect Type:"
echo "$ASPECT_TYPE_ID"

echo "Metadata Configuration:"
echo "$VALUES_FILE"

echo "Catalog Entry:"
echo "$ENTRY_ID"

echo "=========================================="
echo "Metadata registration and verification completed."
echo "=========================================="

# End of script.