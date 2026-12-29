
#!/bin/bash

# ==========================================================
# PURPOSE:
# Configure Dataplex governance for the orders data platform.
#
# This script:
# 1. Configures Google Cloud authentication.
# 2. Enables the Dataplex API.
# 3. Creates a Dataplex lake.
# 4. Creates raw and curated zones.
# 5. Registers the Cloud Storage bucket as a Dataplex asset.
# 6. Registers raw, processed and reporting BigQuery datasets.
# 7. Verifies the Dataplex resources.
#
# PROJECT:
# bigquery-practice-lab
#
# REGION:
# us-central1
# ==========================================================


# ==========================================================
# 0. SCRIPT EXECUTION SETTINGS
# ==========================================================

# Stop execution when an eligible command fails.
# -e = Exit when a command fails.
# -E = Allow ERR trap inheritance in functions and subshells.
# -u = Treat undefined variables as errors.
# -o pipefail = Fail a pipeline if any command in it fails.
set -Eeuo pipefail

# Display the line number when an unexpected command fails.
trap 'echo "ERROR: Script failed near line $LINENO. Check the command above."' ERR


# ==========================================================
# 1. FIND PROJECT ROOT AND CONFIGURE AUTHENTICATION
# ==========================================================

# Find the directory containing this script.
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

# Move one directory above scripts/ to find the project root.
PROJECT_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"

# Change the current working directory to the project root.
cd "$PROJECT_ROOT"

# Define the Windows Google Cloud configuration directory.
WINDOWS_GCLOUD_CONFIG="/mnt/c/Users/Ashish/AppData/Roaming/gcloud"

# Check whether the Windows Google Cloud configuration exists.
if [[ -d "$WINDOWS_GCLOUD_CONFIG" ]]; then

    # Use the existing Windows Google Cloud authentication.
    export CLOUDSDK_CONFIG="$WINDOWS_GCLOUD_CONFIG"

    echo "Using Windows Google Cloud authentication."

else

    # Use the default Google Cloud configuration.
    echo "Using the default Google Cloud authentication."

fi


# ==========================================================
# 2. GCP CONFIGURATION
# ==========================================================

# Store the Google Cloud project ID.
PROJECT_ID="bigquery-practice-lab"

# Store the GCP region.
REGION="us-central1"

# Store the Dataplex lake name.
# A lake is a logical container that organizes data assets.
LAKE_NAME="orders-governance-lake"

# Store the raw zone name.
# This zone contains incoming and unprocessed data.
RAW_ZONE="raw-zone"

# Store the curated zone name.
# This zone contains processed and analytics-ready data.
CURATED_ZONE="curated-zone"

# Store the existing Cloud Storage bucket name.
BUCKET_NAME="bigquery-practice-lab-data-lake"

# Store the existing raw BigQuery dataset name.
RAW_DATASET="raw"

# Store the existing processed BigQuery dataset name.
PROCESSED_DATASET="processed"

# Store the existing reporting BigQuery dataset name.
REPORTING_DATASET="reporting"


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
echo "Starting Dataplex Governance Setup"
echo "=========================================="

echo "Project: $PROJECT_ID"
echo "Region: $REGION"
echo "Lake: $LAKE_NAME"


# ==========================================================
# 4. CHECK REQUIRED COMMAND-LINE TOOLS
# ==========================================================

# Check whether Google Cloud CLI is installed.
if ! command -v gcloud >/dev/null 2>&1; then

    echo "ERROR: Google Cloud CLI (gcloud) is not installed."
    exit 1

fi

# Check whether BigQuery CLI is installed.
if ! command -v bq >/dev/null 2>&1; then

    echo "ERROR: BigQuery CLI (bq) is not installed."
    exit 1

fi

# Display a message when both commands are available.
echo "Required command-line tools are available."


# ==========================================================
# 5. CHECK GCP AUTHENTICATION AND PROJECT ACCESS
# ==========================================================

# Retrieve the currently active authenticated Google account.
ACTIVE_ACCOUNT="$(gcloud auth list \
    --filter="status:ACTIVE" \
    --format="value(account)")"

