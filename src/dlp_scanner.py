
"""
FILE NAME: dlp_scanner.py

============================================================
PURPOSE
============================================================

This Python file connects Google Cloud DLP (Sensitive Data
Protection) with BigQuery.

It scans a selected BigQuery table to identify sensitive
information, also called Personally Identifiable Information
(PII).

Examples:
- Email addresses
- Phone numbers
- Person names
- Credit card numbers
- US Social Security numbers

============================================================
HOW THIS FILE WORKS
============================================================

STEP 1: Connect to Google Cloud DLP.
STEP 2: Identify the BigQuery table to scan.
STEP 3: Configure which sensitive information to detect.
STEP 4: Submit an inspection job to Google Cloud DLP.
STEP 5: Wait until the inspection job finishes.
STEP 6: Display the inspection findings.

============================================================
IMPORTANT
============================================================

This script only DETECTS sensitive information.

It does NOT:
- Modify the original BigQuery table.
- Mask sensitive information.
- Delete sensitive information.
- Automatically apply BigQuery security policies.

De-identification and access control are separate operations.
"""


# ============================================================
# 1. IMPORT REQUIRED PYTHON LIBRARIES
# ============================================================

import argparse
# argparse allows us to pass values to this Python script
# through the terminal.
#
# Example:
# python src/dlp_scanner.py --project bigquery-practice-lab
#
# It helps us provide project ID, dataset ID and table ID
# without hardcoding them inside the program.


import logging
# logging helps us display execution information.
#
# For example:
# - Connecting to Google Cloud DLP.
# - Starting an inspection job.
# - Inspection completed successfully.
# - Error occurred.


import os
# os allows Python to read environment variables.
#
# Environment variables store configuration values outside
# the Python source code.
#
# Example:
# GCP_PROJECT_ID=bigquery-practice-lab


import sys
# sys provides access to Python interpreter functions.
#
# We use sys.exit(1) when the scanner encounters an error.
# Exit code 1 indicates unsuccessful execution.


import time
# time provides time-related functions.
#
# We use it to:
# - Check how long the DLP job has been running.
# - Wait between status checks.
# - Stop waiting after a maximum time.


from google.cloud import dlp_v2
# Imports the official Google Cloud DLP Python client library.
#
# This library allows Python to communicate with the
# Google Cloud DLP API.
#
# Through this library, we can:
# - Create DLP inspection jobs.
# - Inspect BigQuery tables.
# - Check inspection job status.
# - Retrieve inspection results.


from google.api_core.exceptions import GoogleAPICallError
# Imports Google's common API exception class.
#
# It helps us catch errors returned by Google Cloud APIs.
#
# Examples:
# - Permission denied.
# - API unavailable.
# - Invalid API request.


# ============================================================
# 2. LOGGING CONFIGURATION
# ============================================================

logging.basicConfig(
    level=logging.INFO,
    # INFO means display informational messages and errors.
    # DEBUG messages will not be displayed with this setting.

    format="%(asctime)s | %(levelname)s | %(message)s"
    # Defines the structure of each log message.
    #
    # asctime     = Date and time of the message.
    # levelname   = INFO, WARNING, ERROR, etc.
    # message     = Actual message.
)

logger = logging.getLogger(__name__)
# Creates a logger for this Python file.
#
# __name__ contains the current module name.
#
# We use logger.info(), logger.warning() and logger.error()
# instead of printing every execution message.


# ============================================================
# 3. DEFAULT CONFIGURATION
# ============================================================

DEFAULT_LOCATION = "global"
# Specifies the default Google Cloud DLP processing location.
#
# Cloud DLP inspection jobs are created under a location.
# We use global as the default location here.
#
# The selected location must be supported by the DLP API
# and compatible with the data location requirements.


