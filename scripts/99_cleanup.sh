#!/bin/bash

# ==========================================================
# PURPOSE:
# Clean up selected Google Cloud resources created for
# the Cloud-Native Data Platform assignment.
#
# This script:
# 1. Checks Google Cloud authentication and project.
# 2. Stops active Dataflow jobs.
# 3. Deletes the Cloud Run service.
# 4. Deletes the Pub/Sub subscription.
# 5. Deletes the Pub/Sub topic and schema.
# 6. Deletes the Artifact Registry repository.
# 7. Optionally deletes the GCS bucket and its contents.
#
# IMPORTANT:
# BigQuery datasets, Dataplex resources, and the BigLake
# connection are intentionally retained.
# ==========================================================


# ==========================================================
# 1. BASH EXECUTION SETTINGS
# ==========================================================

# -E = Inherit ERR traps in functions and subshell contexts.
# -e = Stop when an eligible command fails.
# -u = Treat unset variables as errors.
# -o pipefail = Fail a pipeline if any command in it fails.

set -Eeuo pipefail


# Register an error handler.
# $LINENO = Line number where the error occurred.
trap 'echo "ERROR: Cleanup failed near line $LINENO. Check the command above."' ERR


# ==========================================================
# 2. PROJECT CONFIGURATION
# ==========================================================

PROJECT_ID="bigquery-practice-lab"

REGION="us-central1"

SERVICE_NAME="orders-ingestion-api"

TOPIC_NAME="orders-stream-topic"

SUBSCRIPTION_NAME="orders-stream-sub"

SCHEMA_NAME="orders-event-schema"

REPOSITORY_NAME="orders-platform-repo"

BUCKET_NAME="bigquery-practice-lab-data-lake"


# ==========================================================
# 3. REUSE WINDOWS GCLOUD AUTHENTICATION
# ==========================================================

# When this script runs through WSL or Git Bash on Windows,
# try to reuse the Google Cloud configuration from Windows.

WINDOWS_GCLOUD_CONFIG="/mnt/c/Users/Ashish/AppData/Roaming/gcloud"

if [[ -d "$WINDOWS_GCLOUD_CONFIG" ]]; then

    export CLOUDSDK_CONFIG="$WINDOWS_GCLOUD_CONFIG"

fi


# ==========================================================
# 4. STARTING CLEANUP MESSAGE
# ==========================================================

echo "=========================================="
echo "Starting GCP resource cleanup..."
echo "=========================================="

echo "Project: $PROJECT_ID"
echo "Region:  $REGION"


# ==========================================================
# 5. CHECK REQUIRED COMMANDS
# ==========================================================

# command -v checks whether a command is available.
# >/dev/null hides normal output.

for COMMAND_NAME in gcloud; do

    if ! command -v "$COMMAND_NAME" >/dev/null 2>&1; then

        echo "ERROR: Required command '$COMMAND_NAME' was not found."
        exit 1

    fi

done


# ==========================================================
# 6. CHECK GOOGLE CLOUD AUTHENTICATION
# ==========================================================

echo ""
echo "Checking Google Cloud authentication..."

# gcloud auth list identifies authenticated accounts.
# --filter=status:ACTIVE selects the active account.
# --format=value(account) returns only its email address.

ACTIVE_ACCOUNT=$(gcloud auth list 
    --filter="status:ACTIVE" 
    --format="value(account)")

if [[ -z "$ACTIVE_ACCOUNT" ]]; then

    echo "ERROR: No active Google Cloud account found."
    echo "Please authenticate using gcloud auth login."
    exit 1

fi

echo "Authenticated account: $ACTIVE_ACCOUNT"


# ==========================================================
# 7. VERIFY PROJECT AND REQUEST CONFIRMATION
# ==========================================================

echo ""
echo "Checking Google Cloud project..."

# Verify that the configured project exists and is accessible.

gcloud projects describe "$PROJECT_ID" >/dev/null

# Display the project that will be affected.

echo "Target project: $PROJECT_ID"

echo ""
echo "WARNING: This script will delete selected resources"
echo "from the project shown above."

read -r -p "Type the exact project ID to continue: " CONFIRM_PROJECT

if [[ "$CONFIRM_PROJECT" != "$PROJECT_ID" ]]; then

    echo "Project confirmation did not match."
    echo "Cleanup cancelled. No resources were deleted."
    exit 0

fi


# Set the active Google Cloud project.

gcloud config set project "$PROJECT_ID" >/dev/null

echo "Project configuration verified."


# ==========================================================
# 8. STOP ACTIVE DATAFLOW JOBS
# ==========================================================

echo ""
echo "Checking active Dataflow jobs..."

# List active Dataflow jobs and retrieve their IDs.

JOB_IDS=$(gcloud dataflow jobs list 
    --project="$PROJECT_ID" 
    --region="$REGION" 
    --status=active 
    --format="value(id)")

if [[ -n "$JOB_IDS" ]]; then

    while IFS= read -r JOB_ID; do

        if [[ -n "$JOB_ID" ]]; then

            echo "Stopping Dataflow job: $JOB_ID"

            # Cancel requests termination of the Dataflow job.
            # The job may take some time to reach a terminal state.

            gcloud dataflow jobs cancel "$JOB_ID" \
                --project="$PROJECT_ID" \
                --region="$REGION"

        fi

    done <<< "$JOB_IDS"

    echo "Dataflow cancellation requests submitted."

else

    echo "No active Dataflow jobs found."

fi


# ==========================================================
# 9. DELETE CLOUD RUN SERVICE
# ==========================================================

echo ""
echo "Checking Cloud Run service..."

