
#!/bin/bash

# ============================================================
# FILE: scripts/06_dataplex_governance.sh
# PROJECT: GCP Cloud-Native Data Platform
#
# PURPOSE:
# 1. Configure Python for Google Cloud CLI and BigQuery CLI.
# 2. Verify Cloud Storage and BigQuery resources.
# 3. Create or reuse a Dataplex lake.
# 4. Create or reuse raw and curated zones.
# 5. Find existing Dataplex asset attachments.
# 6. Reuse matching assets without creating duplicates.
# 7. Resolve asset ID conflicts safely using a new ID.
# 8. Verify the final Dataplex configuration.
#
# ARCHITECTURE:
#
# Dataplex Lake
#    |
#    |-- Raw Zone
#    |     |-- Cloud Storage bucket
#    |     |-- Raw BigQuery dataset
#    |
#    |-- Curated Zone
#          |-- Processed BigQuery dataset
#          |-- Reporting BigQuery dataset
#
# IMPORTANT:
# Existing assets are never deleted or replaced.
# ============================================================

set -Eeuo pipefail

trap 'status=$?; echo "ERROR: Script failed near line $LINENO (exit code: $status)." >&2; exit "$status"' ERR


# ============================================================
# 1. FIND PROJECT ROOT
# ============================================================

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"

cd "$PROJECT_ROOT"

echo "Project directory: $PROJECT_ROOT"


# ============================================================
# 2. CONFIGURE GOOGLE CLOUD AUTHENTICATION
# ============================================================

WINDOWS_GCLOUD_CONFIG_WSL="/mnt/c/Users/Ashish/AppData/Roaming/gcloud"
WINDOWS_GCLOUD_CONFIG_GIT="/c/Users/Ashish/AppData/Roaming/gcloud"

if [[ -d "$WINDOWS_GCLOUD_CONFIG_WSL" ]]; then

    export CLOUDSDK_CONFIG="$WINDOWS_GCLOUD_CONFIG_WSL"
    echo "Using Windows Google Cloud authentication through WSL."

elif [[ -d "$WINDOWS_GCLOUD_CONFIG_GIT" ]]; then

    export CLOUDSDK_CONFIG="$WINDOWS_GCLOUD_CONFIG_GIT"
    echo "Using Windows Google Cloud authentication through Git Bash."

else

    echo "Using default Google Cloud authentication configuration."

fi


# ============================================================
# 3. CONFIGURE PYTHON
# ============================================================

echo
echo "Configuring Python interpreter..."

PYTHON_CANDIDATE=""

if [[ -n "${VIRTUAL_ENV:-}" ]]; then

    if [[ -x "$VIRTUAL_ENV/Scripts/python.exe" ]]; then
        PYTHON_CANDIDATE="$VIRTUAL_ENV/Scripts/python.exe"

    elif [[ -x "$VIRTUAL_ENV/bin/python" ]]; then
        PYTHON_CANDIDATE="$VIRTUAL_ENV/bin/python"
    fi

fi

if [[ -z "$PYTHON_CANDIDATE" ]] &&
   [[ -x "$PROJECT_ROOT/.venv/Scripts/python.exe" ]]; then

    PYTHON_CANDIDATE="$PROJECT_ROOT/.venv/Scripts/python.exe"

fi

if [[ -z "$PYTHON_CANDIDATE" ]] &&
   [[ -x "$PROJECT_ROOT/venv/Scripts/python.exe" ]]; then

    PYTHON_CANDIDATE="$PROJECT_ROOT/venv/Scripts/python.exe"

fi

if [[ -z "$PYTHON_CANDIDATE" ]] &&
   [[ -x "$PROJECT_ROOT/.venv-wsl/bin/python" ]]; then

    PYTHON_CANDIDATE="$PROJECT_ROOT/.venv-wsl/bin/python"

fi

if [[ -z "$PYTHON_CANDIDATE" ]]; then

    if command -v python >/dev/null 2>&1; then
        PYTHON_CANDIDATE="$(command -v python)"

    elif command -v python3 >/dev/null 2>&1; then
        PYTHON_CANDIDATE="$(command -v python3)"
    fi

fi