DEFAULT_INFO_TYPES = [
    # Defines the sensitive information types that DLP
    # should search for inside the BigQuery table.

    "EMAIL_ADDRESS",
    # Detects email addresses.
    # Example: user@example.com

    "PHONE_NUMBER",
    # Detects phone numbers.
    # Example: +1-555-123-4567

    "PERSON_NAME",
    # Detects possible person names.
    # Detection depends on the context and confidence.

    "CREDIT_CARD_NUMBER",
    # Detects credit card number patterns.

    "US_SOCIAL_SECURITY_NUMBER",
    # Detects US Social Security numbers.
]
# These are predefined information types supported by DLP.
#
# You can add or remove information types depending on
# your project's data and compliance requirements.


POLL_INTERVAL_SECONDS = 10
# Defines how often Python checks the DLP job status.
#
# 10 means Python waits 10 seconds between checks.
#
# This prevents repeatedly calling the Google API
# without a meaningful waiting interval.


MAX_WAIT_SECONDS = 3600
# Defines the maximum time Python will wait for the job.
#
# 3600 seconds = 1 hour.
#
# If the job does not finish within this time,
# the script raises a timeout error.


# ============================================================
# 4. CREATE GOOGLE CLOUD DLP CLIENT
# ============================================================

def create_dlp_client():
    """
    Create a Google Cloud DLP client.

    Authentication uses Application Default Credentials.
    """

    logger.info("Connecting to Google Cloud DLP...")
    # Displays a message before connecting to the DLP API.

    client = dlp_v2.DlpServiceClient()
    # Creates the DLP service client.
    #
    # This object is responsible for communicating
    # with the Google Cloud DLP API.
    #
    # It uses Application Default Credentials (ADC)
    # to authenticate with Google Cloud.
    #
    # ADC can use credentials configured through:
    # gcloud auth application-default login
    #
    # It does not automatically grant API permissions.
    # The authenticated identity must have the required IAM roles.

    logger.info("DLP client created successfully.")
    # Confirms that the client object was created.

    return client
    # Returns the DLP client so other functions can use it.


# ============================================================
# 5. CREATE BIGQUERY TABLE REFERENCE
# ============================================================

def create_table_reference(project_id, dataset_id, table_id):
    """
    Identify the BigQuery table that Cloud DLP must scan.
    """

    table_reference = dlp_v2.BigQueryTable(
        project_id=project_id,
        # Identifies the GCP project containing BigQuery.

        dataset_id=dataset_id,
        # Identifies the BigQuery dataset.

        table_id=table_id,
        # Identifies the exact BigQuery table.
    )
    # Creates a BigQuery table reference.
    #
    # Example:
    #
    # project_id = bigquery-practice-lab
    # dataset_id = processed
    # table_id   = orders
    #
    # Full table identity:
    # bigquery-practice-lab.processed.orders
    #
    # This reference tells DLP which table to inspect.
    # It does not copy the table into a local Python file.

    return table_reference
    # Returns the table reference to the calling function.


# ============================================================
# 6. CONFIGURE SENSITIVE INFORMATION DETECTION
# ============================================================

def create_inspect_config(info_types=None):
    """
    Configure which types of sensitive information to detect.

    POSSIBLE likelihood means that DLP can report findings
    starting from the POSSIBLE confidence level.
    """

    if info_types is None:
        # Checks whether the caller supplied custom
        # sensitive information types.

        info_types = DEFAULT_INFO_TYPES
        # If no custom types are provided, use our defaults.

    inspect_config = dlp_v2.InspectConfig(
        # Creates a DLP inspection configuration.
        # It defines WHAT information DLP should search for.

        info_types=[
            # Creates a list of DLP information type objects.

            dlp_v2.InfoType(name=info_type)
            # Converts each string into a Google DLP InfoType.
            #
            # Example:
            # "EMAIL_ADDRESS"
            # becomes:
            # InfoType(name="EMAIL_ADDRESS")

            for info_type in info_types
            # Repeats the conversion for every information type.
        ],

        min_likelihood=dlp_v2.Likelihood.POSSIBLE,
        # Defines the minimum confidence level for reporting
        # a potential sensitive information finding.
        #
        # POSSIBLE is a relatively inclusive threshold.
        # It can produce more findings, including false positives.

        include_quote=False,
        # Prevents the original matched text from being included
        # in the inspection findings.
        #
        # For example, DLP can report that an email was found
        # without including the actual email address in the
        # result quote.
    )

    return inspect_config
    # Returns the inspection configuration.
    # Another function will attach it to the DLP job.


