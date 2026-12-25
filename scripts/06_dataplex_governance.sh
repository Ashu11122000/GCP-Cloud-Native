#!/bin/bash
# #!/bin/bash = Shebang: tells the operating system to execute this script using Bash.

set -e
# set = Configure Bash behavior.
# -e = Exit the script when an eligible command fails.
# Purpose: Prevent the script from continuing after an important error.

# Execute this message when an eligible command fails.
# trap = Register an action for an event.
# '...' = Commands to execute when the event occurs.
# $LINENO = Line number where the failure occurred.
# ERR = Error event.
trap 'echo "ERROR: Script failed near line $LINENO. Check the command above."' ERR


# ==========================================================
# 1. GCP CONFIGURATION
# ==========================================================

# PROJECT_ID = Variable name.
# "bigquery-practice-lab" = Your Google Cloud project ID.
PROJECT_ID="bigquery-practice-lab"

# REGION = Variable name for the GCP region.
# "us-central1" = Region where Dataplex resources will be created.
REGION="us-central1"

# LAKE_NAME = Name of the Dataplex lake.
# A lake is a logical container that organizes data assets.
LAKE_NAME="orders-governance-lake"

# RAW_ZONE = Name of the raw data zone.
# This zone organizes incoming and unprocessed data assets.
RAW_ZONE="raw-zone"

# CURATED_ZONE = Name of the curated data zone.
# This zone organizes processed and analytics-ready data assets.
CURATED_ZONE="curated-zone"

# BUCKET_NAME = Name of the existing Cloud Storage bucket.
BUCKET_NAME="bigquery-practice-lab-data-lake"

# RAW_DATASET = Name of the existing raw BigQuery dataset.
RAW_DATASET="raw"

# PROCESSED_DATASET = Name of the existing processed BigQuery dataset.
PROCESSED_DATASET="processed"

# REPORTING_DATASET = Name of the existing reporting BigQuery dataset.
REPORTING_DATASET="reporting"


# ==========================================================
# 2. STARTING MESSAGE
# ==========================================================

# echo = Print a message in the terminal.
echo "=========================================="
echo "Starting Dataplex Governance Setup"
echo "=========================================="


# ==========================================================
# 3. SET ACTIVE GCP PROJECT
# ==========================================================

# gcloud = Google Cloud command-line tool.
# config = Manage local gcloud configuration.
# set = Set a configuration value.
# project = Select the active GCP project.
# "$PROJECT_ID" = Read the value stored in the PROJECT_ID variable.
gcloud config set project "$PROJECT_ID"


# ==========================================================
# 4. ENABLE DATAPLEX API
# ==========================================================

echo "Enabling Dataplex API..."

# services = Manage Google Cloud APIs and services.
# enable = Enable the specified API.
# dataplex.googleapis.com = Official Dataplex API identifier.
# \ = Continue the same command on the next line.
# --project = Specify which GCP project should receive the API.
# "$PROJECT_ID" = Use the configured project ID.
gcloud services enable dataplex.googleapis.com \
    --project="$PROJECT_ID"


# ==========================================================
# 5. CREATE DATAPLEX LAKE
# ==========================================================

echo "Checking Dataplex lake..."

# if = Start a conditional statement.
# ! = Reverse the command's success/failure result.
# gcloud dataplex lakes describe = Check whether the lake exists.
# "$LAKE_NAME" = Name of the lake to check.
# --location = Location of the Dataplex lake.
# --project = GCP project containing the lake.
# > /dev/null = Hide normal command output.
# 2>&1 = Redirect error output to the same destination as normal output.
# then = Execute the following block if the condition is TRUE.
#
# If the lake cannot be described, the script attempts to create it.

if ! gcloud dataplex lakes describe "$LAKE_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID" > /dev/null 2>&1; then

    echo "Creating Dataplex lake..."

    # dataplex = Access Dataplex resources.
    # lakes = Work with lake resources.
    # create = Create a new lake.
    # "$LAKE_NAME" = Name of the new lake.
    # --location = Region where the lake will be created.
    # --display-name = Human-readable name shown in the console.
    # --description = Explain the purpose of the lake.
    # --project = Specify the GCP project.
    gcloud dataplex lakes create "$LAKE_NAME" \
        --location="$REGION" \
        --display-name="Orders Governance Lake" \
        --description="Dataplex lake for the order data platform" \
        --project="$PROJECT_ID"

