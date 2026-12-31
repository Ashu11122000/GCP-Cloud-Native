
#!/bin/bash

# ============================================================
# PURPOSE:
# Clean up GCP resources created for the Cloud-Native
# Data Platform assignment.
#
# PROJECT: bigquery-practice-lab
# REGION:  us-central1
#
# RESOURCES:
# 1. Dataflow jobs
# 2. Cloud Run
# 3. Pub/Sub subscription, topic and schema
# 4. Artifact Registry
# 5. BigQuery datasets
# 6. Dataplex assets, zones and lake
# 7. Optional GCS bucket
#
# BigLake connection, IAM, APIs and service accounts
# are intentionally retained.
# ============================================================


# ============================================================
# 1. BASH SETTINGS
# ============================================================

set -Eeuo pipefail

trap 'echo ""; echo "ERROR: Cleanup failed near line $LINENO."; echo "Check the command above."' ERR


# ============================================================
# 2. PROJECT CONFIGURATION
# ============================================================

PROJECT_ID="bigquery-practice-lab"
REGION="us-central1"

SERVICE_NAME="orders-ingestion-api"

TOPIC_NAME="orders-stream-topic"
SUBSCRIPTION_NAME="orders-stream-sub"
SCHEMA_NAME="orders-event-schema"

REPOSITORY_NAME="orders-platform-repo"

BUCKET_NAME="bigquery-practice-lab-data-lake"

LAKE_NAME="orders-governance-lake"

DATAPLEX_ZONES=(
    "raw-zone"
    "curated-zone"
)

BIGQUERY_DATASETS=(
    "raw"
    "processed"
    "reporting"
)


# ============================================================
# 3. REUSE WINDOWS GCLOUD CONFIGURATION
# ============================================================

WINDOWS_GCLOUD_CONFIG="/mnt/c/Users/Ashish/AppData/Roaming/gcloud"

if [[ -d "$WINDOWS_GCLOUD_CONFIG" ]]; then
    export CLOUDSDK_CONFIG="$WINDOWS_GCLOUD_CONFIG"
fi


# ============================================================
# 4. STARTUP
# ============================================================

echo ""
echo "=================================================="
echo "       GCP RESOURCE CLEANUP STARTED"
echo "=================================================="

echo "Project: $PROJECT_ID"
echo "Region:  $REGION"


# ============================================================
# 5. CHECK REQUIRED COMMANDS
# ============================================================

for COMMAND_NAME in gcloud bq; do

    if ! command -v "$COMMAND_NAME" >/dev/null 2>&1; then
        echo "ERROR: Required command '$COMMAND_NAME' not found."
        exit 1
    fi

done

echo "Required commands are available."


# ============================================================
# 6. CHECK AUTHENTICATION
# ============================================================

echo ""
echo "Checking Google Cloud authentication..."

ACTIVE_ACCOUNT=$(
    gcloud auth list \
        --filter="status:ACTIVE" \
        --format="value(account)"
)

if [[ -z "$ACTIVE_ACCOUNT" ]]; then
    echo "ERROR: No active Google Cloud account."
    echo "Run: gcloud auth login"
    exit 1
fi

echo "Authenticated account: $ACTIVE_ACCOUNT"


# ============================================================
# 7. VERIFY PROJECT
# ============================================================

echo ""
echo "Verifying Google Cloud project..."

gcloud projects describe "$PROJECT_ID" >/dev/null

echo ""
echo "WARNING: This script will delete selected resources"
echo "from project: $PROJECT_ID"

read -r -p "Type the exact project ID to continue: " CONFIRM_PROJECT

if [[ "$CONFIRM_PROJECT" != "$PROJECT_ID" ]]; then
    echo "Project confirmation failed."
    echo "Cleanup cancelled."
    exit 0
fi

gcloud config set project "$PROJECT_ID" >/dev/null

echo "Project verified."


# ============================================================
# 8. DATAFLOW CLEANUP
# ============================================================