# ============================================================
# 7. START DLP INSPECTION JOB
# ============================================================

def start_inspection_job(
    client,
    project_id,
    dataset_id,
    table_id,
    location,
):
    """
    Submit a DLP inspection job for a BigQuery table.
    """

    parent = f"projects/{project_id}/locations/{location}"
    # Creates the parent resource name for the DLP job.
    #
    # Example:
    # projects/bigquery-practice-lab/locations/global
    #
    # This tells Google Cloud which project and location
    # should own the inspection job.

    table_reference = create_table_reference(
        project_id,
        dataset_id,
        table_id,
    )
    # Calls our earlier function to identify the
    # exact BigQuery table that must be inspected.

    inspect_config = create_inspect_config()
    # Calls our earlier function to configure the
    # sensitive information types to detect.

    storage_config = dlp_v2.StorageConfig(
        # Creates the storage configuration.
        # It tells DLP WHERE the data to inspect is stored.

        big_query_options=dlp_v2.BigQueryOptions(
            # Specifies that the source data is in BigQuery.

            table_reference=table_reference,
            # Supplies the BigQuery table reference.
        )
    )
    # We are not downloading the table to our computer.
    # DLP reads the configured BigQuery source as part
    # of its inspection job.

    inspect_job = dlp_v2.InspectJobConfig(
        # Combines all the instructions for this inspection.

        inspect_config=inspect_config,
        # WHAT should DLP search for?

        storage_config=storage_config,
        # WHERE should DLP search?
    )

    logger.info(
        "Starting DLP inspection for %s.%s.%s",
        project_id,
        dataset_id,
        table_id,
    )
    # Displays the fully qualified table identity.
    #
    # Example:
    # bigquery-practice-lab.processed.orders

    job = client.create_dlp_job(
        # Sends a request to Google Cloud DLP
        # to create and start the inspection job.

        request={
            "parent": parent,
            # Specifies the GCP project and DLP location.

            "inspect_job": inspect_job,
            # Supplies the complete inspection instructions.
        }
    )
    # This is where the actual DLP API request happens.
    #
    # Google Cloud receives the request and creates
    # an inspection job.
    #
    # Job execution happens in Google Cloud,
    # not inside our local Python process.

    logger.info("DLP inspection job submitted.")
    # Confirms that the job submission request succeeded.

    logger.info("Job name: %s", job.name)
    # Displays the unique resource name of the job.
    #
    # We need this name to check the job status later.

    return job.name
    # Returns the DLP job name to the main function.


# ============================================================
# 8. WAIT FOR INSPECTION JOB
# ============================================================

def wait_for_job(client, job_name):
    """
    Check the DLP job until it completes or fails.
    """

    logger.info("Waiting for DLP inspection to finish...")
    # Displays a message while the cloud job is running.

    start_time = time.monotonic()
    # Records the starting time.
    #
    # monotonic() is useful for measuring elapsed time
    # because it is not affected by changes to the system clock.

    while True:
        # Starts an indefinite loop.
        # It continues checking the job until a condition
        # causes the function to return or raise an error.

        job = client.get_dlp_job(
            # Calls the DLP API to retrieve the latest job status.

            request={"name": job_name}
            # Identifies the exact inspection job using its name.
        )

        state = job.state
        # Extracts the current job state.
        #
        # Possible states include:
        # PENDING, RUNNING, DONE, FAILED and CANCELED.

        if state == dlp_v2.DlpJob.JobState.JOB_STATE_DONE:
            # Checks whether the inspection completed successfully.

            logger.info("DLP inspection completed successfully.")
            # Displays successful completion.

            return job
            # Returns the completed job, including its
            # inspection result details.
            #
            # Returning also stops the while loop.

        if state in (
            dlp_v2.DlpJob.JobState.JOB_STATE_FAILED,
            dlp_v2.DlpJob.JobState.JOB_STATE_CANCELED,
        ):
            # Checks whether the job failed or was canceled.

            raise RuntimeError(
                f"DLP inspection did not complete. Job state: {state}"
            )
            # Raises an error so the main function can
            # handle the unsuccessful inspection.

        if time.monotonic() - start_time > MAX_WAIT_SECONDS:
            # Calculates the elapsed time.
            #
            # If the elapsed time exceeds our configured
            # maximum waiting period, stop polling.

            raise TimeoutError(
                "DLP inspection exceeded the maximum waiting time."
            )
            # Stops execution because the job took too long.

        logger.info("Current DLP job state: %s", state)
        # Displays the latest state if the job is still running.

        time.sleep(POLL_INTERVAL_SECONDS)
        # Pauses Python for 10 seconds before checking again.
        #
        # This avoids repeatedly sending API requests.


