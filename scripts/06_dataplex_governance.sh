
#!/bin/bash

# PURPOSE:
# Configure Dataplex governance for the orders data platform.
# Reuse existing Dataplex resources wherever possible.
# Avoid duplicate Cloud Storage and BigQuery resource attachments.

set -Eeuo pipefail

# Display the line number when a command fails.
trap 'status=$?; echo "ERROR: Script failed near line $LINENO (exit code: $status). Check the command above."; exit "$status"' ERR


# ==========================================================
# 1. FIND PROJECT ROOT AND CONFIGURE AUTHENTICATION
# ==========================================================

PROJECT_ID="bigquery-practice-lab"
REGION="us-central1"

LAKE_NAME="orders-governance-lake"

RAW_ZONE="raw-zone"
CURATED_ZONE="curated-zone"

BUCKET_NAME="bigquery-practice-lab-data-lake"

RAW_DATASET="raw"
PROCESSED_DATASET="processed"
REPORTING_DATASET="reporting"

# Preferred asset IDs.
# Existing attachments will be discovered by resource name.
GCS_ASSET_NAME="orders-gcs-lake"
RAW_BQ_ASSET="orders-raw-bq"
PROCESSED_BQ_ASSET="orders-processed-bq"
REPORTING_BQ_ASSET="orders-reporting-bq"


# ----------------------------------------------------------
# DATAPLEX ASSET IDS
# ----------------------------------------------------------

# Store the Dataplex asset ID for the Cloud Storage bucket.
# This matches the existing project asset naming.
GCS_ASSET_ID="orders-gcs-lake"

# Store the Dataplex asset ID for the raw BigQuery dataset.
RAW_BQ_ASSET_ID="orders-raw-bq"

# Store the Dataplex asset ID for the processed BigQuery dataset.
PROCESSED_BQ_ASSET_ID="orders-processed-bq"

# Store the Dataplex asset ID for the reporting BigQuery dataset.
REPORTING_BQ_ASSET_ID="orders-reporting-bq"


# ==========================================================
# 3. STARTING MESSAGE
# ==========================================================

echo "=========================================="
echo "STARTING DATAPLEX GOVERNANCE SETUP"
echo "=========================================="

echo "Project: $PROJECT_ID"
echo "Region: $REGION"
echo "Lake: $LAKE_NAME"


# ==========================================================
# 3. CHECK REQUIRED COMMAND-LINE TOOLS
# ==========================================================

for COMMAND in gcloud bq python3; do

    if ! command -v "$COMMAND" >/dev/null 2>&1; then
        echo "ERROR: Required command not found: $COMMAND"
        exit 1
    fi

done

echo "Required command-line tools are available."


# ==========================================================
# 4. VERIFY GCP AUTHENTICATION
# ==========================================================

ACTIVE_ACCOUNT=$(gcloud auth list \
    --filter="status:ACTIVE" \
    --format="value(account)")

if [[ -z "$ACTIVE_ACCOUNT" ]]; then
    echo "ERROR: No active Google Cloud account found."
    echo "Run: gcloud auth login"
    exit 1
fi

gcloud projects describe "$PROJECT_ID" >/dev/null

gcloud config set project "$PROJECT_ID"

echo "Authenticated account: $ACTIVE_ACCOUNT"
echo "Project: $PROJECT_ID"
echo "Region: $REGION"


# ==========================================================
# 5. ENABLE DATAPLEX API
# ==========================================================

echo "Checking Dataplex API..."

gcloud services enable dataplex.googleapis.com \
    --project="$PROJECT_ID"

echo "Dataplex API is enabled."


# ==========================================================
# 6. VERIFY CLOUD STORAGE BUCKET
# ==========================================================

echo "Checking Cloud Storage bucket..."

gcloud storage buckets describe "gs://$BUCKET_NAME" \
    --project="$PROJECT_ID" >/dev/null

echo "Cloud Storage bucket is available."


# ==========================================================
# 7. VERIFY BIGQUERY DATASETS
# ==========================================================

echo "Checking BigQuery datasets..."

for DATASET in \
    "$RAW_DATASET" \
    "$PROCESSED_DATASET" \
    "$REPORTING_DATASET"; do

    bq --project_id="$PROJECT_ID" \
        --location="$REGION" \
        show --dataset "$PROJECT_ID:$DATASET" >/dev/null

    echo "BigQuery dataset available: $DATASET"

done


# ==========================================================
# 8. CREATE OR REUSE DATAPLEX LAKE
# ==========================================================

echo "Checking Dataplex lake..."

if gcloud dataplex lakes describe "$LAKE_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    echo "Dataplex lake already exists: $LAKE_NAME"

else

    echo "Creating Dataplex lake..."

    gcloud dataplex lakes create "$LAKE_NAME" \
        --location="$REGION" \
        --display-name="Orders Governance Lake" \
        --description="Dataplex lake for the orders data platform" \
        --project="$PROJECT_ID"

    echo "Dataplex lake created."

