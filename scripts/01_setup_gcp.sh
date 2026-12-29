#!/bin/bash

# ============================================================
# FILE: scripts/01_setup_gcp.sh
# PROJECT: GCP Cloud-Native Data Platform
#
# PURPOSE:
# Prepare the Google Cloud project for the data platform.
#
# RESPONSIBILITIES:
# 1. Configure the Google Cloud SDK environment.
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
# STEP 1: ENABLE BASH SAFETY SETTINGS
# ============================================================

# -E = Inherit ERR traps in functions and subshell contexts.
# -e = Stop when an eligible command fails.
# -u = Treat unset variables as errors.
# -o pipefail = Fail a pipeline if any command inside it fails.

set -Eeuo pipefail


# Register an error handler.
#
# $? = Exit status of the failed command.
# $LINENO = Line number where the error occurred.
# $BASH_COMMAND = Command that was executing when the error occurred.

trap 'STATUS=$?; echo "ERROR: Script failed near line $LINENO."; echo "Failed command: $BASH_COMMAND"; exit "$STATUS"' ERR


# ============================================================
# STEP 2: CONFIGURE GOOGLE CLOUD SDK ENVIRONMENT
# ============================================================

# Windows Google Cloud configuration directory.
#
# WSL uses a different HOME directory from Windows.
# Reuse the existing Windows Google Cloud configuration
# when it is accessible.

WINDOWS_GCLOUD_CONFIG="/mnt/c/Users/Ashish/AppData/Roaming/gcloud"

if [[ -d "$WINDOWS_GCLOUD_CONFIG" ]]; then

    # Tell gcloud to use the Windows configuration directory.

    export CLOUDSDK_CONFIG="$WINDOWS_GCLOUD_CONFIG"

    echo "Using Windows Google Cloud configuration."

else

    # Preserve an explicitly configured CLOUDSDK_CONFIG.

    if [[ -n "${CLOUDSDK_CONFIG:-}" ]]; then

        echo "Using existing CLOUDSDK_CONFIG: $CLOUDSDK_CONFIG"

    else

        echo "Using default Google Cloud CLI configuration."

    fi

fi


# ============================================================
# STEP 3: DEFINE GCP PROJECT CONFIGURATION
# ============================================================

# Google Cloud project ID.

PROJECT_ID="bigquery-practice-lab"

# Primary Google Cloud deployment region.

REGION="us-central1"


# ============================================================
# STEP 4: DISPLAY STARTING INFORMATION
# ============================================================

echo ""
echo "============================================================"
echo "Starting GCP Cloud-Native Data Platform setup..."
echo "============================================================"

echo "Project ID: $PROJECT_ID"
echo "Region:     $REGION"


# ============================================================
# STEP 5: VERIFY REQUIRED COMMANDS
# ============================================================

# command -v checks whether a command is available.
# >/dev/null hides normal output.
# 2>&1 hides error output.

if ! command -v gcloud >/dev/null 2>&1; then

    echo "ERROR: Google Cloud CLI (gcloud) is not installed."
    echo "Install Google Cloud CLI before running this script."

    exit 1

fi


if ! command -v grep >/dev/null 2>&1; then

    echo "ERROR: grep command was not found."

    exit 1

fi


# ============================================================
# STEP 6: DISPLAY GOOGLE CLOUD SDK VERSION
# ============================================================

echo ""
echo "Google Cloud SDK version:"

gcloud --version


# ============================================================
# STEP 7: VERIFY GOOGLE CLOUD AUTHENTICATION
# ============================================================

echo ""
echo "Checking Google Cloud authentication..."

# Retrieve the currently active authenticated account.
#
# --filter=status:ACTIVE = Select the active account.
# --format=value(account) = Return only the account email.

ACTIVE_ACCOUNT=$(gcloud auth list 
    --filter="status:ACTIVE" 
    --format="value(account)")


# Check whether an active account exists.

if [[ -z "$ACTIVE_ACCOUNT" ]]; then

    echo "ERROR: No active Google Cloud account found."
    echo "Run: gcloud auth login"

    exit 1

fi


# Verify that the account has usable credentials.
#
# print-access-token generates an access token.
# The output is hidden because access tokens are sensitive.

if ! gcloud auth print-access-token >/dev/null 2>&1; then

    echo "ERROR: Google Cloud authentication failed."
    echo "Run: gcloud auth login"

    exit 1

fi


echo "Google Cloud authentication verified."
echo "Authenticated account: $ACTIVE_ACCOUNT"


# ============================================================
# STEP 8: VERIFY GCP PROJECT ACCESS
# ============================================================