# ============================================================
# 9. DISPLAY INSPECTION RESULTS
# ============================================================

def display_results(job):
    """
    Display the number of sensitive findings grouped
    by information type.
    """

    logger.info("=" * 55)
    # Prints a separator to make the output easier to read.

    logger.info("CLOUD DLP INSPECTION RESULTS")
    # Prints the report heading.

    logger.info("=" * 55)
    # Prints another separator.

    result = job.inspect_details.result
    # Extracts the inspection result from the completed DLP job.
    #
    # The result contains statistics about detected
    # sensitive information.

    if result is None:
        # Checks whether DLP returned result details.

        logger.warning("No inspection result details are available.")
        # Displays a warning if result details are missing.

        return
        # Stops this function because there is nothing to display.

    statistics = result.info_type_stats or []
    # Extracts the findings grouped by information type.
    #
    # Example:
    # EMAIL_ADDRESS: 10
    # PHONE_NUMBER: 5
    #
    # If no statistics exist, use an empty list.

    if not statistics:
        # Checks whether the statistics list is empty.

        logger.info("No sensitive information findings reported.")
        # Displays a message when there are no reported findings.

        return
        # Stops the function.

    total_findings = 0
    # Initializes a variable to count all reported findings.

    for statistic in statistics:
        # Loops through every information type in the result.

        info_type = statistic.info_type.name
        # Extracts the information type name.
        #
        # Example: EMAIL_ADDRESS

        count = statistic.count
        # Extracts how many findings were detected
        # for this particular information type.

        total_findings += count
        # Adds this information type's findings
        # to the overall total.

        logger.info(
            "Information Type: %-30s | Findings: %s",
            info_type,
            count,
        )
        # Displays the information type and its finding count.
        #
        # %-30s formats the type name into a 30-character
        # left-aligned text field.

    logger.info("-" * 55)
    # Prints a separator before the total.

    logger.info("TOTAL FINDINGS: %s", total_findings)
    # Displays the total findings across all information types.

    logger.info("=" * 55)
    # Prints the final separator.

    logger.info(
        "Note: Findings are inspection results, not proof that "
        "the source data has been masked or protected."
    )
    # Reminds us that detection does not change the source data.


# ============================================================
# 10. MAIN EXECUTION FUNCTION
# ============================================================

