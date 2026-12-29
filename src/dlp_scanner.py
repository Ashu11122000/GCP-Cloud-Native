
"""
FILE NAME: dlp_scanner.py

PURPOSE
-------
Scan a BigQuery table for sensitive information using
Google Cloud Sensitive Data Protection (Cloud DLP).

The scanner:
1. Resolves GCP and BigQuery configuration.
2. Creates a Cloud DLP client.
3. Configures sensitive information types.
4. Submits a BigQuery inspection job, or monitors an
   existing inspection job.
5. Waits for the inspection job to finish.
6. Displays processed bytes, estimated bytes, errors,
   and findings grouped by information type.
7. Identifies scans that processed zero bytes as INCONCLUSIVE.

IMPORTANT
---------
This script detects sensitive information only.

It does NOT:
- Modify the original BigQuery table.
- Mask or delete sensitive information.
- Apply BigQuery column-level or row-level security.

EXIT CODES
----------
0 = Scan completed and processed data.
1 = Scanner execution failed.
2 = Scan completed but processed zero bytes (INCONCLUSIVE).
"""

# ============================================================
# 1. IMPORT REQUIRED LIBRARIES
# ============================================================

import argparse
import logging
import os
import subprocess
import sys
import time

from google.cloud import dlp_v2
from google.api_core.exceptions import GoogleAPICallError


# ============================================================
# 2. LOGGING CONFIGURATION
# ============================================================

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s | %(levelname)s | %(message)s",
)

logger = logging.getLogger(__name__)


# ============================================================
# 3. DEFAULT CONFIGURATION
# ============================================================

DEFAULT_PROJECT_ID = "bigquery-practice-lab"
DEFAULT_DATASET_ID = "processed"
DEFAULT_TABLE_ID = "orders"

# Cloud DLP processing location.
# This is separate from the BigQuery dataset location.
DEFAULT_LOCATION = "us-central1"

# Maximum number of BigQuery rows to inspect.
DEFAULT_MAX_ROWS = 1000

# Wait between DLP job status checks.
POLL_INTERVAL_SECONDS = 10

# Maximum time to wait for a DLP job.
MAX_WAIT_SECONDS = 3600

# Sensitive information types to detect.
DEFAULT_INFO_TYPES = [
    "EMAIL_ADDRESS",
    "PHONE_NUMBER",
    "PERSON_NAME",
    "CREDIT_CARD_NUMBER",
    "US_SOCIAL_SECURITY_NUMBER",
]

# Numeric representations of the DLP JobState enum.
# These values are used as a fallback when the client
# returns the state as an integer.
JOB_STATE_MAP = {
    0: "UNSPECIFIED",
    1: "PENDING",
    2: "RUNNING",
    3: "DONE",
    4: "CANCELED",
    5: "FAILED",
}


# ============================================================
# 4. RESOLVE ACTIVE GCLOUD PROJECT
# ============================================================

def get_gcloud_project():
    """
    Retrieve the project configured in the active gcloud profile.

    Returns None if the project cannot be retrieved.
    """

    try:
        result = subprocess.run(
            [
                "gcloud",
                "config",
                "get-value",
                "project",
            ],
            capture_output=True,
            text=True,
            check=True,
            timeout=15,
        )

        project_id = result.stdout.strip()

        if project_id and project_id != "(unset)":
            return project_id

    except (
        subprocess.SubprocessError,
        FileNotFoundError,
    ) as error:

        logger.warning(
            "Could not retrieve active gcloud project: %s",
            error,
        )

    return None


# ============================================================
# 5. RESOLVE CONFIGURATION
# ============================================================