if [[ -z "$PYTHON_CANDIDATE" ]]; then

    echo "ERROR: Python interpreter not found."
    exit 1

fi

if command -v cygpath >/dev/null 2>&1; then

    CLOUDSDK_PYTHON_PATH="$(cygpath -w "$PYTHON_CANDIDATE")"

else

    CLOUDSDK_PYTHON_PATH="$PYTHON_CANDIDATE"

fi

export CLOUDSDK_PYTHON="$CLOUDSDK_PYTHON_PATH"

echo "Selected Python: $PYTHON_CANDIDATE"
echo "CLOUDSDK_PYTHON: $CLOUDSDK_PYTHON"

"$PYTHON_CANDIDATE" --version


# ============================================================
# 4. GCP CONFIGURATION
# ============================================================

PROJECT_ID="bigquery-practice-lab"
REGION="us-central1"

LAKE_NAME="orders-governance-lake"

RAW_ZONE="raw-zone"
CURATED_ZONE="curated-zone"

BUCKET_NAME="bigquery-practice-lab-data-lake"

RAW_DATASET="raw"
PROCESSED_DATASET="processed"
REPORTING_DATASET="reporting"

GCS_ASSET_ID="orders-gcs-lake"
RAW_BQ_ASSET_ID="orders-raw-bq"
PROCESSED_BQ_ASSET_ID="orders-processed-bq"
REPORTING_BQ_ASSET_ID="orders-reporting-bq"


# ============================================================
# 5. STARTING MESSAGE
# ============================================================

echo
echo "============================================================"
echo "STARTING DATAPLEX GOVERNANCE SETUP"
echo "============================================================"

echo "Project: $PROJECT_ID"
echo "Region: $REGION"
echo "Lake: $LAKE_NAME"


# ============================================================
# 6. CHECK REQUIRED COMMANDS
# ============================================================

for COMMAND in gcloud bq; do

    if ! command -v "$COMMAND" >/dev/null 2>&1; then

        echo "ERROR: Required command not found: $COMMAND"
        exit 1

    fi

    echo "Available command: $COMMAND"

done

echo "Python interpreter: $PYTHON_CANDIDATE"


# ============================================================
# 7. VERIFY GOOGLE CLOUD CLI AND BIGQUERY CLI
# ============================================================

echo
echo "Checking Google Cloud CLI..."

gcloud --version

echo
echo "Checking BigQuery CLI..."

bq version

echo "Google Cloud CLI and BigQuery CLI are operational."


# ============================================================
# 8. VERIFY AUTHENTICATION AND PROJECT
# ============================================================

echo
echo "Checking Google Cloud authentication..."

ACTIVE_ACCOUNT="$(
    gcloud auth list \
        --filter="status:ACTIVE" \
        --format="value(account)"
)"

if [[ -z "$ACTIVE_ACCOUNT" ]]; then

    echo "ERROR: No active Google Cloud account found."
    echo "Run: gcloud auth login"
    exit 1

fi

gcloud projects describe "$PROJECT_ID" >/dev/null

gcloud config set project "$PROJECT_ID" --quiet >/dev/null

echo "Authenticated account: $ACTIVE_ACCOUNT"
echo "Project: $PROJECT_ID"
echo "Region: $REGION"


# ============================================================
# 9. ENABLE DATAPLEX API
# ============================================================

echo
echo "Checking Dataplex API..."

gcloud services enable dataplex.googleapis.com \
    --project="$PROJECT_ID"

echo "Dataplex API is enabled."


# ============================================================
# 10. VERIFY CLOUD STORAGE BUCKET
# ============================================================

echo
echo "Checking Cloud Storage bucket..."

gcloud storage buckets describe "gs://$BUCKET_NAME" \
    --project="$PROJECT_ID" >/dev/null

echo "Cloud Storage bucket is available."


# ============================================================
# 11. VERIFY BIGQUERY DATASETS
# ============================================================

echo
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


# ============================================================
# 12. CREATE OR REUSE DATAPLEX LAKE
# ============================================================

echo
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

    echo "Dataplex lake creation requested."

fi


# ============================================================
# 13. WAIT FOR LAKE TO BECOME ACTIVE
# ============================================================