echo ""
echo "=================================================="
echo "8. DATAFLOW CLEANUP"
echo "=================================================="

JOB_IDS=$(
    gcloud dataflow jobs list \
        --project="$PROJECT_ID" \
        --region="$REGION" \
        --status=active \
        --format="value(id)"
)

if [[ -n "$JOB_IDS" ]]; then

    while IFS= read -r JOB_ID; do

        if [[ -n "$JOB_ID" ]]; then

            echo "Cancelling Dataflow job: $JOB_ID"

            gcloud dataflow jobs cancel "$JOB_ID" \
                --project="$PROJECT_ID" \
                --region="$REGION"

        fi

    done <<< "$JOB_IDS"

    echo "Dataflow cancellation requests submitted."

else
    echo "No active Dataflow jobs found."
fi


# ============================================================
# 9. CLOUD RUN CLEANUP
# ============================================================

echo ""
echo "=================================================="
echo "9. CLOUD RUN CLEANUP"
echo "=================================================="

if gcloud run services describe "$SERVICE_NAME" \
    --region="$REGION" \
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    gcloud run services delete "$SERVICE_NAME" \
        --region="$REGION" \
        --project="$PROJECT_ID" \
        --quiet

    echo "Cloud Run service deleted."

else
    echo "Cloud Run service does not exist."
fi


# ============================================================
# 10. PUB/SUB SUBSCRIPTION CLEANUP
# ============================================================

echo ""
echo "=================================================="
echo "10. PUB/SUB SUBSCRIPTION CLEANUP"
echo "=================================================="

if gcloud pubsub subscriptions describe "$SUBSCRIPTION_NAME" \
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    gcloud pubsub subscriptions delete "$SUBSCRIPTION_NAME" \
        --project="$PROJECT_ID" \
        --quiet

    echo "Pub/Sub subscription deleted."

else
    echo "Pub/Sub subscription does not exist."
fi


# ============================================================
# 11. PUB/SUB TOPIC CLEANUP
# ============================================================

echo ""
echo "=================================================="
echo "11. PUB/SUB TOPIC CLEANUP"
echo "=================================================="

if gcloud pubsub topics describe "$TOPIC_NAME" \
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    gcloud pubsub topics delete "$TOPIC_NAME" \
        --project="$PROJECT_ID" \
        --quiet

    echo "Pub/Sub topic deleted."

else
    echo "Pub/Sub topic does not exist."
fi


# ============================================================
# 12. PUB/SUB SCHEMA CLEANUP
# ============================================================

echo ""
echo "=================================================="
echo "12. PUB/SUB SCHEMA CLEANUP"
echo "=================================================="

if gcloud pubsub schemas describe "$SCHEMA_NAME" \
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    gcloud pubsub schemas delete "$SCHEMA_NAME" \
        --project="$PROJECT_ID" \
        --quiet

    echo "Pub/Sub schema deleted."

else
    echo "Pub/Sub schema does not exist."
fi


# ============================================================
# 13. ARTIFACT REGISTRY CLEANUP
# ============================================================

echo ""
echo "=================================================="
echo "13. ARTIFACT REGISTRY CLEANUP"
echo "=================================================="

if gcloud artifacts repositories describe "$REPOSITORY_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    gcloud artifacts repositories delete "$REPOSITORY_NAME" \
        --location="$REGION" \
        --project="$PROJECT_ID" \
        --quiet

    echo "Artifact Registry repository deleted."

else
    echo "Artifact Registry repository does not exist."
fi


# ============================================================
# 14. BIGQUERY DATASET CLEANUP
# ============================================================

echo ""
echo "=================================================="
echo "14. BIGQUERY CLEANUP"
echo "=================================================="

read -r -p "Delete raw, processed and reporting datasets and all their contents? (yes/no): " DELETE_BIGQUERY