# Check whether an active Google account exists.
if [[ -z "$ACTIVE_ACCOUNT" ]]; then

    echo "ERROR: No active GCP account found."
    echo "Run: gcloud auth login"
    exit 1

fi

# Verify that the authenticated account can access the project.
gcloud projects describe "$PROJECT_ID" >/dev/null

# Set the active GCP project.
gcloud config set project "$PROJECT_ID" >/dev/null

# Set the default Compute Engine region.
gcloud config set compute/region "$REGION" >/dev/null

# Display authentication details.
echo "Authenticated account: $ACTIVE_ACCOUNT"
echo "Active GCP project: $PROJECT_ID"


# ==========================================================
# 6. VERIFY EXISTING CLOUD RESOURCES
# ==========================================================

echo "Checking existing Cloud Storage and BigQuery resources..."

# Verify that the Cloud Storage bucket exists.
gcloud storage buckets describe "gs://$BUCKET_NAME" \
    --project="$PROJECT_ID" >/dev/null

# Verify that the raw BigQuery dataset exists.
bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show --dataset "$PROJECT_ID:$RAW_DATASET" >/dev/null

# Verify that the processed BigQuery dataset exists.
bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show --dataset "$PROJECT_ID:$PROCESSED_DATASET" >/dev/null

# Verify that the reporting BigQuery dataset exists.
bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show --dataset "$PROJECT_ID:$REPORTING_DATASET" >/dev/null

# Display a message when the required resources are available.
echo "Cloud Storage bucket and BigQuery datasets are available."


# ==========================================================
# 7. ENABLE DATAPLEX API
# ==========================================================

echo "Enabling Dataplex API..."

# Enable the Dataplex API in the selected project.
#
# services = Manage Google Cloud APIs.
# enable = Enable the specified API.
# dataplex.googleapis.com = Dataplex API identifier.
# --project = Specify the GCP project.
gcloud services enable dataplex.googleapis.com \
    --project="$PROJECT_ID"

# Display a message after enabling the API.
echo "Dataplex API is enabled."


# ==========================================================
# 8. CREATE DATAPLEX LAKE
# ==========================================================

echo "Checking Dataplex lake..."

# Check whether the Dataplex lake already exists.
if ! gcloud dataplex lakes describe "$LAKE_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    echo "Creating Dataplex lake..."

    # Create the Dataplex lake.
    #
    # lakes create = Create a new Dataplex lake.
    # LAKE_NAME = Name of the lake.
    # --location = Region where the lake is created.
    # --display-name = Human-readable lake name.
    # --description = Explain the lake's purpose.
    # --project = GCP project.
    gcloud dataplex lakes create "$LAKE_NAME" \
        --location="$REGION" \
        --display-name="Orders Governance Lake" \
        --description="Dataplex lake for the orders data platform" \
        --project="$PROJECT_ID"

else

    # The lake already exists, so do not create it again.
    echo "Dataplex lake already exists."

fi


# ==========================================================
# 9. CREATE RAW ZONE
# ==========================================================

echo "Checking raw zone..."

# Check whether the raw zone already exists.
if ! gcloud dataplex zones describe "$RAW_ZONE" \
    --lake="$LAKE_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    echo "Creating raw zone..."

    # Create the raw zone inside the Dataplex lake.
    #
    # --lake = Parent Dataplex lake.
    # --location = Region of the lake.
    # --display-name = Human-readable zone name.
    # --description = Purpose of the raw zone.
    # --resource-location-type=SINGLE_REGION = Assets use a single region.
    # --type=RAW = Identify this as a raw data zone.
    # --discovery-enabled = Enable metadata discovery.
    gcloud dataplex zones create "$RAW_ZONE" \
        --lake="$LAKE_NAME" \
        --location="$REGION" \
        --display-name="Raw Zone" \
        --description="Zone for incoming and unprocessed data" \
        --resource-location-type=SINGLE_REGION \
        --type=RAW \
        --discovery-enabled \
        --project="$PROJECT_ID"

else

    # The raw zone already exists.
    echo "Raw zone already exists."

fi


# ==========================================================
# 10. CREATE CURATED ZONE
# ==========================================================

echo "Checking curated zone..."

