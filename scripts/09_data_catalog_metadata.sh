
#!/bin/bash

# ==========================================================
# PURPOSE:
# Configure business metadata governance using
# Google Cloud Knowledge Catalog.
#
# This script:
# 1. Checks required command-line tools.
# 2. Validates the metadata YAML configuration.
# 3. Supports string and list values for the format field.
# 4. Sets and verifies the active GCP project.
# 5. Enables required Google Cloud APIs.
# 6. Checks the existing BigQuery table.
# 7. Checks the BigQuery catalog entry.
# 8. Creates a custom Aspect Type if it does not exist.
# 9. Generates the metadata JSON payload.
# 10. Attaches metadata to the catalog entry.
# 11. Verifies the attached metadata.
#
# IMPORTANT:
# - Existing Aspect Types are reused.
# - Existing Aspect Types are not overwritten.
# - Existing catalog entries are reused.
# - The format field accepts a string or a list.
# - Temporary files are automatically removed.
# ==========================================================


# ==========================================================
# 0. BASH CONFIGURATION AND ERROR HANDLING
# ==========================================================

set -Eeuo pipefail

# Display an error message when an eligible command fails.
trap 'status=$?; echo "ERROR: Catalog metadata setup failed near line $LINENO (exit code: $status). Check the command above."; exit "$status"' ERR


# ==========================================================
# 2. WINDOWS / WSL GOOGLE CLOUD AUTHENTICATION
# ==========================================================

PROJECT_ID="bigquery-practice-lab"

REGION="us-central1"

DATASET_NAME="processed"

TABLE_NAME="orders"

ASPECT_TYPE_ID="orders-governance"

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

# Find the directory containing this script.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Find the project root directory.
PROJECT_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

# Find the configuration directory.
CONFIG_DIR="$PROJECT_ROOT/config"

# Locate the YAML metadata configuration file.
VALUES_FILE="$CONFIG_DIR/orders_aspect_values.yaml"

# Create a temporary directory.
TEMP_DIR="$(mktemp -d)"

# Temporary Aspect Type template.
TEMPLATE_FILE="$TEMP_DIR/orders_aspect_template.yaml"

# Temporary JSON metadata payload.
ASPECTS_FILE="$TEMP_DIR/orders_aspect_payload.json"


# ==========================================================
# 3. TEMPORARY FILE CLEANUP
# ==========================================================

# Remove temporary files when the script exits.
cleanup() {

    if [[ -n "${TEMP_DIR:-}" && -d "$TEMP_DIR" ]]; then

        rm -rf "$TEMP_DIR"

        echo "Temporary files cleaned up."

    fi

}

trap cleanup EXIT


# ==========================================================
# 4. STARTING MESSAGE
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
# 5. CHECK REQUIRED COMMAND-LINE TOOLS
# ==========================================================

echo "Checking required command-line tools..."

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

# Check PyYAML.
if ! python -c "import yaml" >/dev/null 2>&1; then

    echo "ERROR: PyYAML is not installed."
    echo "Install it using: python -m pip install PyYAML"

    exit 1

fi

echo "Required command-line tools are available."


# ==========================================================
# 6. CHECK METADATA CONFIGURATION FILE
# ==========================================================

echo "Checking metadata configuration file..."

if [[ ! -f "$VALUES_FILE" ]]; then

    echo "ERROR: Metadata configuration file not found."
    echo "Expected location: $VALUES_FILE"

    exit 1

fi

echo "Metadata configuration file found."


# ==========================================================
# 7. VALIDATE AND NORMALIZE METADATA CONFIGURATION
# ==========================================================

echo "Validating metadata configuration..."

# This Python section:
#
# 1. Reads the YAML configuration.
# 2. Checks all required metadata fields.
# 3. Accepts format as either a string or a list.
# 4. Converts a list into comma-separated text.
# 5. Saves the normalized metadata as JSON.
#
# The Aspect Type defines every field as a string.
# Therefore, format must be converted into a string
# before it is attached to the catalog entry.

python - "$VALUES_FILE" "$ASPECTS_FILE" "$PROJECT_ID" "$REGION" "$ASPECT_TYPE_ID" <<'PYTHON'

import json
import sys
import yaml

values_file = sys.argv[1]
output_file = sys.argv[2]

project_id = sys.argv[3]
location = sys.argv[4]
aspect_type_id = sys.argv[5]