def resolve_configuration():
    """
    Resolve project, dataset, table, location and row limit.

    Configuration priority:

    1. Command-line arguments.
    2. Environment variables.
    3. Assignment defaults.

    The active gcloud project is used if no project is
    otherwise configured.
    """

    parser = argparse.ArgumentParser(
        description=(
            "Scan a BigQuery table for sensitive information "
            "using Google Cloud DLP."
        )
    )

    parser.add_argument(
        "--project",
        default=None,
        help="GCP project ID.",
    )

    parser.add_argument(
        "--dataset",
        default=None,
        help="BigQuery dataset ID.",
    )

    parser.add_argument(
        "--table",
        default=None,
        help="BigQuery table ID.",
    )

    parser.add_argument(
        "--location",
        default=None,
        help="Cloud DLP processing location.",
    )

    parser.add_argument(
        "--max-rows",
        type=int,
        default=None,
        help="Maximum number of BigQuery rows to inspect.",
    )

    parser.add_argument(
        "--job-name",
        default=None,
        help=(
            "Existing DLP inspection job resource name. "
            "When provided, the scanner monitors that job "
            "instead of submitting a new inspection."
        ),
    )

    args = parser.parse_args()

    # --------------------------------------------------------
    # Resolve project ID.
    # --------------------------------------------------------

    project_id = (
        args.project
        or os.getenv("GCP_PROJECT_ID")
        or os.getenv("GOOGLE_CLOUD_PROJECT")
        or os.getenv("PROJECT_ID")
        or get_gcloud_project()
        or DEFAULT_PROJECT_ID
    )

    # --------------------------------------------------------
    # Resolve dataset ID.
    # --------------------------------------------------------

    dataset_id = (
        args.dataset
        or os.getenv("BIGQUERY_DATASET")
        or os.getenv("DATASET_NAME")
        or os.getenv("DATASET_ID")
        or DEFAULT_DATASET_ID
    )

    # --------------------------------------------------------
    # Resolve table ID.
    # --------------------------------------------------------

    table_id = (
        args.table
        or os.getenv("BIGQUERY_TABLE")
        or os.getenv("TABLE_NAME")
        or os.getenv("TABLE_ID")
        or DEFAULT_TABLE_ID
    )

    # --------------------------------------------------------
    # Resolve DLP location.
    # --------------------------------------------------------

    location = (
        args.location
        or os.getenv("DLP_LOCATION")
        or DEFAULT_LOCATION
    )

    # --------------------------------------------------------
    # Resolve maximum rows.
    # --------------------------------------------------------

    max_rows_value = (
        args.max_rows
        if args.max_rows is not None
        else (
            os.getenv("DLP_MAX_ROWS")
            or os.getenv("MAX_ROWS")
            or DEFAULT_MAX_ROWS
        )
    )

    try:
        max_rows = int(max_rows_value)

    except (TypeError, ValueError):
        parser.error(
            "Maximum rows must be a valid positive integer."
        )

    # --------------------------------------------------------
    # Resolve optional existing job name.
    # --------------------------------------------------------

    job_name = (
        args.job_name
        or os.getenv("DLP_JOB_NAME")
        or None
    )

    # --------------------------------------------------------
    # Validate configuration.
    # --------------------------------------------------------

    if not project_id:
        parser.error(
            "GCP project ID could not be determined."
        )

    if not dataset_id:
        parser.error(
            "BigQuery dataset ID cannot be empty."
        )

    if not table_id:
        parser.error(
            "BigQuery table ID cannot be empty."
        )

    if not location:
        parser.error(
            "Cloud DLP location cannot be empty."
        )

    if max_rows <= 0:
        parser.error(
            "Maximum rows must be greater than zero."
        )

    # --------------------------------------------------------
    # Return resolved configuration.
    # --------------------------------------------------------

    return {
        "project_id": project_id,
        "dataset_id": dataset_id,
        "table_id": table_id,
        "location": location,
        "max_rows": max_rows,
        "job_name": job_name,
    }


# ============================================================
# 6. CREATE GOOGLE CLOUD DLP CLIENT
# ============================================================

def create_dlp_client():
    """
    Create a Google Cloud DLP client.

    Authentication uses Application Default Credentials.
    """

    logger.info(
        "Connecting to Google Cloud DLP..."
    )

    client = dlp_v2.DlpServiceClient()

    logger.info(
        "DLP client created successfully."
    )

    return client


# ============================================================
# 7. CREATE BIGQUERY TABLE REFERENCE
# ============================================================

def create_table_reference(
    project_id,
    dataset_id,
    table_id,
):
    """
    Create a reference to the BigQuery table to inspect.
    """

    return dlp_v2.BigQueryTable(
        project_id=project_id,
        dataset_id=dataset_id,
        table_id=table_id,
    )