# Check whether the curated zone already exists.
if ! gcloud dataplex zones describe "$CURATED_ZONE" \
    --lake="$LAKE_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    echo "Creating curated zone..."

    # Create the curated zone inside the Dataplex lake.
    #
    # --type=CURATED = Identify this as an analytics-ready data zone.
    # Other options have the same meaning as in the raw zone.
    gcloud dataplex zones create "$CURATED_ZONE" \
        --lake="$LAKE_NAME" \
        --location="$REGION" \
        --display-name="Curated Zone" \
        --description="Zone for processed and analytics-ready data" \
        --resource-location-type=SINGLE_REGION \
        --type=CURATED \
        --discovery-enabled \
        --project="$PROJECT_ID"

else

    # The curated zone already exists.
    echo "Curated zone already exists."

fi


# ==========================================================
# 11. REGISTER CLOUD STORAGE BUCKET AS DATAPLEX ASSET
# ==========================================================

echo "Checking Cloud Storage Dataplex asset..."

# Check whether the Cloud Storage asset already exists.
if ! gcloud dataplex assets describe "$GCS_ASSET_ID" \
    --lake="$LAKE_NAME" \
    --zone="$RAW_ZONE" \
    --location="$REGION" \
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    echo "Registering Cloud Storage bucket..."

    # Register the existing Cloud Storage bucket as a Dataplex asset.
    #
    # ASSET_ID = Dataplex asset identifier.
    # --resource-type=STORAGE_BUCKET = Resource is a Cloud Storage bucket.
    # --resource-name = Full resource path of the bucket.
    # --resource-read-access-mode=DIRECT = Access through storage APIs.
    # --discovery-enabled = Enable metadata discovery.
    gcloud dataplex assets create "$GCS_ASSET_ID" \
        --lake="$LAKE_NAME" \
        --zone="$RAW_ZONE" \
        --location="$REGION" \
        --resource-type=STORAGE_BUCKET \
        --resource-name="projects/$PROJECT_ID/buckets/$BUCKET_NAME" \
        --resource-read-access-mode=DIRECT \
        --discovery-enabled \
        --project="$PROJECT_ID"

else

    # The Cloud Storage asset already exists.
    echo "Cloud Storage Dataplex asset already exists."

fi


# ==========================================================
# 12. REGISTER RAW BIGQUERY DATASET
# ==========================================================

echo "Checking raw BigQuery Dataplex asset..."

# Check whether the raw BigQuery asset already exists.
if ! gcloud dataplex assets describe "$RAW_BQ_ASSET_ID" \
    --lake="$LAKE_NAME" \
    --zone="$RAW_ZONE" \
    --location="$REGION" \
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    echo "Registering raw BigQuery dataset..."

    # Register the raw BigQuery dataset in the raw zone.
    #
    # --resource-type=BIGQUERY_DATASET = Resource is a BigQuery dataset.
    # --resource-name = Full resource path of the dataset.
    # --resource-read-access-mode=MANAGED = Access through BigQuery APIs.
    # --discovery-enabled = Enable metadata discovery.
    gcloud dataplex assets create "$RAW_BQ_ASSET_ID" \
        --lake="$LAKE_NAME" \
        --zone="$RAW_ZONE" \
        --location="$REGION" \
        --resource-type=BIGQUERY_DATASET \
        --resource-name="projects/$PROJECT_ID/datasets/$RAW_DATASET" \
        --resource-read-access-mode=MANAGED \
        --discovery-enabled \
        --project="$PROJECT_ID"

else

    # The raw BigQuery asset already exists.
    echo "Raw BigQuery Dataplex asset already exists."

fi


# ==========================================================
# 13. REGISTER PROCESSED BIGQUERY DATASET
# ==========================================================

echo "Checking processed BigQuery Dataplex asset..."

# Check whether the processed BigQuery asset already exists.
if ! gcloud dataplex assets describe "$PROCESSED_BQ_ASSET_ID" \
    --lake="$LAKE_NAME" \
    --zone="$CURATED_ZONE" \
    --location="$REGION" \
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    echo "Registering processed BigQuery dataset..."

    # Register the processed BigQuery dataset in the curated zone.
    gcloud dataplex assets create "$PROCESSED_BQ_ASSET_ID" \
        --lake="$LAKE_NAME" \
        --zone="$CURATED_ZONE" \
        --location="$REGION" \
        --resource-type=BIGQUERY_DATASET \
        --resource-name="projects/$PROJECT_ID/datasets/$PROCESSED_DATASET" \
        --resource-read-access-mode=MANAGED \
        --discovery-enabled \
        --project="$PROJECT_ID"