if [[ "$DELETE_BIGQUERY" == "yes" ]]; then

    for DATASET_NAME in "${BIGQUERY_DATASETS[@]}"; do

        echo ""
        echo "Checking dataset: $DATASET_NAME"

        if bq --project_id="$PROJECT_ID" \
            show "$PROJECT_ID:$DATASET_NAME" >/dev/null 2>&1; then

            bq --project_id="$PROJECT_ID" rm \
                --recursive \
                --force \
                --dataset \
                "$PROJECT_ID:$DATASET_NAME"

            echo "Dataset deleted: $DATASET_NAME"

        else
            echo "Dataset does not exist: $DATASET_NAME"
        fi

    done

else
    echo "BigQuery datasets retained."
fi


# ============================================================
# 15. DATAPLEX CLEANUP FUNCTION
# ============================================================

# This function:
# 1. Lists assets inside a specified zone.
# 2. Deletes each asset individually.
#
# We delete assets before deleting their parent zone.
# Do not use --force: it is not supported by the
# standard gcloud dataplex zones delete command.

delete_dataplex_assets() {

    local ZONE_NAME="$1"
    local ASSET_NAMES

    echo ""
    echo "Checking assets in zone: $ZONE_NAME"

    ASSET_NAMES=$(
        gcloud dataplex assets list \
            --location="$REGION" \
            --lake="$LAKE_NAME" \
            --zone="$ZONE_NAME" \
            --project="$PROJECT_ID" \
            --format="value(name)"
    )

    if [[ -z "$ASSET_NAMES" ]]; then

        echo "No Dataplex assets found in $ZONE_NAME."
        return 0

    fi

    while IFS= read -r ASSET_RESOURCE; do

        if [[ -n "$ASSET_RESOURCE" ]]; then

            # Extract the asset ID from its full resource name.

            ASSET_ID="${ASSET_RESOURCE##*/}"

            echo "Deleting Dataplex asset: $ASSET_ID"

            gcloud dataplex assets delete "$ASSET_ID" \
                --location="$REGION" \
                --lake="$LAKE_NAME" \
                --zone="$ZONE_NAME" \
                --project="$PROJECT_ID" \
                --quiet

            echo "Asset deleted: $ASSET_ID"

        fi

    done <<< "$ASSET_NAMES"

}


# ============================================================
# 16. DATAPLEX ASSET AND ZONE CLEANUP
# ============================================================

echo ""
echo "=================================================="
echo "16. DATAPLEX ASSET AND ZONE CLEANUP"
echo "=================================================="

read -r -p "Delete Dataplex assets and zones? (yes/no): " DELETE_DATAPLEX

if [[ "$DELETE_DATAPLEX" == "yes" ]]; then

    # First verify that the lake exists.

    if gcloud dataplex lakes describe "$LAKE_NAME" \
        --location="$REGION" \
        --project="$PROJECT_ID" >/dev/null 2>&1; then

        echo "Dataplex lake found: $LAKE_NAME"

        # ----------------------------------------------------
        # Delete assets and zones in dependency order.
        # ----------------------------------------------------

        for ZONE_NAME in "${DATAPLEX_ZONES[@]}"; do

            echo ""
            echo "Processing zone: $ZONE_NAME"

            if gcloud dataplex zones describe "$ZONE_NAME" \
                --location="$REGION" \
                --lake="$LAKE_NAME" \
                --project="$PROJECT_ID" >/dev/null 2>&1; then

                # Delete all assets in this zone first.

                delete_dataplex_assets "$ZONE_NAME"

                # Now delete the empty zone.

                echo "Deleting Dataplex zone: $ZONE_NAME"

                gcloud dataplex zones delete "$ZONE_NAME" \
                    --location="$REGION" \
                    --lake="$LAKE_NAME" \
                    --project="$PROJECT_ID" \
                    --quiet

                echo "Zone deleted: $ZONE_NAME"

            else
                echo "Zone does not exist: $ZONE_NAME"
            fi

        done

    else
        echo "Dataplex lake does not exist."
    fi

else
    echo "Dataplex assets and zones retained."