else

    # else = Execute this block when the lake already exists.
    echo "Dataplex lake already exists."

# fi = End the if/else conditional statement.
fi


# ==========================================================
# 6. CREATE RAW ZONE
# ==========================================================

echo "Checking raw zone..."

# zones describe = Check whether the specified zone exists.
# --lake = Identify the parent lake.
# --location = Identify the lake's region.
# --project = Identify the GCP project.
if ! gcloud dataplex zones describe "$RAW_ZONE" \
    --lake="$LAKE_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID" > /dev/null 2>&1; then

    echo "Creating raw zone..."

    # zones create = Create a new Dataplex zone.
    # "$RAW_ZONE" = Name of the new zone.
    # --lake = Attach this zone to the specified lake.
    # --location = Region of the lake and zone.
    # --display-name = Readable zone name.
    # --description = Explain what type of data belongs here.
    # --resource-location-type=SINGLE_REGION = Assets must be in one region.
    # --type=RAW = Identify this as a raw data zone.
    # --discovery-enabled = Enable metadata discovery for the zone.
    # --project = GCP project where the resource is created.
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

    echo "Raw zone already exists."

fi


# ==========================================================
# 7. CREATE CURATED ZONE
# ==========================================================

echo "Checking curated zone..."

# Check whether the curated zone already exists.
if ! gcloud dataplex zones describe "$CURATED_ZONE" \
    --lake="$LAKE_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID" > /dev/null 2>&1; then

    echo "Creating curated zone..."

    # Create the curated zone inside the existing lake.
    # --type=CURATED = Mark the zone as a curated data zone.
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

    echo "Curated zone already exists."

fi


# ==========================================================
# 8. REGISTER CLOUD STORAGE BUCKET AS DATAPLEX ASSET
# ==========================================================

echo "Registering Cloud Storage bucket..."

# assets describe = Check whether this asset is already registered.
# "orders-raw-bucket" = Dataplex asset ID, not the bucket name.
# --lake = Parent Dataplex lake.
# --zone = Zone where the asset will be registered.
# --location = Dataplex resource location.
# --project = GCP project.
if ! gcloud dataplex assets describe "orders-raw-bucket" \
    --lake="$LAKE_NAME" \
    --zone="$RAW_ZONE" \
    --location="$REGION" \
    --project="$PROJECT_ID" > /dev/null 2>&1; then

    echo "Creating Cloud Storage asset..."

    # assets create = Register an existing cloud resource in Dataplex.
    # "orders-raw-bucket" = New Dataplex asset ID.
    # --resource-type=STORAGE_BUCKET = Resource being registered is a bucket.
    # --resource-name = Full GCP resource path of the bucket.
    # projects/$PROJECT_ID/buckets/$BUCKET_NAME = Project and bucket identity.
    # --resource-read-access-mode=DIRECT = Access data directly through storage APIs.
    # --discovery-enabled = Enable metadata discovery for this asset.
    # --project = GCP project.
    gcloud dataplex assets create "orders-raw-bucket" \
        --lake="$LAKE_NAME" \
        --zone="$RAW_ZONE" \
        --location="$REGION" \
        --resource-type=STORAGE_BUCKET \
        --resource-name="projects/$PROJECT_ID/buckets/$BUCKET_NAME" \
        --resource-read-access-mode=DIRECT \
        --discovery-enabled \
        --project="$PROJECT_ID"

else

    echo "Cloud Storage asset already exists."

fi


# ==========================================================
# 9. REGISTER RAW BIGQUERY DATASET
# ==========================================================

echo "Registering raw BigQuery dataset..."

# Check whether the raw BigQuery asset is already registered.
if ! gcloud dataplex assets describe "orders-raw-bq" \
    --lake="$LAKE_NAME" \
    --zone="$RAW_ZONE" \
    --location="$REGION" \
    --project="$PROJECT_ID" > /dev/null 2>&1; then

    echo "Creating raw BigQuery asset..."

    # Register the existing raw BigQuery dataset in the raw zone.
    # "orders-raw-bq" = Dataplex asset ID.
    # --resource-type=BIGQUERY_DATASET = Resource is a BigQuery dataset.
    # --resource-name = Full GCP resource path of the dataset.
    # --resource-read-access-mode=MANAGED = Access through managed BigQuery APIs.
    # --discovery-enabled = Enable metadata discovery.
    gcloud dataplex assets create "orders-raw-bq" \
        --lake="$LAKE_NAME" \
        --zone="$RAW_ZONE" \
        --location="$REGION" \
        --resource-type=BIGQUERY_DATASET \
        --resource-name="projects/$PROJECT_ID/datasets/$RAW_DATASET" \
        --resource-read-access-mode=MANAGED \
        --discovery-enabled \
        --project="$PROJECT_ID"