fi


# ==========================================================
# 9. CREATE OR REUSE RAW ZONE
# ==========================================================

echo "Checking raw zone..."

if gcloud dataplex zones describe "$RAW_ZONE" \
    --lake="$LAKE_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    echo "Raw zone already exists: $RAW_ZONE"

else

    echo "Creating raw zone..."

    gcloud dataplex zones create "$RAW_ZONE" \
        --lake="$LAKE_NAME" \
        --location="$REGION" \
        --display-name="Raw Zone" \
        --description="Zone for incoming and unprocessed data" \
        --resource-location-type=SINGLE_REGION \
        --type=RAW \
        --discovery-enabled \
        --project="$PROJECT_ID"

    echo "Raw zone created."

fi


# ==========================================================
# 10. CREATE OR REUSE CURATED ZONE
# ==========================================================

echo "Checking curated zone..."

if gcloud dataplex zones describe "$CURATED_ZONE" \
    --lake="$LAKE_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    echo "Curated zone already exists: $CURATED_ZONE"

else

    echo "Creating curated zone..."

    gcloud dataplex zones create "$CURATED_ZONE" \
        --lake="$LAKE_NAME" \
        --location="$REGION" \
        --display-name="Curated Zone" \
        --description="Zone for processed and analytics-ready data" \
        --resource-location-type=SINGLE_REGION \
        --type=CURATED \
        --discovery-enabled \
        --project="$PROJECT_ID"

    echo "Curated zone created."

fi


# ==========================================================
# 11. FUNCTION TO FIND AN EXISTING RESOURCE ATTACHMENT
# ==========================================================

# Searches both zones for an existing resource.
#
# Cloud Storage:
# resourceSpec.name = bucket name only
#
# BigQuery:
# resourceSpec.name = full dataset resource name
#
# The function returns the actual existing asset ID.

find_existing_asset() {

    local RESOURCE_NAME="$1"
    local RESOURCE_TYPE="$2"
    local ZONE_NAME
    local ASSET_ID

    for ZONE_NAME in "$RAW_ZONE" "$CURATED_ZONE"; do

        ASSET_ID=$(
            gcloud dataplex assets list \
                --lake="$LAKE_NAME" \
                --zone="$ZONE_NAME" \
                --location="$REGION" \
                --project="$PROJECT_ID" \
                --format=json |
            python3 -c '
import json
import sys

resource_name = sys.argv[1]
resource_type = sys.argv[2]

assets = json.load(sys.stdin)

# Cloud Storage stores only the bucket name.
if resource_type == "STORAGE_BUCKET":
    expected_name = resource_name.rsplit("/", 1)[-1]
else:
    # BigQuery stores the complete dataset resource name.
    expected_name = resource_name

for asset in assets:

    resource_spec = asset.get("resourceSpec", {})

    attached_resource = resource_spec.get("name", "")
    attached_type = resource_spec.get("type", "")

    # Match both resource name and resource type.
    if (
        attached_resource == expected_name
        and attached_type == resource_type
    ):

        full_name = asset.get("name", "")
        asset_id = full_name.rsplit("/", 1)[-1]

        print(asset_id)
        break

' "$RESOURCE_NAME" "$RESOURCE_TYPE"
        )

        if [[ -n "$ASSET_ID" ]]; then

            echo "$ASSET_ID"
            return 0

        fi

    done

    return 0
}


# ==========================================================
# 12. FUNCTION TO CREATE OR REUSE DATAPLEX ASSETS
# ==========================================================

# Arguments:
# $1 = Preferred asset ID.
# $2 = Zone name.
# $3 = Resource type.
# $4 = Full resource name.
# $5 = Resource access mode.

ensure_dataplex_asset() {

    local PREFERRED_ASSET_ID="$1"
    local ZONE_NAME="$2"
    local RESOURCE_TYPE="$3"
    local RESOURCE_NAME="$4"
    local ACCESS_MODE="$5"

    local EXISTING_ASSET_ID

    echo "------------------------------------------"
    echo "Checking resource: $RESOURCE_NAME"

    # Search both zones for the actual resource attachment.
    EXISTING_ASSET_ID=$(
        find_existing_asset "$RESOURCE_NAME" "$RESOURCE_TYPE"
    )

    if [[ -n "$EXISTING_ASSET_ID" ]]; then

        echo "Resource is already attached to Dataplex."
        echo "Existing asset ID: $EXISTING_ASSET_ID"
        echo "Reusing existing attachment."

        return 0

    fi

    # Check whether the preferred asset ID already exists.
    if gcloud dataplex assets describe "$PREFERRED_ASSET_ID" \
        --lake="$LAKE_NAME" \
        --zone="$ZONE_NAME" \
        --location="$REGION" \
        --project="$PROJECT_ID" >/dev/null 2>&1; then

        echo "Asset ID already exists: $PREFERRED_ASSET_ID"

        echo "ERROR: Existing asset ID points to a different resource."
        echo "No changes have been made to that asset."
        echo "Inspect it before deciding how to proceed."

        return 1

    fi

    # No matching attachment was found.
    echo "No existing attachment found."
    echo "Creating asset: $PREFERRED_ASSET_ID"

    gcloud dataplex assets create "$PREFERRED_ASSET_ID" \
        --lake="$LAKE_NAME" \
        --zone="$ZONE_NAME" \
        --location="$REGION" \
        --resource-type="$RESOURCE_TYPE" \
        --resource-name="$RESOURCE_NAME" \
        --resource-read-access-mode="$ACCESS_MODE" \
        --discovery-enabled \
        --project="$PROJECT_ID"

    echo "Asset created successfully: $PREFERRED_ASSET_ID"

}