echo
echo "Checking Dataplex lake state..."

LAKE_READY="false"

for ATTEMPT in {1..30}; do

    LAKE_STATE="$(
        gcloud dataplex lakes describe "$LAKE_NAME" \
            --location="$REGION" \
            --project="$PROJECT_ID" \
            --format="value(state)"
    )"

    echo "Lake state: ${LAKE_STATE:-UNKNOWN}"

    if [[ "$LAKE_STATE" == "ACTIVE" ]]; then

        LAKE_READY="true"
        break

    fi

    sleep 10

done

if [[ "$LAKE_READY" != "true" ]]; then

    echo "ERROR: Dataplex lake did not become ACTIVE."
    exit 1

fi

echo "Dataplex lake is ACTIVE."


# ============================================================
# 14. CREATE OR REUSE RAW ZONE
# ============================================================

echo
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

fi


# ============================================================
# 15. CREATE OR REUSE CURATED ZONE
# ============================================================

echo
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

fi


# ============================================================
# 16. WAIT FOR ZONES TO BECOME ACTIVE
# ============================================================

wait_for_zone() {

    local ZONE_NAME="$1"
    local ZONE_READY="false"
    local ZONE_STATE=""
    local ATTEMPT

    echo
    echo "Waiting for zone: $ZONE_NAME"

    for ATTEMPT in {1..30}; do

        ZONE_STATE="$(
            gcloud dataplex zones describe "$ZONE_NAME" \
                --lake="$LAKE_NAME" \
                --location="$REGION" \
                --project="$PROJECT_ID" \
                --format="value(state)"
        )"

        echo "$ZONE_NAME state: ${ZONE_STATE:-UNKNOWN}"

        if [[ "$ZONE_STATE" == "ACTIVE" ]]; then

            ZONE_READY="true"
            break

        fi

        sleep 10

    done

    if [[ "$ZONE_READY" != "true" ]]; then

        echo "ERROR: Zone did not become ACTIVE: $ZONE_NAME"
        return 1

    fi

    echo "Zone is ACTIVE: $ZONE_NAME"

}

wait_for_zone "$RAW_ZONE"
wait_for_zone "$CURATED_ZONE"


# ============================================================
# 17. PYTHON HELPER: EXTRACT ASSET INFORMATION
# ============================================================

# Dataplex CLI JSON can expose API fields in camelCase
# or snake_case. This helper supports both formats.

asset_json_info() {

    "$PYTHON_CANDIDATE" -c '
import json
import sys

data = json.load(sys.stdin)

if isinstance(data, list):
    assets = data
else:
    assets = [data]

def get_field(obj, camel, snake):
    value = obj.get(camel)
    if value is None:
        value = obj.get(snake)
    return value

for asset in assets:

    resource_spec = get_field(
        asset,
        "resourceSpec",
        "resource_spec"
    ) or {}

    resource_name = (
        get_field(resource_spec, "name", "name") or ""
    )

    resource_type = (
        get_field(resource_spec, "type", "type") or ""
    )

    full_name = asset.get("name", "")

    asset_id = (
        asset.get("assetId")
        or asset.get("asset_id")
        or asset.get("id")
        or full_name.rsplit("/", 1)[-1]
    )

    if asset_id:
        print(
            str(asset_id) + "\t"
            + str(resource_name) + "\t"
            + str(resource_type)
        )
'

}


# ============================================================
# 18. FIND EXISTING MATCHING RESOURCE ATTACHMENT
# ============================================================

# Searches both zones.
#
# Returns:
# zone|asset_id
#
# It checks the resource name and resource type,
# not just the asset ID.

find_existing_asset() {

    local RESOURCE_NAME="$1"
    local RESOURCE_TYPE="$2"

    local ZONE_NAME
    local ASSET_JSON
    local MATCH_RESULT

    for ZONE_NAME in "$RAW_ZONE" "$CURATED_ZONE"; do

        echo "Searching zone: $ZONE_NAME" >&2

        ASSET_JSON="$(
            gcloud dataplex assets list \
                --lake="$LAKE_NAME" \
                --zone="$ZONE_NAME" \
                --location="$REGION" \
                --project="$PROJECT_ID" \
                --format=json
        )"

        MATCH_RESULT="$(
            printf '%s\n' "$ASSET_JSON" |
            "$PYTHON_CANDIDATE" -c '