# Read YAML configuration.
with open(values_file, "r", encoding="utf-8") as file:
    metadata = yaml.safe_load(file)

# Required metadata fields.
required_fields = [
    "domain",
    "data_product",
    "classification",
    "format",
    "lifecycle",
    "business_area"
]

# Ensure the YAML contains a dictionary.
if not isinstance(metadata, dict):
    raise SystemExit(
        "ERROR: YAML must contain a key-value mapping."
    )

# Check for missing fields.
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

# Validate all normal text fields.
normal_text_fields = [
    "domain",
    "data_product",
    "classification",
    "lifecycle",
    "business_area"
]

for field in normal_text_fields:

    value = metadata[field]

    if not isinstance(value, str):
        raise SystemExit(
            f"ERROR: Metadata field '{field}' must be text."
        )

    if not value.strip():
        raise SystemExit(
            f"ERROR: Metadata field '{field}' cannot be empty."
        )

    metadata[field] = value.strip()

# ----------------------------------------------------------
# Special handling for the format field.
# ----------------------------------------------------------
#
# Accept either:
#
# format: Parquet, Avro, JSON
#
# OR:
#
# format:
#   - Parquet
#   - Avro
#   - JSON
#
# Convert both formats into one string.

format_value = metadata["format"]

if isinstance(format_value, str):

    # Keep a string value after removing extra whitespace.
    normalized_format = format_value.strip()

elif isinstance(format_value, list):

    # Ensure the list is not empty.
    if not format_value:
        raise SystemExit(
            "ERROR: Metadata field 'format' cannot be an empty list."
        )

    # Validate each list item.
    for item in format_value:

        if not isinstance(item, str):
            raise SystemExit(
                "ERROR: Every item in the 'format' list must be text."
            )

        if not item.strip():
            raise SystemExit(
                "ERROR: The 'format' list contains an empty value."
            )

    # Convert the list into comma-separated text.
    normalized_format = ", ".join(
        item.strip() for item in format_value
    )

else:

    raise SystemExit(
        "ERROR: Metadata field 'format' must be text or a list of text values."
    )

if not normalized_format:
    raise SystemExit(
        "ERROR: Metadata field 'format' cannot be empty."
    )

# Replace the original value with normalized text.
metadata["format"] = normalized_format

# Keep only the fields defined by the Aspect Type.
metadata = {
    field: metadata[field]
    for field in required_fields
}

# Build the fully qualified Aspect Type reference.
aspect_reference = (
    f"{project_id}.{location}.{aspect_type_id}"
)

# Build the metadata payload.
payload = {
    aspect_reference: {
        "data": metadata
    }
}

# Write normalized metadata to JSON.
with open(output_file, "w", encoding="utf-8") as file:
    json.dump(payload, file, indent=2)

print("Metadata configuration is valid.")
print("Required metadata fields found:", len(required_fields))
print("Format value normalized:", normalized_format)
print("Metadata JSON payload generated.")
print("Aspect Type:", aspect_reference)

PYTHON

echo "Metadata validation completed."


# ==========================================================
# 8. SET AND VERIFY ACTIVE GCP PROJECT
# ==========================================================

echo "Setting active GCP project..."

gcloud config set project "$PROJECT_ID"

echo "Verifying GCP project access..."

gcloud projects describe "$PROJECT_ID" >/dev/null

echo "GCP project access verified."


# ==========================================================
# 9. CHECK AUTHENTICATED GCP ACCOUNT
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
# 10. ENABLE REQUIRED GOOGLE CLOUD APIS
# ==========================================================

echo "Enabling required APIs..."

gcloud services enable \
    dataplex.googleapis.com \
    bigquery.googleapis.com \
    --project="$PROJECT_ID" \
    --quiet

echo "Required APIs enabled."


# ==========================================================
# 11. CHECK EXISTING BIGQUERY TABLE
# ==========================================================

echo "Checking BigQuery table..."

# Fully qualified BigQuery table identifier.
TABLE_REFERENCE="$PROJECT_ID:$DATASET_NAME.$TABLE_NAME"

if ! bq show \
    "$TABLE_REFERENCE" \
    >/dev/null 2>&1; then

    echo "ERROR: BigQuery table does not exist."

    echo "Expected table:"
    echo "$PROJECT_ID.$DATASET_NAME.$TABLE_NAME"

    exit 1

