
#!/bin/bash

# ==========================================================
# PURPOSE:
# Configure metadata governance using Google Cloud
# Knowledge Catalog (formerly Dataplex Universal Catalog).
#
# This script:
# 1. Enables the required APIs.
# 2. Checks the existing BigQuery table.
# 3. Creates a custom metadata Aspect Type.
# 4. Reads business metadata from YAML configuration.
# 5. Attaches metadata to the BigQuery table entry.
# 6. Verifies the metadata configuration.
# ==========================================================


# ==========================================================
# 0. BASH CONFIGURATION AND ERROR HANDLING
# ==========================================================

#!/bin/bash
# #! = Shebang symbol.
# /bin/bash = Bash interpreter.

set -e
# set = Configure Bash execution.
# -e = Stop when an eligible command fails.

trap 'echo "ERROR: Catalog metadata setup failed near line $LINENO. Check the command above."' ERR
# trap = Register an error-handling action.
# echo = Display an error message.
# $LINENO = Line number where the error occurred.
# ERR = Error event.


# ==========================================================
# 1. GCP PROJECT CONFIGURATION
# ==========================================================

# PROJECT_ID = Your Google Cloud project ID.
PROJECT_ID="bigquery-practice-lab"

# REGION = Region of your GCP resources.
REGION="us-central1"

# DATASET_NAME = Existing BigQuery dataset.
DATASET_NAME="processed"

# TABLE_NAME = Existing BigQuery table.
TABLE_NAME="orders"

# ASPECT_TYPE_ID = Unique identifier of the custom metadata template.
ASPECT_TYPE_ID="orders-governance"

# ENTRY_GROUP_ID = System entry group used for BigQuery resources.
ENTRY_GROUP_ID="@bigquery"


# ==========================================================
# 2. PROJECT DIRECTORY CONFIGURATION
# ==========================================================

# BASH_SOURCE[0] = Path of the currently running script.
# dirname = Extract the directory containing the script.
# cd = Change directory.
# pwd = Return the absolute directory path.
#
# SCRIPT_DIR = Absolute path of the scripts directory.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# PROJECT_ROOT = Parent directory of the scripts folder.
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# CONFIG_DIR = Location of the project's configuration folder.
CONFIG_DIR="$PROJECT_ROOT/config"

# VALUES_FILE = Existing YAML file containing metadata values.
VALUES_FILE="$CONFIG_DIR/orders_aspect_values.yaml"

# TEMP_DIR = Temporary directory for generated metadata files.
TEMP_DIR="$(mktemp -d)"

# TEMPLATE_FILE = Temporary YAML file defining the metadata structure.
TEMPLATE_FILE="$TEMP_DIR/orders_aspect_template.yaml"

# ASPECTS_FILE = Temporary JSON file containing metadata values.
ASPECTS_FILE="$TEMP_DIR/orders_aspect_payload.json"


# ==========================================================
# 3. STARTING MESSAGE
# ==========================================================

echo "=========================================="
echo "Starting Catalog Metadata Setup"
echo "=========================================="

echo "Project: $PROJECT_ID"
echo "Region: $REGION"
echo "Dataset: $DATASET_NAME"
echo "Table: $TABLE_NAME"
echo "Aspect Type: $ASPECT_TYPE_ID"


# ==========================================================
# 4. CHECK REQUIRED COMMAND-LINE TOOLS
# ==========================================================

echo "Checking required command-line tools..."

# command -v = Check whether a command exists.
# ! = Reverse the result.
# >/dev/null = Hide normal output.
# 2>&1 = Hide error output.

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
# import yaml = Load the PyYAML module.
# PyYAML = Python library used to read YAML files.

if ! python -c "import yaml" >/dev/null 2>&1; then

    echo "ERROR: PyYAML is not installed."
    echo "Install it using: python -m pip install PyYAML"
    exit 1

fi

echo "Required tools are available."


# ==========================================================
# 5. CHECK METADATA CONFIGURATION FILE
# ==========================================================