else

    echo "Raw BigQuery asset already exists."

fi


# ==========================================================
# 10. REGISTER PROCESSED BIGQUERY DATASET
# ==========================================================

echo "Registering processed BigQuery dataset..."

# Check whether the processed dataset is already registered.
if ! gcloud dataplex assets describe "orders-processed-bq" \
    --lake="$LAKE_NAME" \
    --zone="$CURATED_ZONE" \
    --location="$REGION" \
    --project="$PROJECT_ID" > /dev/null 2>&1; then

    echo "Creating processed BigQuery asset..."

    # Register the processed dataset in the curated zone.
    # "$PROCESSED_DATASET" = Existing processed BigQuery dataset.
    gcloud dataplex assets create "orders-processed-bq" \
        --lake="$LAKE_NAME" \
        --zone="$CURATED_ZONE" \
        --location="$REGION" \
        --resource-type=BIGQUERY_DATASET \
        --resource-name="projects/$PROJECT_ID/datasets/$PROCESSED_DATASET" \
        --resource-read-access-mode=MANAGED \
        --discovery-enabled \
        --project="$PROJECT_ID"

else

    echo "Processed BigQuery asset already exists."

fi


# ==========================================================
# 11. REGISTER REPORTING BIGQUERY DATASET
# ==========================================================

echo "Registering reporting BigQuery dataset..."

# Check whether the reporting dataset is already registered.
if ! gcloud dataplex assets describe "orders-reporting-bq" \
    --lake="$LAKE_NAME" \
    --zone="$CURATED_ZONE" \
    --location="$REGION" \
    --project="$PROJECT_ID" > /dev/null 2>&1; then

    echo "Creating reporting BigQuery asset..."

    # Register the reporting dataset in the curated zone.
    # Reporting contains analytics-ready data and reporting views.
    gcloud dataplex assets create "orders-reporting-bq" \
        --lake="$LAKE_NAME" \
        --zone="$CURATED_ZONE" \
        --location="$REGION" \
        --resource-type=BIGQUERY_DATASET \
        --resource-name="projects/$PROJECT_ID/datasets/$REPORTING_DATASET" \
        --resource-read-access-mode=MANAGED \
        --discovery-enabled \
        --project="$PROJECT_ID"

else

    echo "Reporting BigQuery asset already exists."

fi


# ==========================================================
# 12. VERIFY DATAPLEX RESOURCES
# ==========================================================

echo "=========================================="
echo "Verifying Dataplex lake..."
echo "=========================================="

# lakes describe = Display details of the created lake.
gcloud dataplex lakes describe "$LAKE_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID"


# ----------------------------------------------------------
# VERIFY ZONES
# ----------------------------------------------------------

echo "Listing Dataplex zones..."

# zones list = Display all zones belonging to this lake.
gcloud dataplex zones list \
    --lake="$LAKE_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID"


# ----------------------------------------------------------
# VERIFY RAW ZONE ASSETS
# ----------------------------------------------------------

echo "Listing raw zone assets..."

# assets list = Display assets registered inside the raw zone.
gcloud dataplex assets list \
    --lake="$LAKE_NAME" \
    --zone="$RAW_ZONE" \
    --location="$REGION" \
    --project="$PROJECT_ID"


# ----------------------------------------------------------
# VERIFY CURATED ZONE ASSETS
# ----------------------------------------------------------

echo "Listing curated zone assets..."

# Display assets registered inside the curated zone.
gcloud dataplex assets list \
    --lake="$LAKE_NAME" \
    --zone="$CURATED_ZONE" \
    --location="$REGION" \
    --project="$PROJECT_ID"


# ==========================================================
# 13. COMPLETION MESSAGE
# ==========================================================

echo "=========================================="
echo "DATAPLEX GOVERNANCE SETUP COMPLETED"
echo "=========================================="

# End of the Bash script.