import json
import sys

resource_name = sys.argv[1]
resource_type = sys.argv[2]

assets = json.load(sys.stdin)

if not isinstance(assets, list):
    sys.exit(0)

for asset in assets:

    resource_spec = (
        asset.get("resourceSpec")
        or asset.get("resource_spec")
        or {}
    )

    attached_resource = resource_spec.get("name", "")
    attached_type = resource_spec.get("type", "")

    if (
        attached_resource == resource_name
        and attached_type == resource_type
    ):

        full_name = asset.get("name", "")

        asset_id = (
            asset.get("assetId")
            or asset.get("asset_id")
            or asset.get("id")
            or full_name.rsplit("/", 1)[-1]
        )

        if asset_id:
            print(asset_id)
            break
' "$RESOURCE_NAME" "$RESOURCE_TYPE"
        )"

        if [[ -n "$MATCH_RESULT" ]]; then

            printf '%s|%s\n' "$ZONE_NAME" "$MATCH_RESULT"
            return 0

        fi

    done

    return 0

}


# ============================================================
# 19. CHECK WHETHER AN ASSET ID IS ALREADY IN USE
# ============================================================

# Returns success if the ID exists in either zone.
# Does not change or delete existing assets.

asset_id_exists() {

    local ASSET_ID="$1"
    local ZONE_NAME

    for ZONE_NAME in "$RAW_ZONE" "$CURATED_ZONE"; do

        if gcloud dataplex assets describe "$ASSET_ID" \
            --lake="$LAKE_NAME" \
            --zone="$ZONE_NAME" \
            --location="$REGION" \
            --project="$PROJECT_ID" >/dev/null 2>&1; then

            return 0

        fi

    done

    return 1

}


# ============================================================
# 20. CHECK WHETHER AN EXISTING ASSET MATCHES
# ============================================================

asset_matches_resource() {

    local ASSET_ID="$1"
    local ZONE_NAME="$2"
    local RESOURCE_NAME="$3"
    local RESOURCE_TYPE="$4"

    local ASSET_JSON

    ASSET_JSON="$(
        gcloud dataplex assets describe "$ASSET_ID" \
            --lake="$LAKE_NAME" \
            --zone="$ZONE_NAME" \
            --location="$REGION" \
            --project="$PROJECT_ID" \
            --format=json
    )"

    printf '%s\n' "$ASSET_JSON" |
    "$PYTHON_CANDIDATE" -c '
import json
import sys

asset = json.load(sys.stdin)

resource_spec = (
    asset.get("resourceSpec")
    or asset.get("resource_spec")
    or {}
)

actual_name = resource_spec.get("name", "")
actual_type = resource_spec.get("type", "")

expected_name = sys.argv[1]
expected_type = sys.argv[2]

if (
    actual_name == expected_name
    and actual_type == expected_type
):
    print("MATCH")
else:
    print("MISMATCH")
' "$RESOURCE_NAME" "$RESOURCE_TYPE"

}


# ============================================================
# 21. CREATE OR REUSE DATAPLEX ASSET
# ============================================================

# Arguments:
# $1 = Preferred asset ID
# $2 = Target zone
# $3 = Resource type
# $4 = Full resource name
# $5 = Access mode