# ============================================================
# 8. CONFIGURE SENSITIVE INFORMATION DETECTION
# ============================================================

def create_inspect_config():
    """
    Configure the sensitive information types to detect.

    include_quote=False prevents matched source values from
    being included in the inspection findings.
    """

    return dlp_v2.InspectConfig(
        info_types=[
            dlp_v2.InfoType(name=info_type)
            for info_type in DEFAULT_INFO_TYPES
        ],

        min_likelihood=dlp_v2.Likelihood.POSSIBLE,

        include_quote=False,
    )


# ============================================================
# 9. START DLP INSPECTION JOB
# ============================================================

def start_inspection_job(
    client,
    project_id,
    dataset_id,
    table_id,
    location,
    max_rows,
):
    """
    Submit a new Cloud DLP inspection job for a BigQuery table.
    """

    # Construct the DLP parent resource.
    parent = (
        f"projects/{project_id}/locations/{location}"
    )

    # Identify the source BigQuery table.
    table_reference = create_table_reference(
        project_id,
        dataset_id,
        table_id,
    )

    # Configure sensitive information detection.
    inspect_config = create_inspect_config()

    # Configure BigQuery as the inspection source.
    storage_config = dlp_v2.StorageConfig(
        big_query_options=dlp_v2.BigQueryOptions(
            table_reference=table_reference,
            rows_limit=max_rows,
        )
    )

    # Combine inspection and storage configurations.
    inspect_job = dlp_v2.InspectJobConfig(
        inspect_config=inspect_config,
        storage_config=storage_config,
    )

    logger.info(
        "Submitting DLP inspection for %s.%s.%s",
        project_id,
        dataset_id,
        table_id,
    )

    logger.info(
        "Maximum rows to inspect: %s",
        max_rows,
    )

    logger.info(
        "Sensitive information types: %s",
        ", ".join(DEFAULT_INFO_TYPES),
    )

    # Submit the inspection request to Google Cloud.
    job = client.create_dlp_job(
        request={
            "parent": parent,
            "inspect_job": inspect_job,
        }
    )

    logger.info(
        "DLP inspection job submitted successfully."
    )

    logger.info(
        "Job name: %s",
        job.name,
    )

    return job.name


# ============================================================
# 10. NORMALIZE DLP JOB STATE
# ============================================================

def normalize_job_state(state):
    """
    Convert a DLP job state into a consistent readable name.

    Depending on the installed client library, the state
    can be represented as:

        DONE
        JOB_STATE_DONE
        An integer-backed enum value

    This function handles all three representations.
    """

    # Try the enum's name property first.
    state_name = getattr(
        state,
        "name",
        None,
    )

    if state_name is not None:

        state_name = str(state_name)

    else:

        # Convert integer-backed enum values.
        try:
            numeric_state = int(state)

            state_name = JOB_STATE_MAP.get(
                numeric_state,
                str(numeric_state),
            )

        except (TypeError, ValueError):

            state_name = str(state)

    # Remove any dotted enum representation.
    state_name = state_name.upper().split(".")[-1]

    # Remove the JOB_STATE_ prefix when present.
    if state_name.startswith("JOB_STATE_"):

        state_name = state_name[len("JOB_STATE_"):]

    return state_name


# ============================================================
# 11. DISPLAY AVAILABLE JOB ERRORS
# ============================================================

def display_job_errors(job):
    """
    Display errors reported by the DLP job, if available.

    The script checks the job's errors field dynamically
    so it does not fail if the installed API response
    does not expose that field.
    """

    errors = getattr(
        job,
        "errors",
        None,
    )

    if not errors:

        logger.info(
            "No DLP job errors were reported."
        )

        return

    logger.warning(
        "DLP job reported %s error(s).",
        len(errors),
    )

    for index, error in enumerate(errors, start=1):

        logger.warning(
            "DLP error %s: %s",
            index,
            error,
        )


# ============================================================
# 12. WAIT FOR INSPECTION JOB
# ============================================================