# ==========================================================
# 13. REGISTER OR REUSE CLOUD STORAGE ASSET
# ==========================================================

echo "=========================================="
echo "REGISTERING CLOUD STORAGE ASSET"
echo "=========================================="

ensure_dataplex_asset \
    "$GCS_ASSET_NAME" \
    "$RAW_ZONE" \
    "STORAGE_BUCKET" \
    "projects/$PROJECT_ID/buckets/$BUCKET_NAME" \
    "DIRECT"


# ==========================================================
# 14. REGISTER OR REUSE RAW BIGQUERY DATASET
# ==========================================================

echo "=========================================="
echo "REGISTERING RAW BIGQUERY ASSET"
echo "=========================================="

ensure_dataplex_asset \
    "$RAW_BQ_ASSET" \
    "$RAW_ZONE" \
    "BIGQUERY_DATASET" \
    "projects/$PROJECT_ID/datasets/$RAW_DATASET" \
    "MANAGED"


# ==========================================================
# 15. REGISTER OR REUSE PROCESSED BIGQUERY DATASET
# ==========================================================

echo "=========================================="
echo "REGISTERING PROCESSED BIGQUERY ASSET"
echo "=========================================="

ensure_dataplex_asset \
    "$PROCESSED_BQ_ASSET" \
    "$CURATED_ZONE" \
    "BIGQUERY_DATASET" \
    "projects/$PROJECT_ID/datasets/$PROCESSED_DATASET" \
    "MANAGED"


# ==========================================================
# 16. REGISTER OR REUSE REPORTING BIGQUERY DATASET
# ==========================================================

echo "=========================================="
echo "REGISTERING REPORTING BIGQUERY ASSET"
echo "=========================================="

ensure_dataplex_asset \
    "$REPORTING_BQ_ASSET" \
    "$CURATED_ZONE" \
    "BIGQUERY_DATASET" \
    "projects/$PROJECT_ID/datasets/$REPORTING_DATASET" \
    "MANAGED"


# ==========================================================
# 17. VERIFY DATAPLEX LAKE
# ==========================================================

echo "=========================================="
echo "VERIFYING DATAPLEX LAKE"
echo "=========================================="

gcloud dataplex lakes describe "$LAKE_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID"


# ==========================================================
# 18. VERIFY DATAPLEX ZONES
# ==========================================================

echo "=========================================="
echo "VERIFYING DATAPLEX ZONES"
echo "=========================================="

gcloud dataplex zones list \
    --lake="$LAKE_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID"


# ==========================================================
# 19. VERIFY RAW ZONE ASSETS
# ==========================================================

echo "=========================================="
echo "VERIFYING RAW ZONE ASSETS"
echo "=========================================="

gcloud dataplex assets list \
    --lake="$LAKE_NAME" \
    --zone="$RAW_ZONE" \
    --location="$REGION" \
    --project="$PROJECT_ID"


# ==========================================================
# 20. VERIFY CURATED ZONE ASSETS
# ==========================================================

echo "=========================================="
echo "VERIFYING CURATED ZONE ASSETS"
echo "=========================================="

gcloud dataplex assets list \
    --lake="$LAKE_NAME" \
    --zone="$CURATED_ZONE" \
    --location="$REGION" \
    --project="$PROJECT_ID"


# ==========================================================
# 21. COMPLETION MESSAGE
# ==========================================================

echo "=========================================="
echo "DATAPLEX GOVERNANCE SETUP COMPLETED"
echo "=========================================="

echo "Project: $PROJECT_ID"
echo "Region: $REGION"
echo "Lake: $LAKE_NAME"

echo "Raw zone: $RAW_ZONE"
echo "Curated zone: $CURATED_ZONE"

echo "Cloud Storage bucket: $BUCKET_NAME"

echo "Raw dataset: $RAW_DATASET"
echo "Processed dataset: $PROCESSED_DATASET"
echo "Reporting dataset: $REPORTING_DATASET"

echo "=========================================="
echo "SCRIPT FINISHED SUCCESSFULLY"
echo "=========================================="
