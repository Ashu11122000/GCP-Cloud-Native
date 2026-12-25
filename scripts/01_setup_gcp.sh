
#!/bin/bash

# ============================================================
# FILE: 01_gcp_setup.sh
# PROJECT: GCP Cloud-Native Data Platform
#
# PURPOSE:
# Prepare the Google Cloud project for the data platform.
#
# RESPONSIBILITIES:
# 1. Check Google Cloud SDK installation.
# 2. Verify Google Cloud authentication.
# 3. Configure the active GCP project.
# 4. Configure the default deployment region.
# 5. Verify that the selected project is accessible.
# 6. Enable the required Google Cloud APIs.
# 7. Verify that the APIs are enabled successfully.
#
# IMPORTANT:
# This script does not create buckets, datasets, topics,
# Cloud Run services, or Dataflow jobs.
#
# It enables APIs and updates your local gcloud configuration.
# ============================================================


# ============================================================
# STEP 1: ENABLE SCRIPT SAFETY SETTINGS
# ============================================================

# Stop the script immediately if a command returns an error.
set -e

# Treat unset variables as errors.
set -u

# Make pipelines fail if any command inside them fails.
set -o pipefail

# Display an error message if any command fails.
trap 'echo "ERROR: Script failed near line $LINENO. Check the command above."' ERR


# ============================================================
# STEP 2: DEFINE GCP PROJECT CONFIGURATION
# ============================================================

# Store your Google Cloud project ID.
PROJECT_ID="bigquery-practice-lab"

# Define the primary Google Cloud deployment region.
REGION="us-central1"

# Display the beginning of the setup process.
echo "============================================================"
echo "Starting GCP Cloud-Native Data Platform setup..."
echo "============================================================"

# Display the selected project and region.
echo "Project ID: $PROJECT_ID"
echo "Region:     $REGION"


# ============================================================
# STEP 3: VERIFY GOOGLE CLOUD SDK INSTALLATION
# ============================================================

# Check whether the gcloud command is available.
# If it is missing, stop the script.

# command -v cloud - checks whether the gcloud command exists and can be found in system's path
# >/dev/null - Hides normal output
# 2>&1 Redirects error output to the same destination as normal output, so it is also hidden
# then - Executes the following commands if the condition is true
if ! command -v gcloud >/dev/null 2>&1; then

    echo "ERROR: Google Cloud CLI (gcloud) is not installed."
    echo "Install Google Cloud CLI before running this script."

    exit 1

#fi marks the end of an if condition is Bash
fi

# Display the installed Google Cloud SDK version.
gcloud --version


# ============================================================
# STEP 4: VERIFY GOOGLE CLOUD AUTHENTICATION
# ============================================================

# Check whether an authenticated Google Cloud account is currently active.
# The account value is stored internally and is not printed.

ACTIVE_ACCOUNT=$(
    gcloud auth list \
        --filter="status:ACTIVE" \
        --format="value(account)"
)

# Stop if no authenticated account is available.
# -z checks whether a string is empty in Bash.
if [[ -z "$ACTIVE_ACCOUNT" ]]; then

    echo "ERROR: No active Google Cloud account found."
    echo "Run: gcloud auth login"

    exit 1

fi

# Confirm authentication without displaying the account email.
echo "Google Cloud authentication verified."


# ============================================================
# STEP 5: VERIFY PROJECT ACCESS
# ============================================================

# Check whether the configured project exists and can be
# accessed using the currently authenticated account.

gcloud projects describe "$PROJECT_ID" >/dev/null

# Display successful project verification.
echo "GCP project access verified."


# ============================================================
# STEP 6: CONFIGURE ACTIVE GCP PROJECT
# ============================================================

# Set the specified project as the active project
# in the local Google Cloud CLI configuration.
#
# Future gcloud commands can use this project by default
# unless another project is explicitly provided.

gcloud config set project "$PROJECT_ID"


# ============================================================
# STEP 7: CONFIGURE DEFAULT GCP REGION
# ============================================================

# Configure the default Compute Engine region.
#
# This is a local gcloud configuration setting.
# It does not create resources in this region.

gcloud config set compute/region "$REGION"

# Configure the default Cloud Run deployment region.
#
# Cloud Run commands can use this region by default.

gcloud config set run/region "$REGION"


# ============================================================
# STEP 8: DEFINE REQUIRED GCP APIS
# ============================================================