ensure_dataplex_asset() {

    local PREFERRED_ASSET_ID="$1"
    local TARGET_ZONE="$2"
    local RESOURCE_TYPE="$3"
    local RESOURCE_NAME="$4"
    local ACCESS_MODE="$5"

    local EXISTING_ATTACHMENT=""
    local EXISTING_ZONE=""
    local EXISTING_ID=""
    local MATCH_STATUS=""
    local FINAL_ASSET_ID=""
    local SUFFIX=2

    echo
    echo "------------------------------------------"
    echo "Checking resource: $RESOURCE_NAME"
    echo "Resource type: $RESOURCE_TYPE"
    echo "Target zone: $TARGET_ZONE"
    echo "------------------------------------------"

    # --------------------------------------------------------
    # First: find whether this resource is already attached.
    # --------------------------------------------------------

    EXISTING_ATTACHMENT="$(
        find_existing_asset "$RESOURCE_NAME" "$RESOURCE_TYPE"
    )"

    if [[ -n "$EXISTING_ATTACHMENT" ]]; then

        IFS='|' read -r EXISTING_ZONE EXISTING_ID \
            <<< "$EXISTING_ATTACHMENT"

        echo "Matching resource attachment already exists."
        echo "Existing zone: $EXISTING_ZONE"
        echo "Existing asset ID: $EXISTING_ID"
        echo "Reusing existing asset. No duplicate created."

        return 0

    fi

    # --------------------------------------------------------
    # Second: check the preferred ID in both zones.
    # --------------------------------------------------------

    for EXISTING_ZONE in "$RAW_ZONE" "$CURATED_ZONE"; do

        if gcloud dataplex assets describe "$PREFERRED_ASSET_ID" \
            --lake="$LAKE_NAME" \
            --zone="$EXISTING_ZONE" \
            --location="$REGION" \
            --project="$PROJECT_ID" >/dev/null 2>&1; then

            echo "Preferred asset ID exists: $PREFERRED_ASSET_ID"
            echo "Inspecting its attached resource..."

            MATCH_STATUS="$(
                asset_matches_resource \
                    "$PREFERRED_ASSET_ID" \
                    "$EXISTING_ZONE" \
                    "$RESOURCE_NAME" \
                    "$RESOURCE_TYPE"
            )"

            if [[ "$MATCH_STATUS" == "MATCH" ]]; then

                echo "Existing asset matches the requested resource."
                echo "Reusing: $PREFERRED_ASSET_ID"

                return 0

            fi

            echo "Existing asset ID belongs to a different resource."
            echo "Existing asset will not be modified."
            echo "Selecting another asset ID."

        fi

    done

    # --------------------------------------------------------
    # Third: select an available asset ID.
    # --------------------------------------------------------

    FINAL_ASSET_ID="$PREFERRED_ASSET_ID"

    if asset_id_exists "$FINAL_ASSET_ID"; then

        while true; do

            FINAL_ASSET_ID="${PREFERRED_ASSET_ID}-${SUFFIX}"

            if ! asset_id_exists "$FINAL_ASSET_ID"; then
                break
            fi

            SUFFIX=$((SUFFIX + 1))

        done

        echo "Using alternative asset ID: $FINAL_ASSET_ID"

    else

        echo "Preferred asset ID is available: $FINAL_ASSET_ID"

    fi

    # --------------------------------------------------------
    # Fourth: create the missing asset.
    # --------------------------------------------------------

    echo
    echo "Creating Dataplex asset..."
    echo "Asset ID: $FINAL_ASSET_ID"
    echo "Zone: $TARGET_ZONE"
    echo "Resource: $RESOURCE_NAME"

    gcloud dataplex assets create "$FINAL_ASSET_ID" \
        --lake="$LAKE_NAME" \
        --zone="$TARGET_ZONE" \
        --location="$REGION" \
        --resource-type="$RESOURCE_TYPE" \
        --resource-name="$RESOURCE_NAME" \
        --resource-read-access-mode="$ACCESS_MODE" \
        --discovery-enabled \
        --project="$PROJECT_ID"

    # --------------------------------------------------------
    # Fifth: verify the created asset.
    # --------------------------------------------------------

    echo
    echo "Verifying created asset..."

    gcloud dataplex assets describe "$FINAL_ASSET_ID" \
        --lake="$LAKE_NAME" \
        --zone="$TARGET_ZONE" \
        --location="$REGION" \
        --project="$PROJECT_ID" >/dev/null

    echo "Asset created and verified: $FINAL_ASSET_ID"

}


# ============================================================
# 22. REGISTER CLOUD STORAGE ASSET
# ============================================================

echo
echo "============================================================"
echo "REGISTERING CLOUD STORAGE ASSET"
echo "============================================================"

ensure_dataplex_asset \
    "$GCS_ASSET_ID" \
    "$RAW_ZONE" \
    "STORAGE_BUCKET" \
    "projects/$PROJECT_ID/buckets/$BUCKET_NAME" \
    "DIRECT"