def wait_for_job(client, job_name):
    """
    Poll an existing DLP job until it completes, fails or times out.
    """

    logger.info(
        "Waiting for DLP inspection to finish..."
    )

    logger.info(
        "Monitoring job: %s",
        job_name,
    )

    start_time = time.monotonic()

    while True:

        # Retrieve the latest inspection job status.
        job = client.get_dlp_job(
            request={
                "name": job_name,
            }
        )

        # Read and normalize the current job state.
        state_name = normalize_job_state(job.state)

        logger.info(
            "Current DLP job state: %s",
            state_name,
        )

        # ----------------------------------------------------
        # Successful completion.
        # ----------------------------------------------------

        if state_name == "DONE":

            logger.info(
                "DLP inspection job reached DONE state."
            )

            return job

        # ----------------------------------------------------
        # Failed or canceled job.
        # ----------------------------------------------------

        if state_name in (
            "FAILED",
            "CANCELED",
        ):

            display_job_errors(job)

            raise RuntimeError(
                "DLP inspection did not complete successfully. "
                f"Job state: {state_name}"
            )

        # ----------------------------------------------------
        # Unexpected or unspecified job state.
        # ----------------------------------------------------

        if state_name in (
            "UNSPECIFIED",
            "0",
        ):

            logger.warning(
                "DLP job has an unspecified state."
            )

        # ----------------------------------------------------
        # Maximum waiting time.
        # ----------------------------------------------------

        elapsed_time = (
            time.monotonic() - start_time
        )

        if elapsed_time > MAX_WAIT_SECONDS:

            raise TimeoutError(
                "DLP inspection exceeded the maximum "
                "waiting time of "
                f"{MAX_WAIT_SECONDS} seconds."
            )

        # Wait before checking the job again.
        time.sleep(POLL_INTERVAL_SECONDS)


# ============================================================
# 13. EXTRACT INSPECTION RESULT
# ============================================================

def get_inspection_result(job):
    """
    Safely retrieve the DLP inspection result.

    Returns None if inspection details or results are missing.
    """

    inspect_details = getattr(
        job,
        "inspect_details",
        None,
    )

    if inspect_details is None:
        return None

    return getattr(
        inspect_details,
        "result",
        None,
    )


# ============================================================
# 14. DISPLAY INSPECTION RESULTS
# ============================================================

def display_results(job):
    """
    Display inspection statistics and findings.

    Returns:

        True  = Data was processed.
        False = Zero bytes processed or result unavailable.

    A zero-byte scan is INCONCLUSIVE. It must never be
    reported as proof that no sensitive information exists.
    """

    logger.info("=" * 65)

    logger.info(
        "CLOUD DLP INSPECTION RESULTS"
    )

    logger.info("=" * 65)

    # Display the completed job state.
    state_name = normalize_job_state(
        job.state
    )

    logger.info(
        "Final Job State: %s",
        state_name,
    )

    # Retrieve inspection result details.
    result = get_inspection_result(job)

    if result is None:

        logger.error(
            "Inspection result details are unavailable."
        )

        logger.error(
            "Scan outcome: INCONCLUSIVE."
        )

        return False

    # --------------------------------------------------------
    # Display processed and estimated bytes.
    # --------------------------------------------------------

    processed_bytes = getattr(
        result,
        "processed_bytes",
        0,
    )

    estimated_bytes = getattr(
        result,
        "total_estimated_bytes",
        0,
    )

    logger.info(
        "Bytes Processed: %s",
        f"{processed_bytes:,}",
    )

    logger.info(
        "Estimated Total Bytes: %s",
        f"{estimated_bytes:,}",
    )

    # --------------------------------------------------------
    # Display job errors.
    # --------------------------------------------------------

    display_job_errors(job)

    # --------------------------------------------------------
    # Detect zero-byte scans.
    # --------------------------------------------------------

    if processed_bytes <= 0:

        logger.warning("=" * 65)

        logger.warning(
            "SCAN OUTCOME: INCONCLUSIVE"
        )

        logger.warning(
            "Cloud DLP completed the job but processed "
            "zero bytes."
        )

        logger.warning(
            "No conclusion can be made about whether "
            "the BigQuery table contains sensitive data."
        )

        logger.warning(
            "Investigate table access, source configuration "
            "and DLP inspection results before trying again."
        )

        logger.warning("=" * 65)

        return False

    # --------------------------------------------------------
    # Retrieve findings grouped by information type.
    # --------------------------------------------------------

    statistics = getattr(
        result,
        "info_type_stats",
        None,
    ) or []

    logger.info("-" * 65)

    logger.info(
        "SENSITIVE INFORMATION FINDINGS"
    )

    logger.info("-" * 65)

    total_findings = 0

    # Display findings for each information type.
    for statistic in statistics:

        info_type_object = getattr(
            statistic,
            "info_type",
            None,
        )

        info_type = getattr(
            info_type_object,
            "name",
            "UNKNOWN",
        )

        count = getattr(
            statistic,
            "count",
            0,
        )

        total_findings += count

        logger.info(
            "Information Type: %-35s | Findings: %s",
            info_type,
            f"{count:,}",
        )

    # --------------------------------------------------------
    # Display final scan outcome.
    # --------------------------------------------------------

    logger.info("-" * 65)

    logger.info(
        "TOTAL FINDINGS: %s",
        f"{total_findings:,}",
    )

    if total_findings > 0:

        logger.warning(
            "SCAN OUTCOME: SENSITIVE INFORMATION DETECTED."
        )

    else:

        logger.info(
            "SCAN OUTCOME: NO FINDINGS REPORTED "
            "IN THE PROCESSED DATA."
        )

    logger.info("=" * 65)

    logger.info(
        "Note: Detection does not modify, mask or secure "
        "the original BigQuery data."
    )

    return True


