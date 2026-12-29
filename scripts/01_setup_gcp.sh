#!/bin/bash

# ============================================================
# FILE: scripts/01_setup_gcp.sh
# PROJECT: GCP Cloud-Native Data Platform
#
# PURPOSE:
# Prepare the Google Cloud project for the data platform.
#
# RESPONSIBILITIES:
# 1. Configure the correct Google Cloud SDK environment.
# 2. Verify Google Cloud SDK installation.
# 3. Verify Google Cloud authentication.
# 4. Verify access to the selected GCP project.
# 5. Configure the active GCP project.
# 6. Configure default deployment regions.
# 7. Enable required Google Cloud APIs.
# 8. Verify that all required APIs are enabled.
#
# IMPORTANT:
# This script does not create:
# - Cloud Storage buckets
# - BigQuery datasets or tables
# - Pub/Sub topics or subscriptions
# - Cloud Run services
# - Dataflow jobs
#
# It enables APIs and updates local gcloud configuration.
#
# ENVIRONMENT:
# Windows PowerShell + WSL Bash + Google Cloud CLI
# ============================================================


# ============================================================
# STEP 1: CONFIGURE GOOGLE CLOUD SDK ENVIRONMENT
# ============================================================

# Windows Google Cloud configuration directory.
#
# Windows PowerShell stores your Google Cloud credentials
# under the Windows user's roaming application directory.
#
# WSL Bash uses a different HOME directory.
#
# Therefore, explicitly configure Bash to use the existing
# Windows Google Cloud configuration.

WINDOWS_GCLOUD_CONFIG="/mnt/c/Users/Ashish/AppData/Roaming/gcloud"

# Check whether the Windows Google Cloud configuration
# directory is accessible from WSL.

if [[ -d "$WINDOWS_GCLOUD_CONFIG" ]]; then

    # Tell Google Cloud CLI to use the Windows configuration.
    export CLOUDSDK_CONFIG="$WINDOWS_GCLOUD_CONFIG"

    echo "Using Windows Google Cloud configuration."

else

    # If the Windows configuration directory is unavailable,
    # preserve an explicitly configured CLOUDSDK_CONFIG.
    #
    # Otherwise, gcloud will use its default configuration.

    if [[ -n "${CLOUDSDK_CONFIG:-}" ]]; then

        echo "Using existing CLOUDSDK_CONFIG: $CLOUDSDK_CONFIG"

    else

        echo "Using default Google Cloud CLI configuration."

    fi

fi


# ============================================================
# STEP 2: ENABLE SCRIPT SAFETY SETTINGS
# ============================================================

# Stop the script when a command fails.
set -e

# Treat unset variables as errors.
set -u

# Make pipelines fail if any command inside them fails.
set -o pipefail

# Display an error message if a command fails.
trap 'echo "ERROR: Script failed near line $LINENO."; echo "Failed command: $BASH_COMMAND"' ERR


# ============================================================
# STEP 3: DEFINE GCP PROJECT CONFIGURATION
# ============================================================

# Google Cloud project ID.
PROJECT_ID="bigquery-practice-lab"

# Primary Google Cloud deployment region.
REGION="us-central1"

# Display setup information.
echo ""
echo "============================================================"
echo "Starting GCP Cloud-Native Data Platform setup..."
echo "============================================================"

echo "Project ID: $PROJECT_ID"
echo "Region:     $REGION"


# ============================================================
# STEP 4: VERIFY GOOGLE CLOUD SDK INSTALLATION
# ============================================================

# Check whether the gcloud command exists.
if ! command -v gcloud >/dev/null 2>&1; then

    echo "ERROR: Google Cloud CLI (gcloud) is not installed."
    echo "Install Google Cloud CLI before running this script."

    exit 1

fi

# Display the installed Google Cloud SDK version.
echo ""
echo "Google Cloud SDK version:"

gcloud --version


# ============================================================
# STEP 5: VERIFY GOOGLE CLOUD AUTHENTICATION
# ============================================================

# Retrieve the account configured in the active gcloud
# configuration.

ACTIVE_ACCOUNT=$(gcloud config get-value account 2>/dev/null)

# Check whether an account is configured.
#
# -z checks whether a string is empty.
# "(unset)" indicates that no account is configured.

if [[ -z "$ACTIVE_ACCOUNT" || "$ACTIVE_ACCOUNT" == "(unset)" ]]; then

    echo "ERROR: No Google Cloud account is configured."
    echo "Run: gcloud auth login"

    exit 1

fi

# Verify that the configured account has usable credentials.
#
# This command attempts to generate an access token.
#
# The token output is redirected because access tokens
# are sensitive credentials and must not be displayed.

if ! gcloud auth print-access-token >/dev/null 2>&1; then

    echo "ERROR: Google Cloud authentication failed."
    echo "Run: gcloud auth login"

    exit 1

fi

# Display the authenticated account without exposing
# any access token.

echo ""
echo "Google Cloud authentication verified."
echo "Authenticated account: $ACTIVE_ACCOUNT"


# ============================================================
# STEP 6: VERIFY GCP PROJECT ACCESS
# ============================================================

# Check whether the authenticated account can access
# the specified Google Cloud project.

gcloud projects describe "$PROJECT_ID" \
    --project="$PROJECT_ID" \
    >/dev/null

echo ""
echo "GCP project access verified."


# ============================================================
# STEP 7: CONFIGURE ACTIVE GCP PROJECT
# ============================================================

# Set the selected project as the active project
# in the current gcloud configuration.

gcloud config set project "$PROJECT_ID"


# ============================================================
# STEP 8: CONFIGURE DEFAULT GCP REGIONS
# ============================================================

# Configure the default Compute Engine region.