echo "Checking metadata configuration file..."

# -f = Check whether a regular file exists.
# "$VALUES_FILE" = Path of orders_aspect_values.yaml.

if [ ! -f "$VALUES_FILE" ]; then

    echo "ERROR: Metadata configuration file not found."
    echo "$VALUES_FILE"

    exit 1

fi

echo "Metadata configuration file found."


# ==========================================================
# 6. CHECK REQUIRED METADATA FIELDS
# ==========================================================

echo "Validating metadata configuration..."

# Python reads the YAML file and checks the required fields.
#
# safe_load = Safely convert YAML into Python data.
# isinstance = Check the data type.
# dict = Python dictionary.
# required_fields = List of required metadata field names.
#
# Missing fields cause the script to stop.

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
    raise SystemExit("ERROR: YAML must contain a key-value mapping.")

missing_fields = [
    field for field in required_fields
    if field not in metadata or metadata[field] is None
]

if missing_fields:
    raise SystemExit(
        "ERROR: Missing metadata fields: " + ", ".join(missing_fields)
    )

for field in required_fields:
    if not isinstance(metadata[field], str) or not metadata[field].strip():
        raise SystemExit(
            f"ERROR: Metadata field '{field}' must contain non-empty text."
        )

print("Metadata configuration is valid.")
print("Required metadata fields found:", len(required_fields))
PYTHON


# ==========================================================
# 7. SET ACTIVE GCP PROJECT
# ==========================================================

echo "Setting active GCP project..."

# gcloud = Google Cloud CLI.
# config = Access configuration settings.
# set = Set a configuration value.
# project = Select active project.

gcloud config set project "$PROJECT_ID"


# ==========================================================
# 8. ENABLE DATAPLEX AND BIGQUERY APIS
# ==========================================================

echo "Enabling required APIs..."

# dataplex.googleapis.com = Knowledge Catalog and Dataplex API.
# bigquery.googleapis.com = BigQuery API.
#
# --project = Specify the GCP project.

gcloud services enable \
    dataplex.googleapis.com \
    bigquery.googleapis.com \
    --project="$PROJECT_ID"

echo "Required APIs enabled."


# ==========================================================
# 9. CHECK EXISTING BIGQUERY TABLE
# ==========================================================

echo "Checking BigQuery table..."

# bq show = Display information about an existing BigQuery resource.
#
# PROJECT_ID:DATASET.TABLE
# = Fully qualified BigQuery resource identifier.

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
# 10. GENERATE CUSTOM ASPECT TYPE TEMPLATE
# ==========================================================

echo "Generating metadata Aspect Type template..."

# cat = Display or write file contents.
# > = Redirect output into a file.
# "$TEMPLATE_FILE" = Temporary YAML template location.
#
# This template defines the structure of business metadata.
#
# type: record = Metadata contains multiple fields.
# recordFields = List of fields inside the metadata record.
# index = Unique field position.
# name = Field identifier.
# type: string = Field value must be text.
# annotations = Human-readable field information.
# displayName = Friendly field name.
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
# 11. CREATE CUSTOM ASPECT TYPE
# ==========================================================

echo "Checking custom Aspect Type..."

# aspect-types describe = Check whether an Aspect Type exists.
# "$ASPECT_TYPE_ID" = Custom metadata template identifier.
# --location = Region of the Aspect Type.
# --project = GCP project.
# >/dev/null 2>&1 = Hide normal and error output.

if ! gcloud dataplex aspect-types describe "$ASPECT_TYPE_ID" \
    --location="$REGION" \
    --project="$PROJECT_ID" \
    > /dev/null 2>&1; then

    echo "Creating custom Aspect Type..."

    # aspect-types create = Create a metadata template.
    # "$ASPECT_TYPE_ID" = Name of the custom Aspect Type.
    # --location = Region where it will be created.
    # --display-name = Human-readable name.
    # --description = Purpose of the metadata template.
    # --metadata-template-file-name = YAML file defining metadata fields.
    # --project = GCP project.

    gcloud dataplex aspect-types create "$ASPECT_TYPE_ID" \
        --location="$REGION" \
        --display-name="Orders Governance Metadata" \
        --description="Business and governance metadata for the Orders data product" \
        --metadata-template-file-name="$TEMPLATE_FILE" \
        --project="$PROJECT_ID"