# ============================================================
# 23. REGISTER RAW BIGQUERY ASSET
# ============================================================

echo
echo "============================================================"
echo "REGISTERING RAW BIGQUERY ASSET"
echo "============================================================"

ensure_dataplex_asset \
    "$RAW_BQ_ASSET_ID" \
    "$RAW_ZONE" \
    "BIGQUERY_DATASET" \
    "projects/$PROJECT_ID/datasets/$RAW_DATASET" \
    "MANAGED"


# ============================================================
# 24. REGISTER PROCESSED BIGQUERY ASSET
# ============================================================

echo
echo "============================================================"
echo "REGISTERING PROCESSED BIGQUERY ASSET"
echo "============================================================"

ensure_dataplex_asset \
    "$PROCESSED_BQ_ASSET_ID" \
    "$CURATED_ZONE" \
    "BIGQUERY_DATASET" \
    "projects/$PROJECT_ID/datasets/$PROCESSED_DATASET" \
    "MANAGED"


# ============================================================
# 25. REGISTER REPORTING BIGQUERY ASSET
# ============================================================

echo
echo "============================================================"
echo "REGISTERING REPORTING BIGQUERY ASSET"
echo "============================================================"

ensure_dataplex_asset \
    "$REPORTING_BQ_ASSET_ID" \
    "$CURATED_ZONE" \
    "BIGQUERY_DATASET" \
    "projects/$PROJECT_ID/datasets/$REPORTING_DATASET" \
    "MANAGED"


# ============================================================
# 26. VERIFY DATAPLEX LAKE
# ============================================================

echo
echo "============================================================"
echo "VERIFYING DATAPLEX LAKE"
echo "============================================================"

gcloud dataplex lakes describe "$LAKE_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID"


# ============================================================
# 27. VERIFY DATAPLEX ZONES
# ============================================================

echo
echo "============================================================"
echo "VERIFYING DATAPLEX ZONES"
echo "============================================================"

gcloud dataplex zones list \
    --lake="$LAKE_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID"


# ============================================================
# 28. VERIFY RAW ZONE ASSETS
# ============================================================

echo
echo "============================================================"
echo "VERIFYING RAW ZONE ASSETS"
echo "============================================================"

gcloud dataplex assets list \
    --lake="$LAKE_NAME" \
    --zone="$RAW_ZONE" \
    --location="$REGION" \
    --project="$PROJECT_ID"


# ============================================================
# 29. VERIFY CURATED ZONE ASSETS
# ============================================================

echo
echo "============================================================"
echo "VERIFYING CURATED ZONE ASSETS"
echo "============================================================"

gcloud dataplex assets list \
    --lake="$LAKE_NAME" \
    --zone="$CURATED_ZONE" \
    --location="$REGION" \
    --project="$PROJECT_ID"


# ============================================================
# 30. COMPLETION MESSAGE
# ============================================================

echo
echo "============================================================"
echo "DATAPLEX GOVERNANCE SETUP COMPLETED"
echo "============================================================"

echo "Project: $PROJECT_ID"
echo "Region: $REGION"
echo "Lake: $LAKE_NAME"

echo
echo "DATAPLEX ZONES"
echo "Raw zone: $RAW_ZONE"
echo "Curated zone: $CURATED_ZONE"

echo
echo "CLOUD STORAGE"
echo "Bucket: $BUCKET_NAME"
echo "Preferred asset ID: $GCS_ASSET_ID"

echo
echo "BIGQUERY DATASETS"
echo "Raw: $RAW_DATASET"
echo "Processed: $PROCESSED_DATASET"
echo "Reporting: $REPORTING_DATASET"

echo
echo "PREFERRED BIGQUERY ASSET IDS"
echo "Raw: $RAW_BQ_ASSET_ID"
echo "Processed: $PROCESSED_BQ_ASSET_ID"
echo "Reporting: $REPORTING_BQ_ASSET_ID"

echo
echo "Note: If a preferred asset ID was already occupied by"
echo "another resource, a numbered alternative ID was used."

echo
echo "============================================================"
echo "SCRIPT FINISHED SUCCESSFULLY"
echo "============================================================"