gcloud config set compute/region "$REGION"

# Configure the default Cloud Run deployment region.

gcloud config set run/region "$REGION"


# ============================================================
# STEP 9: DEFINE REQUIRED GOOGLE CLOUD APIS
# ============================================================

# These APIs are required by different components
# of the Cloud-Native Data Platform.

REQUIRED_APIS=(

    # Cloud Storage for Parquet and Avro batch files.
    "storage.googleapis.com"

    # BigQuery for analytical storage and SQL processing.
    "bigquery.googleapis.com"

    # BigQuery Connections for BigLake connectivity.
    "bigqueryconnection.googleapis.com"

    # Pub/Sub for streaming order events.
    "pubsub.googleapis.com"

    # Dataflow for Apache Beam stream processing.
    "dataflow.googleapis.com"

    # Cloud Run for the ingestion API.
    "run.googleapis.com"

    # Artifact Registry for container images.
    "artifactregistry.googleapis.com"

    # Cloud Build for container image builds.
    "cloudbuild.googleapis.com"

    # Dataplex for data governance and metadata.
    "dataplex.googleapis.com"

    # Data Lineage for tracking data movement.
    "datalineage.googleapis.com"

    # Cloud Logging for application and pipeline logs.
    "logging.googleapis.com"

    # IAM for identity and access management.
    "iam.googleapis.com"

    # Cloud DLP for sensitive-data inspection.
    "dlp.googleapis.com"

    # Cloud Resource Manager for project management.
    "cloudresourcemanager.googleapis.com"

    # Service Usage for managing Google Cloud APIs.
    "serviceusage.googleapis.com"

)


# ============================================================
# STEP 10: ENABLE REQUIRED GOOGLE CLOUD APIS
# ============================================================

echo ""
echo "============================================================"
echo "Enabling required Google Cloud APIs..."
echo "============================================================"

# Enable all APIs in the selected GCP project.
#
# "${REQUIRED_APIS[@]}" passes each API as a separate argument.
#
# --project selects the target GCP project.
#
# --quiet prevents interactive confirmation prompts.
#
# Already-enabled APIs do not need to be enabled again.

gcloud services enable "${REQUIRED_APIS[@]}" \
    --project="$PROJECT_ID" \
    --quiet

echo ""
echo "API enablement command completed successfully."


# ============================================================
# STEP 11: VERIFY ENABLED GOOGLE CLOUD APIS
# ============================================================

echo ""
echo "============================================================"
echo "Verifying required Google Cloud APIs..."
echo "============================================================"

# Retrieve all APIs currently enabled in the project.

ENABLED_APIS=$(
    gcloud services list \
        --enabled \
        --project="$PROJECT_ID" \
        --format="value(config.name)"
)

# Initialize the API verification counter.
FAILED_APIS=0

# Check every required API individually.

for API in "${REQUIRED_APIS[@]}"; do

    # grep -F searches for a fixed string.
    # -x requires the entire line to match.
    # -q suppresses normal output.

    if grep -Fxq "$API" <<< "$ENABLED_APIS"; then

        echo "[ENABLED] $API"

    else

        echo "[MISSING] $API"

        FAILED_APIS=$((FAILED_APIS + 1))

    fi

done


# ============================================================
# STEP 12: VERIFY ACTIVE GCP CONFIGURATION
# ============================================================

echo ""
echo "============================================================"
echo "Verifying GCP configuration..."
echo "============================================================"

# Retrieve the currently configured project.

CURRENT_PROJECT=$(gcloud config get-value project 2>/dev/null)

# Retrieve the configured Compute Engine region.

CURRENT_COMPUTE_REGION=$(gcloud config get-value compute/region 2>/dev/null)

# Retrieve the configured Cloud Run region.

CURRENT_RUN_REGION=$(gcloud config get-value run/region 2>/dev/null)


# Verify the project configuration.

if [[ "$CURRENT_PROJECT" != "$PROJECT_ID" ]]; then

    echo "ERROR: Active project configuration does not match."
    echo "Expected: $PROJECT_ID"
    echo "Actual:   $CURRENT_PROJECT"

    exit 1

fi

# Verify the Compute Engine region.

if [[ "$CURRENT_COMPUTE_REGION" != "$REGION" ]]; then

    echo "ERROR: Compute Engine region configuration is incorrect."

    exit 1

fi

# Verify the Cloud Run region.

if [[ "$CURRENT_RUN_REGION" != "$REGION" ]]; then

    echo "ERROR: Cloud Run region configuration is incorrect."

    exit 1

fi

# Display verified configuration.

echo "Active project:       $CURRENT_PROJECT"
echo "Compute region:       $CURRENT_COMPUTE_REGION"
echo "Cloud Run region:     $CURRENT_RUN_REGION"


# ============================================================
# STEP 13: DISPLAY FINAL SETUP RESULT
# ============================================================

if [[ "$FAILED_APIS" -eq 0 ]]; then

    echo ""
    echo "============================================================"
    echo "GCP PROJECT SETUP COMPLETED SUCCESSFULLY!"
    echo "============================================================"

    echo "Project ID: $PROJECT_ID"
    echo "Region:     $REGION"
    echo "Account:    $ACTIVE_ACCOUNT"
    echo "APIs:       All 15 required APIs enabled and verified."

    echo ""
    echo "The GCP environment is ready for the next setup stage."

else

    echo ""
    echo "============================================================"
    echo "GCP SETUP COMPLETED WITH API VERIFICATION ERRORS."
    echo "============================================================"

    echo "Number of missing APIs: $FAILED_APIS"

    exit 1

fi


# ============================================================
# END OF GCP PROJECT SETUP SCRIPT
# ============================================================