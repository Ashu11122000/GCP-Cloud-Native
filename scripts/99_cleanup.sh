
#!/bin/bash

# #! = Shebang symbol.
# /bin/bash = Location of the Bash interpreter.
# Purpose: Execute this script using Bash.

set -e
# set = Configure Bash execution behavior.
# -e = Stop the script when an eligible command fails.
# Purpose: Prevent cleanup from silently continuing after an error.

trap 'echo "ERROR: Cleanup failed near line $LINENO. Check the command above."' ERR
# trap = Register an action for a particular event.
# '...' = Command to execute when the event occurs.
# echo = Print a message in the terminal.
# $LINENO = Bash variable containing the current line number.
# ERR = Error event.
# Purpose: Display an error message if an eligible command fails.


# ==========================================================
# 1. GCP CONFIGURATION
# ==========================================================

# PROJECT_ID = Variable containing the GCP project ID.
# "bigquery-practice-lab" = Your Google Cloud project.
PROJECT_ID="bigquery-practice-lab"

# REGION = Variable containing the GCP region.
# "us-central1" = Region where your services are deployed.
REGION="us-central1"

# SERVICE_NAME = Cloud Run service name.
SERVICE_NAME="orders-ingestion-api"

# TOPIC_NAME = Pub/Sub topic name.
TOPIC_NAME="orders-stream-topic"

# SUBSCRIPTION_NAME = Pub/Sub subscription name.
SUBSCRIPTION_NAME="orders-stream-sub"

# REPOSITORY_NAME = Artifact Registry repository name.
REPOSITORY_NAME="orders-platform-repo"

# BUCKET_NAME = Cloud Storage bucket name.
BUCKET_NAME="bigquery-practice-lab-data-lake"


# ==========================================================
# 2. STARTING CLEANUP MESSAGE
# ==========================================================

# echo = Display text in the terminal.
echo "=========================================="
echo "Starting GCP resource cleanup..."
echo "=========================================="


# ==========================================================
# 3. SET ACTIVE GCP PROJECT
# ==========================================================

# gcloud = Google Cloud command-line tool.
# config = Access gcloud configuration settings.
# set = Set a configuration value.
# project = Select the active GCP project.
# "$PROJECT_ID" = Read the value stored in PROJECT_ID.
gcloud config set project "$PROJECT_ID"


# ==========================================================
# 4. STOP ACTIVE DATAFLOW STREAMING JOBS
# ==========================================================

echo "Checking Dataflow jobs..."

# JOB_IDS = Variable that stores the IDs of active Dataflow jobs.
#
# $(...) = Command substitution.
# It executes the command inside the brackets and stores its output.
#
# gcloud dataflow jobs list = List Dataflow jobs.
# --project = Specify the GCP project.
# --region = Specify the Dataflow region.
# --status=active = Return active jobs only.
# --format="value(id)" = Return only job IDs.
#
# | = Pipe symbol.
# It passes the output of one command to another.
JOB_IDS=$(gcloud dataflow jobs list \
    --project="$PROJECT_ID" \
    --region="$REGION" \
    --status=active \
    --format="value(id)")


# ----------------------------------------------------------
# CHECK WHETHER ACTIVE DATAFLOW JOBS EXIST
# ----------------------------------------------------------

# if = Start a conditional statement.
# [ ... ] = Bash test command.
# -n = Check whether a string is NOT empty.
# "$JOB_IDS" = The stored Dataflow job IDs.
# then = Execute the following commands if the condition is TRUE.
#
# If JOB_IDS contains IDs, enter the loop.
if [ -n "$JOB_IDS" ]; then

    # while = Start a loop.
    # IFS= = Prevent unwanted removal of whitespace.
    # read = Read one line of input.
    # -r = Read the line without interpreting backslashes.
    # JOB_ID = Variable storing the current job ID.
    # <<< = Here-string; supplies JOB_IDS as input.
    #
    # This loop processes each Dataflow job ID separately.
    while IFS= read -r JOB_ID; do

        # Check whether the current job ID is not empty.
        if [ -n "$JOB_ID" ]; then

            echo "Stopping Dataflow job: $JOB_ID"

            # gcloud dataflow jobs cancel = Request cancellation of a job.
            # "$JOB_ID" = ID of the Dataflow job to cancel.
            # --project = Specify the GCP project.
            # --region = Specify the Dataflow job region.
            #
            # IMPORTANT:
            # Cancel requests termination of the job.
            # It does not necessarily mean termination has completed immediately.
            gcloud dataflow jobs cancel "$JOB_ID" \
                --project="$PROJECT_ID" \
                --region="$REGION"

        fi
        # fi = End the inner if statement.

    done <<< "$JOB_IDS"
    # done = End the while loop.
    # <<< "$JOB_IDS" = Supply all job IDs to the loop.