def main():
    # This is the main function.
    # It controls the overall execution order of the scanner.

    parser = argparse.ArgumentParser(
        description="Scan a BigQuery table for sensitive information."
    )
    # Creates a command-line argument parser.
    #
    # It allows the user to provide configuration
    # when executing the Python file.

    parser.add_argument(
        "--project",
        # Name of the command-line argument.

        default=os.getenv("GCP_PROJECT_ID")
        or os.getenv("GOOGLE_CLOUD_PROJECT"),
        # First tries to read GCP_PROJECT_ID.
        # If it is not set, tries GOOGLE_CLOUD_PROJECT.
        # If neither exists, the value will be None.

        help="GCP project ID",
        # Explains the argument in terminal help.
    )

    parser.add_argument(
        "--dataset",
        # BigQuery dataset argument.

        default=os.getenv("BIGQUERY_DATASET"),
        # Reads the dataset ID from an environment variable
        # if the user does not provide it in the command.

        help="BigQuery dataset ID",
        # Help description.
    )

    parser.add_argument(
        "--table",
        # BigQuery table argument.

        default=os.getenv("BIGQUERY_TABLE"),
        # Reads the table ID from an environment variable
        # if the user does not provide it in the command.

        help="BigQuery table ID",
        # Help description.
    )

    parser.add_argument(
        "--location",
        # DLP processing location argument.

        default=os.getenv("DLP_LOCATION", DEFAULT_LOCATION),
        # Reads DLP_LOCATION from the environment.
        # If it is not available, uses "global".

        help="DLP processing location",
        # Help description.
    )

    args = parser.parse_args()
    # Reads the arguments supplied through the terminal.
    #
    # Example:
    # --project bigquery-practice-lab
    # --dataset processed
    # --table orders
    #
    # The supplied values are stored in the args object.

    if not args.project or not args.dataset or not args.table:
        # Checks whether all three required BigQuery
        # identification values are available.

        parser.error(
            "Project, dataset and table are required. "
            "Provide command-line arguments or environment variables."
        )
        # Displays an error and stops execution
        # if any required value is missing.

    logger.info("Starting Cloud DLP scanner.")
    # Logs the beginning of the overall process.

    logger.info("GCP Project: %s", args.project)
    # Displays the selected GCP project.

    logger.info("BigQuery Dataset: %s", args.dataset)
    # Displays the selected BigQuery dataset.

    logger.info("BigQuery Table: %s", args.table)
    # Displays the selected BigQuery table.

    try:
        # Starts error handling.
        # If an exception occurs inside this block,
        # the corresponding except block handles it.

        # STEP 1: Create DLP client.

        client = create_dlp_client()
        # Creates the connection object for Google Cloud DLP.
        #
        # This uses Google Cloud authentication configured
        # on the local machine or execution environment.

        # STEP 2: Submit inspection job.

        job_name = start_inspection_job(
            client=client,
            # Supplies the DLP client.

            project_id=args.project,
            # Supplies the GCP project ID.

            dataset_id=args.dataset,
            # Supplies the BigQuery dataset ID.

            table_id=args.table,
            # Supplies the BigQuery table ID.

            location=args.location,
            # Supplies the DLP processing location.
        )
        # Submits the inspection request to Google Cloud DLP.
        # Returns the unique job name.

        # STEP 3: Wait for inspection.

        completed_job = wait_for_job(
            client=client,
            job_name=job_name,
        )
        # Repeatedly checks the cloud job until it finishes.
        # Returns the completed job and its results.

        # STEP 4: Display results.

        display_results(completed_job)
        # Extracts and displays sensitive information statistics.

        logger.info("DLP scanner execution completed.")
        # Displays the final success message.

    except (GoogleAPICallError, RuntimeError, TimeoutError) as error:
        # Handles common Google API errors,
        # unsuccessful job states and timeout errors.

        logger.exception("DLP scanner failed: %s", error)
        # Displays the error and its traceback.

        sys.exit(1)
        # Stops the program with an unsuccessful exit code.

    except Exception as error:
        # Catches any other unexpected error
        # that was not handled by the previous except block.

        logger.exception("Unexpected DLP scanner error: %s", error)
        # Displays the unexpected error and traceback.

        sys.exit(1)
        # Stops execution with an error status.


# ============================================================
# 11. PYTHON ENTRY POINT
# ============================================================

if __name__ == "__main__":
    # Checks whether this file is being executed directly.
    #
    # If we run:
    # python src/dlp_scanner.py
    #
    # __name__ becomes "__main__".

    # If another Python file imports this file,
    # main() will not automatically execute.

    main()
    # Starts the complete DLP scanning process.