else

    echo "Custom Aspect Type already exists."

    echo "Existing template will be reused."
    echo "It will not be automatically overwritten."

fi


# ==========================================================
# 12. GENERATE ASPECT VALUES JSON
# ==========================================================

echo "Preparing metadata values..."

# The BigQuery entry will receive metadata in JSON format.
#
# Python reads the existing YAML configuration.
#
# json.dump = Convert Python dictionary into JSON.
#
# ASPECT_TYPE_REFERENCE format:
# PROJECT_ID.LOCATION.ASPECT_TYPE_ID
#
# data = Actual business metadata values.

python - "$VALUES_FILE" "$ASPECTS_FILE" "$PROJECT_ID" "$REGION" "$ASPECT_TYPE_ID" <<'PYTHON'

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

PYTHON


# ==========================================================
# 13. ATTACH METADATA TO BIGQUERY CATALOG ENTRY
# ==========================================================

echo "Attaching metadata to BigQuery table entry..."

# BigQuery resources have automatically managed catalog entries.
#
# ENTRY_ID = Fully qualified BigQuery table entry ID.
#
# Format:
# bigquery.googleapis.com/projects/PROJECT_ID/
# datasets/DATASET_ID/tables/TABLE_ID

ENTRY_ID="bigquery.googleapis.com/projects/$PROJECT_ID/datasets/$DATASET_NAME/tables/$TABLE_NAME"

# gcloud dataplex entries update-aspects
# = Attach or update metadata aspects on an existing catalog entry.
#
# "$ENTRY_ID" = BigQuery table entry.
#
# --location = Catalog entry location.
#
# --entry-group=@bigquery
# = Use the system-managed BigQuery entry group.
#
# --project = GCP project.
#
# --aspects = JSON file containing the metadata values.
#
# This command attaches the custom business metadata
# to the existing processed.orders table entry.

gcloud dataplex entries update-aspects "$ENTRY_ID" \
    --location="$REGION" \
    --entry-group="$ENTRY_GROUP_ID" \
    --project="$PROJECT_ID" \
    --aspects="$ASPECTS_FILE"

echo "Business metadata attached successfully."


# ==========================================================
# 14. VERIFY CUSTOM ASPECT TYPE
# ==========================================================

echo "=========================================="
echo "Verifying custom Aspect Type..."
echo "=========================================="

# aspect-types describe = Display the Aspect Type definition.
# --format=yaml = Display readable YAML output.

gcloud dataplex aspect-types describe "$ASPECT_TYPE_ID" \
    --location="$REGION" \
    --project="$PROJECT_ID" \
    --format=yaml


# ==========================================================
# 15. VERIFY BIGQUERY CATALOG ENTRY
# ==========================================================

echo "=========================================="
echo "Verifying BigQuery catalog entry..."
echo "=========================================="

# entries describe = Retrieve the catalog entry and its metadata.
#
# --view=FULL = Request complete entry information,
# including its attached aspects.
#
# --entry-group = Identify the BigQuery system entry group.
# --location = Catalog location.
# --project = GCP project.

gcloud dataplex entries describe "$ENTRY_ID" \
    --location="$REGION" \
    --entry-group="$ENTRY_GROUP_ID" \
    --project="$PROJECT_ID" \
    --view=FULL \
    --format=yaml


# ==========================================================
# 16. COMPLETION MESSAGE
# ==========================================================

echo "=========================================="
echo "CATALOG METADATA SETUP COMPLETED"
echo "=========================================="

echo "GCP Project: $PROJECT_ID"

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