else

    # Execute this block if no active jobs were found.
    echo "No active Dataflow jobs found."

fi
# fi = End the outer if/else statement.


# ==========================================================
# 5. DELETE CLOUD RUN SERVICE
# ==========================================================

echo "Deleting Cloud Run service..."

# if = Start a conditional statement.
# ! = Reverse the success/failure result of the command.
#
# gcloud run services describe = Check whether a Cloud Run service exists.
# "$SERVICE_NAME" = Name of the Cloud Run service.
# --region = Region containing the service.
# --project = GCP project containing the service.
# > /dev/null = Hide normal output.
# 2>&1 = Redirect error output to the same destination.
#
# If the service exists, the condition is FALSE.
if gcloud run services describe "$SERVICE_NAME" \
    --region="$REGION" \
    --project="$PROJECT_ID" > /dev/null 2>&1; then

    echo "Cloud Run service found. Deleting..."

    # gcloud run services delete = Delete the Cloud Run service.
    # "$SERVICE_NAME" = Service to delete.
    # --region = Region of the service.
    # --project = GCP project.
    # --quiet = Skip interactive confirmation prompts.
    gcloud run services delete "$SERVICE_NAME" \
        --region="$REGION" \
        --project="$PROJECT_ID" \
        --quiet

else

    echo "Cloud Run service does not exist."

fi
# fi = End the conditional statement.


# ==========================================================
# 6. DELETE PUB/SUB SUBSCRIPTION
# ==========================================================

echo "Deleting Pub/Sub subscription..."

# subscriptions describe = Check whether the subscription exists.
# "$SUBSCRIPTION_NAME" = Subscription name.
# --project = GCP project.
if gcloud pubsub subscriptions describe "$SUBSCRIPTION_NAME" \
    --project="$PROJECT_ID" > /dev/null 2>&1; then

    echo "Pub/Sub subscription found. Deleting..."

    # subscriptions delete = Delete the subscription.
    # --quiet = Skip the confirmation prompt.
    #
    # IMPORTANT:
    # Deleting a subscription removes its subscription state
    # and prevents future message delivery through that subscription.
    gcloud pubsub subscriptions delete "$SUBSCRIPTION_NAME" \
        --project="$PROJECT_ID" \
        --quiet

else

    echo "Pub/Sub subscription does not exist."

fi


# ==========================================================
# 7. DELETE PUB/SUB TOPIC
# ==========================================================

echo "Deleting Pub/Sub topic..."

# topics describe = Check whether the topic exists.
# "$TOPIC_NAME" = Pub/Sub topic name.
if gcloud pubsub topics describe "$TOPIC_NAME" \
    --project="$PROJECT_ID" > /dev/null 2>&1; then

    echo "Pub/Sub topic found. Deleting..."

    # topics delete = Delete the Pub/Sub topic.
    # --project = GCP project.
    # --quiet = Skip interactive confirmation.
    #
    # IMPORTANT:
    # Deleting the topic removes the topic resource.
    # Subscriptions attached to it may also be affected.
    gcloud pubsub topics delete "$TOPIC_NAME" \
        --project="$PROJECT_ID" \
        --quiet

else

    echo "Pub/Sub topic does not exist."

fi


# ==========================================================
# 8. DELETE ARTIFACT REGISTRY REPOSITORY
# ==========================================================