# List the Google Cloud APIs required by the project.
#
# Each API enables a particular Google Cloud service.
#
# For example:
# storage.googleapis.com       -> Cloud Storage
# bigquery.googleapis.com      -> BigQuery
# pubsub.googleapis.com        -> Pub/Sub
# dataflow.googleapis.com      -> Dataflow
# run.googleapis.com           -> Cloud Run
# dlp.googleapis.com           -> Cloud DLP

REQUIRED_APIS=(

    # Cloud Storage API for storing Parquet and Avro files.
    "storage.googleapis.com"

    # BigQuery API for analytical storage and SQL processing.
    "bigquery.googleapis.com"

    # BigQuery Connections API for BigLake connections.
    "bigqueryconnection.googleapis.com"

    # Pub/Sub API for streaming order events.
    "pubsub.googleapis.com"

    # Dataflow API for Apache Beam stream processing.
    "dataflow.googleapis.com"

    # Cloud Run API for deploying the ingestion API.
    "run.googleapis.com"

    # Artifact Registry API for storing container images.
    "artifactregistry.googleapis.com"

    # Cloud Build API for building container images.
    "cloudbuild.googleapis.com"

    # Dataplex API for data governance and catalog metadata.
    "dataplex.googleapis.com"

    # Data Lineage API for tracking data movement.
    "datalineage.googleapis.com"

    # Cloud Logging API for application and pipeline logs.
    "logging.googleapis.com"

    # IAM API for identity and access management.
    "iam.googleapis.com"

    # Cloud DLP API for sensitive-data inspection.
    "dlp.googleapis.com"

    # Cloud Resource Manager API for project information.
    "cloudresourcemanager.googleapis.com"

    # Service Usage API for managing enabled services.
    "serviceusage.googleapis.com"

)


# ============================================================
# STEP 9: ENABLE REQUIRED GCP APIS
# ============================================================

# Display the APIs that will be enabled.
echo ""
echo "Enabling required Google Cloud APIs..."

# Enable all APIs listed in REQUIRED_APIS.
#
# --project specifies exactly which GCP project receives
# these API enablement changes.
#
# --quiet prevents interactive confirmation prompts.

gcloud services enable "${REQUIRED_APIS[@]}" \
    --project="$PROJECT_ID" \
    --quiet

# Display successful API enablement.
echo "Required API enablement command completed."


# ============================================================
# STEP 10: VERIFY ENABLED GCP APIS
# ============================================================

# Retrieve the list of APIs currently enabled in the project.
#
# Store the results in a variable for comparison.

ENABLED_APIS=$(
    gcloud services list \
        --enabled \
        --project="$PROJECT_ID" \
        --format="value(config.name)"
)

# Create a counter to track verification results.
FAILED_APIS=0

# Check each required API against the enabled API list.

echo ""
echo "Verifying required Google Cloud APIs..."

for API in "${REQUIRED_APIS[@]}"; do

    # Check whether the current API exists in the enabled list.
    # grep - searches for text or patterns
    # -F - Searches for fixed string
    # -x - Requires the entire line to match exactly
    # -q - Quiet mode: doesn't disolay matching text; only returns success or failure
    if grep -Fxq "$API" <<< "$ENABLED_APIS"; then

        # Display successful API verification.
        echo "[ENABLED] $API"

    else

        # Display an error if the API is missing.
        echo "[MISSING] $API"

        # Increase the failed API counter.
        FAILED_APIS=$((FAILED_APIS + 1))

    fi

done


# ============================================================
# STEP 11: VERIFY ACTIVE PROJECT CONFIGURATION
# ============================================================

# Display the currently configured GCP project.
echo ""
echo "Active GCP project:"

gcloud config get-value project

# Display the configured Compute Engine region.
echo ""
echo "Configured Compute region:"

gcloud config get-value compute/region

# Display the configured Cloud Run region.
echo ""
echo "Configured Cloud Run region:"

gcloud config get-value run/region


# ============================================================
# STEP 12: DISPLAY FINAL SETUP RESULT
# ============================================================

# Check whether all required APIs were verified.

if [[ "$FAILED_APIS" -eq 0 ]]; then

    echo ""
    echo "============================================================"
    echo "GCP PROJECT SETUP COMPLETED SUCCESSFULLY!"
    echo "============================================================"

    echo "Project ID: $PROJECT_ID"
    echo "Region:     $REGION"
    echo "APIs:       All required APIs enabled and verified."

else

    echo ""
    echo "============================================================"
    echo "GCP SETUP COMPLETED WITH API VERIFICATION ERRORS."
    echo "============================================================"

    echo "Number of missing APIs: $FAILED_APIS"

    # Return a failure exit status.
    exit 1

fi


# ============================================================
# END OF GCP PROJECT SETUP SCRIPT
# ============================================================