fi


# ============================================================
# 17. DATAPLEX LAKE CLEANUP
# ============================================================

echo ""
echo "=================================================="
echo "17. DATAPLEX LAKE CLEANUP"
echo "=================================================="

read -r -p "Delete the Dataplex lake? (yes/no): " DELETE_LAKE

if [[ "$DELETE_LAKE" == "yes" ]]; then

    if gcloud dataplex lakes describe "$LAKE_NAME" \
        --location="$REGION" \
        --project="$PROJECT_ID" >/dev/null 2>&1; then

        # Check whether any zones are still present.

        REMAINING_ZONES=$(
            gcloud dataplex zones list \
                --location="$REGION" \
                --lake="$LAKE_NAME" \
                --project="$PROJECT_ID" \
                --format="value(name)"
        )

        if [[ -n "$REMAINING_ZONES" ]]; then

            echo "WARNING: Dataplex zones still exist:"
            echo "$REMAINING_ZONES"

            echo "Lake deletion skipped."
            echo "Resolve remaining nested resources first."

        else

            echo "Deleting Dataplex lake..."

            gcloud dataplex lakes delete "$LAKE_NAME" \
                --location="$REGION" \
                --project="$PROJECT_ID" \
                --quiet

            echo "Dataplex lake deleted."

        fi

    else
        echo "Dataplex lake does not exist."
    fi

else
    echo "Dataplex lake retained."
fi


# ============================================================
# 18. OPTIONAL GCS BUCKET CLEANUP
# ============================================================

echo ""
echo "=================================================="
echo "18. CLOUD STORAGE CLEANUP"
echo "=================================================="

echo "Bucket: gs://$BUCKET_NAME"

read -r -p "Delete GCS bucket and all its contents? (yes/no): " DELETE_BUCKET

if [[ "$DELETE_BUCKET" == "yes" ]]; then

    if gcloud storage buckets describe \
        "gs://$BUCKET_NAME" \
        --project="$PROJECT_ID" >/dev/null 2>&1; then

        read -r -p "Type DELETE to confirm bucket deletion: " CONFIRM_BUCKET

        if [[ "$CONFIRM_BUCKET" == "DELETE" ]]; then

            echo "Deleting bucket contents..."

            gcloud storage rm \
                --recursive \
                "gs://$BUCKET_NAME/**"

            echo "Deleting bucket..."

            gcloud storage buckets delete \
                "gs://$BUCKET_NAME" \
                --project="$PROJECT_ID" \
                --quiet

            echo "GCS bucket deletion requested."

        else
            echo "Bucket deletion cancelled."
        fi

    else
        echo "GCS bucket does not exist."
    fi

else
    echo "GCS bucket retained."
fi


# ============================================================
# 19. CLEANUP SUMMARY
# ============================================================

echo ""
echo "=================================================="
echo "          GCP CLEANUP PROCESS FINISHED"
echo "=================================================="

echo ""
echo "Resources checked:"
echo "1. Dataflow jobs"
echo "2. Cloud Run service"
echo "3. Pub/Sub subscription"
echo "4. Pub/Sub topic"
echo "5. Pub/Sub schema"
echo "6. Artifact Registry repository"
echo "7. BigQuery datasets"
echo "8. Dataplex assets"
echo "9. Dataplex zones"
echo "10. Dataplex lake"
echo "11. GCS bucket"

echo ""
echo "Resources intentionally retained:"
echo "- BigLake connection"
echo "- IAM bindings"
echo "- Service accounts"
echo "- Enabled APIs"
echo "- GCP project and billing account"

echo ""
echo "IMPORTANT:"
echo "- Verify Dataflow jobs have stopped."
echo "- Verify Dataplex resources in Cloud Console."
echo "- GCS soft-delete retention may continue to incur charges."
echo "- Other unlisted resources may still exist."

echo ""
echo "=================================================="
echo "              CLEANUP SCRIPT ENDED"
echo "=================================================="