else

    # The processed BigQuery asset already exists.
    echo "Processed BigQuery Dataplex asset already exists."

fi


# ==========================================================
# 14. REGISTER REPORTING BIGQUERY DATASET
# ==========================================================

echo "Checking reporting BigQuery Dataplex asset..."

# Check whether the reporting BigQuery asset already exists.
if ! gcloud dataplex assets describe "$REPORTING_BQ_ASSET_ID" \
    --lake="$LAKE_NAME" \
    --zone="$CURATED_ZONE" \
    --location="$REGION" \
    --project="$PROJECT_ID" >/dev/null 2>&1; then

    echo "Registering reporting BigQuery dataset..."

    # Register the reporting BigQuery dataset in the curated zone.
    #
    # Reporting contains analytics-ready data and reporting views.
    gcloud dataplex assets create "$REPORTING_BQ_ASSET_ID" \
        --lake="$LAKE_NAME" \
        --zone="$CURATED_ZONE" \
        --location="$REGION" \
        --resource-type=BIGQUERY_DATASET \
        --resource-name="projects/$PROJECT_ID/datasets/$REPORTING_DATASET" \
        --resource-read-access-mode=MANAGED \
        --discovery-enabled \
        --project="$PROJECT_ID"

else

    # The reporting BigQuery asset already exists.
    echo "Reporting BigQuery Dataplex asset already exists."

fi


# ==========================================================
# 15. VERIFY DATAPLEX LAKE
# ==========================================================

echo "=========================================="
echo "Verifying Dataplex lake..."
echo "=========================================="

# Display the details of the Dataplex lake.
gcloud dataplex lakes describe "$LAKE_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID"


# ==========================================================
# 16. VERIFY DATAPLEX ZONES
# ==========================================================

echo "=========================================="
echo "Listing Dataplex zones..."
echo "=========================================="

# List all zones belonging to the Dataplex lake.
gcloud dataplex zones list \
    --lake="$LAKE_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID"


# ==========================================================
# 17. VERIFY RAW ZONE ASSETS
# ==========================================================

echo "=========================================="
echo "Listing raw zone assets..."
echo "=========================================="

# Display all assets registered inside the raw zone.
gcloud dataplex assets list \
    --lake="$LAKE_NAME" \
    --zone="$RAW_ZONE" \
    --location="$REGION" \
    --project="$PROJECT_ID"


# ==========================================================
# 18. VERIFY CURATED ZONE ASSETS
# ==========================================================

echo "=========================================="
echo "Listing curated zone assets..."
echo "=========================================="

# Display all assets registered inside the curated zone.
gcloud dataplex assets list \
    --lake="$LAKE_NAME" \
    --zone="$CURATED_ZONE" \
    --location="$REGION" \
    --project="$PROJECT_ID"


# ==========================================================
# 19. COMPLETION MESSAGE
# ==========================================================

echo "=========================================="
echo "DATAPLEX GOVERNANCE SETUP COMPLETED"
echo "=========================================="

# Display the GCP project.
echo "Project: $PROJECT_ID"

# Display the Dataplex lake.
echo "Dataplex lake: $LAKE_NAME"

# Display the raw zone.
echo "Raw zone: $RAW_ZONE"

# Display the curated zone.
echo "Curated zone: $CURATED_ZONE"

# Display the Cloud Storage bucket.
echo "Cloud Storage bucket: gs://$BUCKET_NAME"

# Display the raw BigQuery dataset.
echo "Raw BigQuery dataset: $RAW_DATASET"

# Display the processed BigQuery dataset.
echo "Processed BigQuery dataset: $PROCESSED_DATASET"

# Display the reporting BigQuery dataset.
echo "Reporting BigQuery dataset: $REPORTING_DATASET"

echo "=========================================="
echo "Dataplex governance verification finished."
echo "=========================================="

# End of the Bash script.