echo "Deleting Artifact Registry repository..."

# artifacts = Access Artifact Registry resources.
# repositories describe = Check whether the repository exists.
# "$REPOSITORY_NAME" = Repository name.
# --location = Repository region.
# --project = GCP project.
if gcloud artifacts repositories describe "$REPOSITORY_NAME" \
    --location="$REGION" \
    --project="$PROJECT_ID" > /dev/null 2>&1; then

    echo "Artifact Registry repository found. Deleting..."

    # repositories delete = Delete the repository.
    # --location = Region containing the repository.
    # --project = GCP project.
    # --quiet = Skip interactive confirmation.
    #
    # IMPORTANT:
    # Deleting the repository also deletes its stored container images.
    gcloud artifacts repositories delete "$REPOSITORY_NAME" \
        --location="$REGION" \
        --project="$PROJECT_ID" \
        --quiet

else

    echo "Artifact Registry repository does not exist."

fi


# ==========================================================
# 9. OPTIONAL: DELETE CLOUD STORAGE BUCKET
# ==========================================================

echo "Cloud Storage bucket cleanup is optional."

# read = Accept input from the user.
# -r = Read input without interpreting backslashes.
# -p = Display a prompt before accepting input.
#
# DELETE_BUCKET = Variable storing the user's answer.
#
# This confirmation protects your data from accidental deletion.
read -r -p "Do you want to delete the GCS bucket and ALL its contents? (yes/no): " DELETE_BUCKET


# ----------------------------------------------------------
# CHECK USER'S DECISION
# ----------------------------------------------------------

# if = Start a conditional statement.
# [ ... ] = Test the condition.
# "$DELETE_BUCKET" = User's entered response.
# = = Compare two strings for equality.
#
# Only the exact lowercase response "yes" enables deletion.
if [ "$DELETE_BUCKET" = "yes" ]; then

    echo "Checking Cloud Storage bucket..."

    # gcloud storage buckets describe = Check whether the bucket exists.
    # "gs://$BUCKET_NAME" = Full Cloud Storage bucket address.
    #
    # gs:// = Cloud Storage URI prefix.
    # $BUCKET_NAME = Stored bucket name.
    if gcloud storage buckets describe \
        "gs://$BUCKET_NAME" > /dev/null 2>&1; then

        echo "Bucket found. Deleting all objects..."

        # gcloud storage rm = Remove Cloud Storage objects.
        # --recursive = Include objects inside folder-like prefixes.
        # "gs://$BUCKET_NAME/**" = Match objects throughout the bucket.
        #
        # IMPORTANT:
        # This command deletes the bucket's objects.
        # Retention policies, holds, and soft-delete settings may
        # affect when data is permanently removed.
        gcloud storage rm \
            --recursive \
            "gs://$BUCKET_NAME/**"

        echo "Deleting Cloud Storage bucket..."

        # buckets delete = Delete the bucket itself.
        # "gs://$BUCKET_NAME" = Bucket to delete.
        gcloud storage buckets delete \
            "gs://$BUCKET_NAME"

        echo "Cloud Storage bucket deleted."

    else

        echo "Cloud Storage bucket does not exist."

    fi

else

    # Execute this block if the user enters anything other than "yes".
    echo "Cloud Storage bucket retained."

fi


# ==========================================================
# 10. CLEANUP COMPLETION
# ==========================================================

echo "=========================================="
echo "GCP CLEANUP PROCESS COMPLETED"
echo "=========================================="


# ----------------------------------------------------------
# DISPLAY CLEANUP SUMMARY
# ----------------------------------------------------------

# These echo commands display a summary.
# They do not independently verify that each deletion succeeded.

echo "Dataflow active jobs checked."
echo "Cloud Run service checked."
echo "Pub/Sub resources checked."
echo "Artifact Registry repository checked."
echo "Cloud Storage bucket handled according to your choice."

# BigQuery datasets and Dataplex resources are intentionally retained.
echo "BigQuery and Dataplex resources were retained."

echo "=========================================="
echo "CLEANUP SCRIPT FINISHED"
echo "=========================================="

# End of script.