echo ""
echo "Checking access to GCP project..."

# projects describe retrieves information about the project.
#
# If this command succeeds, the authenticated account
# can access the specified project.

gcloud projects describe "$PROJECT_ID" 
    --project="$PROJECT_ID" 
    >/dev/null


echo "GCP project access verified."


# ============================================================
# STEP 9: CONFIGURE ACTIVE GCP PROJECT
# ============================================================

echo ""
echo "Configuring active GCP project..."

# Set the selected project in the active gcloud configuration.

gcloud config set project "$PROJECT_ID"


# ============================================================
# STEP 10: CONFIGURE DEFAULT GCP REGIONS
# ============================================================

echo ""
echo "Configuring default GCP regions..."

# Configure the default Compute Engine region.

gcloud config set compute/region "$REGION"


# Configure the default Cloud Run region.

gcloud config set run/region "$REGION"


# ============================================================
# STEP 11: DEFINE REQUIRED GOOGLE CLOUD APIS
# ============================================================

# These APIs support different components of the platform.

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
# STEP 12: ENABLE REQUIRED GOOGLE CLOUD APIS
# ============================================================

echo ""
echo "============================================================"
echo "Enabling required Google Cloud APIs..."
echo "============================================================"

# "${REQUIRED_APIS[@]}" passes each API as a separate argument.
#
# --project = Specify the target Google Cloud project.
# --quiet = Avoid interactive confirmation prompts.
#
# APIs that are already enabled do not need to be enabled again.

gcloud services enable "${REQUIRED_APIS[@]}" 
    --project="$PROJECT_ID" 
    --quiet


echo ""
echo "API enablement command completed successfully."


# ============================================================
# STEP 13: VERIFY ENABLED GOOGLE CLOUD APIS
# ============================================================

echo ""
echo "============================================================"
echo "Verifying required Google Cloud APIs..."
echo "============================================================"


# Retrieve the APIs currently enabled in the project.
#
# --enabled = List enabled APIs.
# --format=value(config.name) = Return only API service names.

ENABLED_APIS=$(
    gcloud services list 
        --enabled 
        --project="$PROJECT_ID" 
        --format="value(config.name)"
)


# Initialize the missing API counter.

FAILED_APIS=0


# Check every required API individually.

for API in "${REQUIRED_APIS[@]}"; do

    # grep -F = Search for a fixed string.
    # -x = Require the entire line to match.
    # -q = Suppress normal output.
    #
    # Here-string <<< supplies ENABLED_APIS as input.

    if grep -Fxq "$API" <<< "$ENABLED_APIS"; then

        echo "[ENABLED] $API"

    else

        echo "[MISSING] $API"

        FAILED_APIS=$((FAILED_APIS + 1))

    fi

done


# ============================================================
# STEP 14: VERIFY ACTIVE GCP CONFIGURATION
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


# Verify the active project.

if [[ "$CURRENT_PROJECT" != "$PROJECT_ID" ]]; then

    echo "ERROR: Active project configuration does not match."
    echo "Expected: $PROJECT_ID"
    echo "Actual:   $CURRENT_PROJECT"

    exit 1

fi


# Verify the Compute Engine region.

if [[ "$CURRENT_COMPUTE_REGION" != "$REGION" ]]; then

    echo "ERROR: Compute Engine region configuration is incorrect."
    echo "Expected: $REGION"
    echo "Actual:   $CURRENT_COMPUTE_REGION"

    exit 1

fi


# Verify the Cloud Run region.

if [[ "$CURRENT_RUN_REGION" != "$REGION" ]]; then

    echo "ERROR: Cloud Run region configuration is incorrect."
    echo "Expected: $REGION"
    echo "Actual:   $CURRENT_RUN_REGION"

    exit 1

fi


# Display the verified configuration.

echo "Active project:   $CURRENT_PROJECT"
echo "Compute region:   $CURRENT_COMPUTE_REGION"
echo "Cloud Run region: $CURRENT_RUN_REGION"


# ============================================================
# STEP 15: DISPLAY FINAL SETUP RESULT
# ============================================================

if [[ "$FAILED_APIS" -eq 0 ]]; then

    echo ""
    echo "============================================================"
    echo "GCP PROJECT SETUP COMPLETED SUCCESSFULLY!"
    echo "============================================================"

    echo "Project ID: $PROJECT_ID"
    echo "Region:     $REGION"
    echo "Account:    $ACTIVE_ACCOUNT"

    echo "APIs: All ${#REQUIRED_APIS[@]} required APIs enabled and verified."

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