# ============================================================
# 15. MAIN EXECUTION FUNCTION
# ============================================================

def main():
    """
    Execute the complete Cloud DLP scanning workflow.

    If an existing job name is provided, monitor that job.

    Otherwise, submit a new inspection job.
    """

    # Resolve configuration.
    config = resolve_configuration()

    project_id = config["project_id"]
    dataset_id = config["dataset_id"]
    table_id = config["table_id"]
    location = config["location"]
    max_rows = config["max_rows"]
    existing_job_name = config["job_name"]

    # Display configuration.
    logger.info("=" * 65)

    logger.info(
        "STARTING CLOUD DLP SCANNER"
    )

    logger.info("=" * 65)

    logger.info(
        "GCP Project: %s",
        project_id,
    )

    logger.info(
        "BigQuery Dataset: %s",
        dataset_id,
    )

    logger.info(
        "BigQuery Table: %s",
        table_id,
    )

    logger.info(
        "DLP Location: %s",
        location,
    )

    logger.info(
        "Maximum Rows: %s",
        max_rows,
    )

    try:

        # STEP 1: Create the DLP client.
        client = create_dlp_client()

        # STEP 2: Decide whether to reuse an existing job
        # or submit a new inspection job.

        if existing_job_name:

            logger.info(
                "Existing DLP job supplied. "
                "No new inspection job will be created."
            )

            job_name = existing_job_name

        else:

            logger.info(
                "No existing job supplied. "
                "Submitting a new inspection job."
            )

            job_name = start_inspection_job(
                client=client,
                project_id=project_id,
                dataset_id=dataset_id,
                table_id=table_id,
                location=location,
                max_rows=max_rows,
            )

        # STEP 3: Wait for inspection completion.
        completed_job = wait_for_job(
            client=client,
            job_name=job_name,
        )

        # STEP 4: Display inspection results.
        data_processed = display_results(
            completed_job
        )

        # STEP 5: Handle inconclusive scans.
        if not data_processed:

            logger.error(
                "DLP scanner finished with an "
                "INCONCLUSIVE result."
            )

            sys.exit(2)

        # STEP 6: Report successful execution.
        logger.info(
            "DLP scanner execution completed successfully."
        )

    except (
        GoogleAPICallError,
        RuntimeError,
        TimeoutError,
    ) as error:

        logger.exception(
            "DLP scanner failed: %s",
            error,
        )

        sys.exit(1)

    except Exception as error:

        logger.exception(
            "Unexpected DLP scanner error: %s",
            error,
        )

        sys.exit(1)


# ============================================================
# 16. PYTHON ENTRY POINT
# ============================================================

if __name__ == "__main__":

    main()