if gcloud run services describe "$SERVICE_NAME" 
    --region="$REGION" 
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    echo "Cloud Run service found. Deleting..."

    gcloud run services delete "$SERVICE_NAME" \
        --region="$REGION" \
        --project="$PROJECT_ID" \
        --quiet

    echo "Cloud Run service deleted."

else

    echo "Cloud Run service does not exist."

fi


# ==========================================================
# 10. DELETE PUB/SUB SUBSCRIPTION
# ==========================================================

echo ""
echo "Checking Pub/Sub subscription..."

if gcloud pubsub subscriptions describe "$SUBSCRIPTION_NAME" 
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    echo "Pub/Sub subscription found. Deleting..."

    gcloud pubsub subscriptions delete "$SUBSCRIPTION_NAME" \
        --project="$PROJECT_ID" \
        --quiet

    echo "Pub/Sub subscription deleted."

else

    echo "Pub/Sub subscription does not exist."

fi


# ==========================================================
# 11. DELETE PUB/SUB TOPIC
# ==========================================================

echo ""
echo "Checking Pub/Sub topic..."

if gcloud pubsub topics describe "$TOPIC_NAME" 
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    echo "Pub/Sub topic found. Deleting..."

    gcloud pubsub topics delete "$TOPIC_NAME" \
        --project="$PROJECT_ID" \
        --quiet

    echo "Pub/Sub topic deleted."

else

    echo "Pub/Sub topic does not exist."

fi


# ==========================================================
# 12. DELETE PUB/SUB SCHEMA
# ==========================================================

echo ""
echo "Checking Pub/Sub schema..."

if gcloud pubsub schemas describe "$SCHEMA_NAME" 
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    echo "Pub/Sub schema found. Deleting..."

    gcloud pubsub schemas delete "$SCHEMA_NAME" \
        --project="$PROJECT_ID" \
        --quiet

    echo "Pub/Sub schema deleted."

else

    echo "Pub/Sub schema does not exist."

fi


# ==========================================================
# 13. DELETE ARTIFACT REGISTRY REPOSITORY
# ==========================================================

echo ""
echo "Checking Artifact Registry repository..."

if gcloud artifacts repositories describe "$REPOSITORY_NAME" 
    --location="$REGION" 
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    echo "Artifact Registry repository found. Deleting..."

    # Deleting the repository also deletes its stored images.

    gcloud artifacts repositories delete "$REPOSITORY_NAME" \
        --location="$REGION" \
        --project="$PROJECT_ID" \
        --quiet

    echo "Artifact Registry repository deleted."

else

    echo "Artifact Registry repository does not exist."

fi


# ==========================================================
# 14. OPTIONAL: DELETE CLOUD STORAGE BUCKET
# ==========================================================

echo ""
echo "=========================================="
echo "OPTIONAL CLOUD STORAGE CLEANUP"
echo "=========================================="

echo "Bucket: gs://$BUCKET_NAME"

echo "WARNING: Deleting this bucket removes its stored objects."
echo "Make sure you no longer need the batch files or other data."

read -r -p "Delete the GCS bucket and ALL its contents? (yes/no): " DELETE_BUCKET


# Only the exact lowercase response "yes" enables deletion.

if [[ "$DELETE_BUCKET" == "yes" ]]; then

    echo ""
    echo "Checking Cloud Storage bucket..."

    if gcloud storage buckets describe \
        "gs://$BUCKET_NAME" >/dev/null 2>&1; then

        echo "Bucket found."

        # Request another confirmation before deleting its contents.

        read -r -p "Confirm permanent bucket cleanup by typing DELETE: " CONFIRM_BUCKET

        if [[ "$CONFIRM_BUCKET" == "DELETE" ]]; then

            echo "Deleting bucket contents..."

            # --recursive = Remove objects under the bucket URI.
            # This does not mean that retention or soft-delete
            # settings are bypassed.

            gcloud storage rm \
                --recursive \
                "gs://$BUCKET_NAME/**"

            echo "Deleting Cloud Storage bucket..."

            gcloud storage buckets delete \
                "gs://$BUCKET_NAME" \
                --quiet

            echo "Cloud Storage bucket deletion requested."

        else

            echo "Bucket deletion cancelled."

        fi

    else

        echo "Cloud Storage bucket does not exist."

    fi

else

    echo "Cloud Storage bucket retained."

fi


# ==========================================================
# 15. RETAINED RESOURCES
# ==========================================================

echo ""
echo "=========================================="
echo "RETAINED GCP RESOURCES"
echo "=========================================="

echo "The following resources were intentionally retained:"
echo "1. BigQuery datasets and tables."
echo "2. Dataplex lake, zones, and assets."
echo "3. BigLake Cloud Resource Connection."
echo "4. Other resources not explicitly handled by this script."


# ==========================================================
# 16. CLEANUP COMPLETION
# ==========================================================

echo ""
echo "=========================================="
echo "GCP CLEANUP PROCESS COMPLETED"
echo "=========================================="

echo "Dataflow active jobs checked."
echo "Cloud Run service checked."
echo "Pub/Sub subscription checked."
echo "Pub/Sub topic checked."
echo "Pub/Sub schema checked."
echo "Artifact Registry repository checked."
echo "Cloud Storage bucket handled according to your choice."

echo ""
echo "NOTE:"
echo "Dataflow cancellation requests may take time to complete."
echo "Verify the resource status in Google Cloud Console."
echo "BigQuery and Dataplex resources were retained."

echo ""
echo "=========================================="
echo "CLEANUP SCRIPT FINISHED"
echo "=========================================="