fi

echo "BigQuery table exists."


# ==========================================================
# 12. GENERATE CUSTOM ASPECT TYPE TEMPLATE
# ==========================================================

echo "Generating metadata Aspect Type template..."

# Define the structure of the business metadata.
#
# All six fields are strings.
# The format field is normalized to a string above.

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
# 13. CHECK AND CREATE CUSTOM ASPECT TYPE
# ==========================================================

echo "Checking custom Aspect Type..."

if ! gcloud dataplex aspect-types describe "$ASPECT_TYPE_ID" \
    --location="$REGION" \
    --project="$PROJECT_ID" \
    >/dev/null 2>&1; then

    echo "Custom Aspect Type does not exist."

    echo "Creating Aspect Type: $ASPECT_TYPE_ID"

    gcloud dataplex aspect-types create "$ASPECT_TYPE_ID" \
        --location="$REGION" \
        --display-name="Orders Governance Metadata" \
        --description="Business and governance metadata for the Orders data product" \
        --metadata-template-file-name="$TEMPLATE_FILE" \
        --project="$PROJECT_ID"

    echo "Custom Aspect Type created successfully."

else

    echo "Custom Aspect Type already exists."

    echo "Reusing existing Aspect Type."
    echo "Existing template will not be overwritten."

fi

# Verify that the Aspect Type is available.
gcloud dataplex aspect-types describe "$ASPECT_TYPE_ID" \
    --location="$REGION" \
    --project="$PROJECT_ID" \
    >/dev/null

echo "Aspect Type verified."


# ==========================================================
# 14. CHECK BIGQUERY CATALOG ENTRY
# ==========================================================

echo "Checking BigQuery Knowledge Catalog entry..."

# BigQuery system catalog entry identifier.
ENTRY_ID="bigquery.googleapis.com/projects/$PROJECT_ID/datasets/$DATASET_NAME/tables/$TABLE_NAME"

if ! gcloud dataplex entries describe "$ENTRY_ID" \
    --location="$REGION" \
    --entry-group="$ENTRY_GROUP_ID" \
    --project="$PROJECT_ID" \
    >/dev/null 2>&1; then

    echo "ERROR: BigQuery catalog entry was not found."

    echo "Expected catalog entry:"
    echo "$ENTRY_ID"

    echo "Check the entry location and BigQuery catalog synchronization."

    exit 1

fi

echo "BigQuery catalog entry exists."

echo "Metadata values prepared."


# ==========================================================
# 15. ATTACH METADATA TO BIGQUERY CATALOG ENTRY
# ==========================================================

echo "Attaching metadata to BigQuery catalog entry..."

# Attach or update the metadata aspect.
#
# ASPECTS_FILE contains the normalized JSON payload.
#
# The format field is now a string, even if the YAML
# configuration originally contained a list.

gcloud dataplex entries update-aspects "$ENTRY_ID" \
    --location="$REGION" \
    --entry-group="$ENTRY_GROUP_ID" \
    --project="$PROJECT_ID" \
    --aspects="$ASPECTS_FILE"

echo "Business metadata attached successfully."


# ==========================================================
# 16. VERIFY CUSTOM ASPECT TYPE
# ==========================================================

echo "=========================================="
echo "Verifying custom Aspect Type..."
echo "=========================================="

gcloud dataplex aspect-types describe "$ASPECT_TYPE_ID" \
    --location="$REGION" \
    --project="$PROJECT_ID" \
    --format=yaml


# ==========================================================
# 17. VERIFY BIGQUERY CATALOG ENTRY AND METADATA
# ==========================================================

echo "=========================================="
echo "Verifying BigQuery catalog entry..."
echo "=========================================="

gcloud dataplex entries describe "$ENTRY_ID" \
    --location="$REGION" \
    --entry-group="$ENTRY_GROUP_ID" \
    --project="$PROJECT_ID" \
    --view=FULL \
    --format=yaml


# ==========================================================
# 18. COMPLETION MESSAGE
# ==========================================================

echo "=========================================="
echo "CATALOG METADATA SETUP COMPLETED"
echo "=========================================="

echo "GCP Project:"
echo "$PROJECT_ID"

echo "Authenticated account:"
echo "$ACTIVE_ACCOUNT"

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

# Temporary files are removed automatically by the EXIT trap.
