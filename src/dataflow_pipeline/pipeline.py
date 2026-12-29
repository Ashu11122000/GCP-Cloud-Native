
# ============================================================
# GCP CLOUD-NATIVE DATA PLATFORM
# FILE: src/dataflow_pipeline/pipeline.py
#
# PURPOSE:
# Implement a streaming ETL pipeline using Apache Beam.
#
# EXECUTION MODES:
#
# 1. LOCAL MODE:
#    - Reads JSONL records from a local file.
#    - Uses DirectRunner / PrismRunner.
#    - Validates and transforms records.
#    - Deduplicates order IDs globally across the bounded file.
#    - Writes valid and invalid records to local JSONL files.
#
# 2. CLOUD MODE:
#    - Reads messages from a Pub/Sub subscription.
#    - Uses DataflowRunner.
#    - Validates and transforms records.
#    - Applies event-time windowing and window-level deduplication.
#    - Writes valid and invalid records to BigQuery staging tables.
#
# IMPORTANT:
# - Pub/Sub schema validation checks message structure.
# - This pipeline performs business validation.
# - Cloud window-level deduplication does not guarantee global uniqueness.
# - BigQuery SQL must perform final global deduplication.
# - BigQuery streaming inserts are not an exactly-once guarantee.
# - BigLake and Cloud DLP are separate platform components.
# ============================================================


# ============================================================
# 1. IMPORT REQUIRED LIBRARIES
# ============================================================

# Read command-line arguments.
import argparse

# Convert JSON messages into Python objects and back.
import json

# Record pipeline activity and errors.
import logging

# Validate email addresses.
import re

# Generate unique identifiers for error records.
import uuid

# Work with UTC timestamps.
from datetime import datetime, timezone

# Perform accurate monetary calculations.
from decimal import Decimal, InvalidOperation, ROUND_HALF_UP

# Manage local file and folder paths.
from pathlib import Path

# Apache Beam data processing framework.
import apache_beam as beam

# Apache Beam pipeline configuration.
from apache_beam.options.pipeline_options import (
    PipelineOptions,
    SetupOptions,
    StandardOptions,
    GoogleCloudOptions,
)

# Apache Beam event-time triggers.
from apache_beam.transforms import trigger


# ============================================================
# 2. LOGGING AND PIPELINE CONFIGURATION
# ============================================================

# Configure logging.
logging.basicConfig(
    level=logging.INFO,
    format=(
        "%(asctime)s %(levelname)s "
        "[orders-streaming] %(message)s"
    ),
)

# Create a dedicated logger.
logger = logging.getLogger("orders-streaming")

# Output tag for valid records.
VALID_TAG = "valid"

# Output tag for invalid records.
ERROR_TAG = "error"

# Flag an event as late if it is older than five minutes
# compared with its processing/ingestion timestamp.
LATE_THRESHOLD_SECONDS = 300

# Cloud event-time window size: 60 seconds.
WINDOW_SIZE_SECONDS = 60

# Cloud allowed lateness: one hour.
ALLOWED_LATENESS_SECONDS = 3600

# Maximum raw payload size retained in an error record.
MAX_ERROR_PAYLOAD_LENGTH = 1000

# Basic email validation pattern.
EMAIL_PATTERN = re.compile(
    r"^[^@\s]+@[^@\s]+\.[^@\s]+$"
)

# Supported source-format values.
SUPPORTED_SOURCE_FORMATS = {
    "json",
    "avro",
    "parquet",
}


# ============================================================
# 3. BIGQUERY VALID-RECORD SCHEMA
# ============================================================

# This schema must match:
# - The output produced by ParseValidateTransformFn.
# - raw.orders_stream_staging in BigQuery.
# - The destination schema used by the SQL transformations.

VALID_BQ_SCHEMA = (
    "order_id:STRING,"
    "customer_email:STRING,"
    "region:STRING,"
    "product_name:STRING,"
    "quantity:INTEGER,"
    "unit_price:FLOAT,"
    "total_amount:FLOAT,"
    "order_tier:STRING,"
    "order_timestamp:TIMESTAMP,"
    "order_date:DATE,"
    "ingestion_mode:STRING,"
    "is_late_arrival:BOOLEAN,"
    "ingested_at:TIMESTAMP"
)


# ============================================================
# 4. BIGQUERY ERROR-RECORD SCHEMA
# ============================================================

# This schema must match raw.error_records.

ERROR_BQ_SCHEMA = (
    "error_id:STRING,"
    "pipeline_stage:STRING,"
    "error_reason:STRING,"
    "raw_payload:STRING,"
    "failed_at:TIMESTAMP"
)


# ============================================================
# 5. COMMON HELPER FUNCTIONS
# ============================================================

def get_utc_timestamp():
    """
    Return the current UTC timestamp.

    Microseconds are retained to improve ingestion-time
    ordering when multiple records arrive close together.
    """

    return datetime.now(timezone.utc)


def format_utc_timestamp(timestamp):
    """
    Convert a timezone-aware datetime into ISO 8601 UTC format.
    """

    return (
        timestamp.astimezone(timezone.utc)
        .isoformat()
        .replace("+00:00", "Z")
    )


def parse_event_timestamp(raw_timestamp):
    """
    Parse an incoming ISO 8601 event timestamp.

    If the input does not contain a timezone,
    UTC is assumed.
    """

    # Convert the supplied timestamp into text.
    timestamp_text = str(raw_timestamp).strip()

    # Convert the Z suffix into an ISO-compatible UTC offset.
    if timestamp_text.endswith("Z"):
        timestamp_text = (
            timestamp_text[:-1] + "+00:00"
        )

    # Parse the timestamp.
    parsed_timestamp = datetime.fromisoformat(
        timestamp_text
    )

    # Assume UTC if the timestamp has no timezone.
    if parsed_timestamp.tzinfo is None:
        parsed_timestamp = parsed_timestamp.replace(
            tzinfo=timezone.utc
        )

    # Return the normalized UTC timestamp.
    return parsed_timestamp.astimezone(timezone.utc)


def validate_quantity(value):
    """
    Validate quantity.

    Quantity must be a positive whole number.
    """

    # Boolean values must not be accepted as integers.
    if isinstance(value, bool):
        raise ValueError(
            "Quantity must be a positive whole number"
        )

    # Convert the value into Decimal.
    quantity_decimal = Decimal(str(value))

    # Reject NaN and infinite values.
    if not quantity_decimal.is_finite():
        raise ValueError(
            "Quantity must be a finite number"
        )

    # Reject fractional quantities.
    if quantity_decimal != quantity_decimal.to_integral_value():
        raise ValueError(
            "Quantity must be a whole number"
        )

    # Convert the validated quantity to integer.
    quantity = int(quantity_decimal)

    # Reject zero and negative values.
    if quantity <= 0:
        raise ValueError(
            "Quantity must be greater than zero"
        )

    return quantity


def validate_unit_price(value):
    """
    Validate unit price.

    Unit price must be a finite positive number.
    """

    # Boolean values are not valid monetary amounts.
    if isinstance(value, bool):
        raise ValueError(
            "Unit price must be a positive number"
        )

    # Convert the value into Decimal.
    price_decimal = Decimal(str(value))

    # Reject NaN and infinite values.
    if not price_decimal.is_finite():
        raise ValueError(
            "Unit price must be a finite number"
        )

    # Reject zero and negative prices.
    if price_decimal <= 0:
        raise ValueError(
            "Unit price must be greater than zero"
        )

    return price_decimal


# ============================================================
# 6. RECORD PARSING, VALIDATION, AND TRANSFORMATION
# ============================================================

class ParseValidateTransformFn(beam.DoFn):
    """
    Parse, validate, and transform incoming order messages.

    Successful records are emitted through VALID_TAG.

    Failed records are emitted through ERROR_TAG.
    """

    def process(self, element):

        # Pub/Sub messages are bytes.
        # Local JSONL records are strings.
        if isinstance(element, bytes):
            raw_payload = element.decode(
                "utf-8",
                errors="replace",
            )
        else:
            raw_payload = str(element)

        # Remove unnecessary surrounding spaces.
        raw_payload = raw_payload.strip()

        # Capture the processing timestamp.
        ingested_at = get_utc_timestamp()

        try:

            # ------------------------------------------
            # 6A. PARSE JSON
            # ------------------------------------------

            # Convert JSON text into a Python object.
            record = json.loads(raw_payload)

            # Require a JSON object.
            if not isinstance(record, dict):
                raise ValueError(
                    "Payload must be a JSON object"
                )

            # ------------------------------------------
            # 6B. VALIDATE REQUIRED FIELDS
            # ------------------------------------------

            # These fields are required by the pipeline
            # and the Pub/Sub message schema.
            required_fields = [
                "orderId",
                "custEmail",
                "region",
                "productName",
                "quantity",
                "unitPrice",
                "orderTs",
                "sourceFormat",
            ]

            # Find missing, null, or empty required values.
            missing_fields = [
                field
                for field in required_fields
                if (
                    field not in record
                    or record[field] is None
                    or (
                        isinstance(record[field], str)
                        and not record[field].strip()
                    )
                )
            ]

            # Reject records with missing required fields.
            if missing_fields:
                raise ValueError(
                    f"Missing required fields: {missing_fields}"
                )

            # ------------------------------------------
            # 6C. VALIDATE ORDER ID
            # ------------------------------------------

            # Normalize the order ID.
            order_id = str(
                record["orderId"]
            ).strip()

            if not order_id:
                raise ValueError(
                    "Order ID cannot be empty"
                )

            # ------------------------------------------
            # 6D. VALIDATE CUSTOMER EMAIL
            # ------------------------------------------

            # Normalize the email address.
            email = str(
                record["custEmail"]
            ).strip().lower()

            # Validate the email format.
            if not EMAIL_PATTERN.fullmatch(email):
                raise ValueError(
                    "Invalid customer email format"
                )

            # ------------------------------------------
            # 6E. VALIDATE REGION
            # ------------------------------------------

            # Normalize the region.
            region = str(
                record["region"]
            ).strip().upper()

            if not region:
                raise ValueError(
                    "Region cannot be empty"
                )

            # ------------------------------------------
            # 6F. VALIDATE PRODUCT NAME
            # ------------------------------------------

            # Normalize the product name.
            product_name = str(
                record["productName"]
            ).strip()

            if not product_name:
                raise ValueError(
                    "Product name cannot be empty"
                )

            # ------------------------------------------
            # 6G. VALIDATE SOURCE FORMAT
            # ------------------------------------------

            # Normalize the source format.
            source_format = str(
                record["sourceFormat"]
            ).strip().lower()

            # Reject unsupported source formats.
            if source_format not in SUPPORTED_SOURCE_FORMATS:
                raise ValueError(
                    f"Unsupported source format: {source_format}"
                )

            # ------------------------------------------
            # 6H. VALIDATE QUANTITY
            # ------------------------------------------

            quantity = validate_quantity(
                record["quantity"]
            )

            # ------------------------------------------
            # 6I. VALIDATE UNIT PRICE
            # ------------------------------------------

            unit_price_decimal = validate_unit_price(
                record["unitPrice"]
            )

            # Calculate total amount using Decimal.
            total_amount_decimal = (
                unit_price_decimal * quantity
            ).quantize(
                Decimal("0.01"),
                rounding=ROUND_HALF_UP,
            )

            # Convert monetary values into BigQuery FLOAT values.
            unit_price = float(
                unit_price_decimal
            )

            total_amount = float(
                total_amount_decimal
            )

            # ------------------------------------------
            # 6J. VALIDATE EVENT TIMESTAMP
            # ------------------------------------------

            # Parse and normalize the event timestamp.
            event_timestamp = parse_event_timestamp(
                record["orderTs"]
            )

            # Calculate event age in seconds.
            lag_seconds = (
                ingested_at - event_timestamp
            ).total_seconds()

            # Flag events older than five minutes.
            is_late = (
                lag_seconds > LATE_THRESHOLD_SECONDS
            )

            # Log only the order ID and lag.
            # Do not log the raw payload because it may contain PII.
            if is_late:
                logger.warning(
                    "Late event detected: order_id=%s lag_seconds=%.1f",
                    order_id,
                    lag_seconds,
                )

            # ------------------------------------------
            # 6K. APPLY BUSINESS TRANSFORMATIONS
            # ------------------------------------------

            # Classify orders based on total amount.
            order_tier = (
                "HIGH"
                if total_amount >= 100.0
                else "STANDARD"
            )

            # Create the standardized output record.
            clean_row = {
                "order_id": order_id,
                "customer_email": email,
                "region": region,
                "product_name": product_name,
                "quantity": quantity,
                "unit_price": unit_price,
                "total_amount": total_amount,
                "order_tier": order_tier,
                "order_timestamp": format_utc_timestamp(
                    event_timestamp
                ),
                "order_date": event_timestamp.strftime(
                    "%Y-%m-%d"
                ),
                "ingestion_mode": "STREAMING",
                "is_late_arrival": is_late,
                "ingested_at": format_utc_timestamp(
                    ingested_at
                ),
            }

            # Assign the original event timestamp to the Beam record.
            # Beam uses this timestamp for event-time window assignment.
            timestamped_record = beam.window.TimestampedValue(
                clean_row,
                event_timestamp.timestamp(),
            )

            # Emit the valid record.
            yield beam.pvalue.TaggedOutput(
                VALID_TAG,
                timestamped_record,
            )

        except (
            json.JSONDecodeError,
            ValueError,
            TypeError,
            InvalidOperation,
            OverflowError,
        ) as exc:

            # Log the rejection reason without exposing raw customer data.
            logger.error(
                "Message rejected: reason=%s",
                str(exc),
            )

            # Create a structured error record.
            error_row = {
                "error_id": str(uuid.uuid4()),
                "pipeline_stage": "STREAMING_ETL",
                "error_reason": str(exc),
                "raw_payload": raw_payload[
                    :MAX_ERROR_PAYLOAD_LENGTH
                ],
                "failed_at": format_utc_timestamp(
                    ingested_at
                ),
            }

            # Emit the failed record through ERROR_TAG.
            yield beam.pvalue.TaggedOutput(
                ERROR_TAG,
                error_row,
            )

        except Exception:

            # Log unexpected errors with traceback.
            # Avoid including the raw customer payload.
            logger.exception(
                "Unexpected processing failure"
            )

            # Re-raise unexpected errors.
            raise


# ============================================================
# 7. WINDOWED DEDUPLICATION FUNCTION
# ============================================================

def deduplicate_windowed_group(keyed_records):
    """
    Deduplicate records with the same order ID
    inside one Beam window/pane grouping.

    The record with the latest ingestion timestamp is retained.

    IMPORTANT:
    Cloud mode uses event-time windows.
    This function does not guarantee global uniqueness
    across different windows or repeated panes.
    """

    # Separate order ID and grouped records.
    order_id, records = keyed_records

    # Convert the iterable into a list.
    records_list = list(records)

    # Return nothing if the group is unexpectedly empty.
    if not records_list:
        return None

    # Sort by ingestion timestamp, newest first.
    records_list.sort(
        key=lambda row: row["ingested_at"],
        reverse=True,
    )

    # Log duplicate records within this grouping.
    if len(records_list) > 1:
        logger.info(
            "Duplicates found in grouping: order_id=%s count=%s",
            order_id,
            len(records_list),
        )

    # Return only the newest record in this grouping.
    return records_list[0]


# ============================================================
# 8. WRITE LOCAL OUTPUT FILES
# ============================================================

def write_local_outputs(
    deduplicated_records,
    error_records,
    output_directory,
):
    """
    Write valid and invalid records to local JSONL files.
    """

    # Remove an empty grouping result, if present.
    valid_records = (
        deduplicated_records
        | "RemoveEmptyLocalGroups"
        >> beam.Filter(
            lambda row: row is not None
        )
    )

    # Convert valid dictionaries to JSON strings.
    valid_json = (
        valid_records
        | "FormatLocalValidJSON"
        >> beam.Map(
            lambda row: json.dumps(
                row,
                sort_keys=True,
            )
        )
    )

    # Write valid records.
    (
        valid_json
        | "WriteLocalValidRecords"
        >> beam.io.WriteToText(
            str(output_directory / "valid_stream"),
            file_name_suffix=".jsonl",
            shard_name_template="",
        )
    )

    # Convert error dictionaries to JSON strings.
    error_json = (
        error_records
        | "FormatLocalErrorJSON"
        >> beam.Map(
            lambda row: json.dumps(
                row,
                sort_keys=True,
            )
        )
    )

    # Write error records separately.
    (
        error_json
        | "WriteLocalErrorRecords"
        >> beam.io.WriteToText(
            str(output_directory / "error_stream"),
            file_name_suffix=".jsonl",
            shard_name_template="",
        )
    )


# ============================================================
# 9. WRITE OUTPUT RECORDS TO BIGQUERY
# ============================================================

def write_bigquery_outputs(
    deduplicated_records,
    error_records,
    valid_table,
    error_table,
):
    """
    Append valid and invalid records to BigQuery staging tables.

    CREATE_NEVER means the destination tables must already exist.
    """

    # Remove empty grouping results.
    valid_records = (
        deduplicated_records
        | "RemoveEmptyCloudGroups"
        >> beam.Filter(
            lambda row: row is not None
        )
    )

    # Write valid records to the BigQuery staging table.
    (
        valid_records
        | "WriteValidRecordsToBigQuery"
        >> beam.io.WriteToBigQuery(
            table=valid_table,
            schema=VALID_BQ_SCHEMA,
            method=(
                beam.io.WriteToBigQuery.Method.STREAMING_INSERTS
            ),
            write_disposition=(
                beam.io.BigQueryDisposition.WRITE_APPEND
            ),
            create_disposition=(
                beam.io.BigQueryDisposition.CREATE_NEVER
            ),
        )
    )

    # Write invalid records to the BigQuery error table.
    (
        error_records
        | "WriteErrorRecordsToBigQuery"
        >> beam.io.WriteToBigQuery(
            table=error_table,
            schema=ERROR_BQ_SCHEMA,
            method=(
                beam.io.WriteToBigQuery.Method.STREAMING_INSERTS
            ),
            write_disposition=(
                beam.io.BigQueryDisposition.WRITE_APPEND
            ),
            create_disposition=(
                beam.io.BigQueryDisposition.CREATE_NEVER
            ),
        )
    )


# ============================================================
# 10. MAIN PIPELINE EXECUTION FUNCTION
# ============================================================

def run():

    # ------------------------------------------
    # 10A. DEFINE COMMAND-LINE ARGUMENTS
    # ------------------------------------------

    parser = argparse.ArgumentParser(
        description=(
            "GCP Orders Streaming ETL using Apache Beam"
        )
    )

    # Select local or cloud execution.
    parser.add_argument(
        "--mode",
        choices=["local", "cloud"],
        default="local",
        help=(
            "Select local DirectRunner or "
            "cloud DataflowRunner mode."
        ),
    )

    # Local input JSONL file.
    parser.add_argument(
        "--input_file",
        default="data/stream_events.jsonl",
        help="Local JSONL input file path.",
    )

    # Local output directory.
    parser.add_argument(
        "--output_dir",
        default="output",
        help="Local output directory.",
    )

    # Pub/Sub subscription for cloud execution.
    parser.add_argument(
        "--input_subscription",
        default="",
        help="Full Pub/Sub subscription resource path.",
    )

    # BigQuery valid staging table.
    parser.add_argument(
        "--output_table",
        default="",
        help="BigQuery valid-record staging table.",
    )

    # BigQuery error table.
    parser.add_argument(
        "--error_table",
        default="",
        help="BigQuery error-record table.",
    )

    # Parse application-specific arguments.
    # Remaining arguments are passed to Beam.
    known_args, beam_args = parser.parse_known_args()

    # Create Beam pipeline options.
    options = PipelineOptions(beam_args)

    # Allow Beam to serialize the main Python session.
    options.view_as(
        SetupOptions
    ).save_main_session = True

    # ------------------------------------------
    # 10B. VALIDATE CLOUD CONFIGURATION
    # ------------------------------------------

    if known_args.mode == "cloud":

        # Enable streaming execution.
        options.view_as(
            StandardOptions
        ).streaming = True

        # Read Google Cloud options.
        google_cloud_options = options.view_as(
            GoogleCloudOptions
        )

        # Read the selected runner.
        runner = options.view_as(
            StandardOptions
        ).runner

        # Require DataflowRunner.
        if runner != "DataflowRunner":
            parser.error(
                "Cloud mode requires --runner=DataflowRunner"
            )

        # Require project ID.
        if not google_cloud_options.project:
            parser.error(
                "Cloud mode requires --project"
            )

        # Require region.
        if not google_cloud_options.region:
            parser.error(
                "Cloud mode requires --region"
            )

        # Require GCS staging location.
        if not google_cloud_options.staging_location:
            parser.error(
                "Cloud mode requires --staging_location"
            )

        # Require GCS temporary location.
        if not google_cloud_options.temp_location:
            parser.error(
                "Cloud mode requires --temp_location"
            )

        # Require Pub/Sub subscription.
        if not known_args.input_subscription:
            parser.error(
                "--input_subscription is required in cloud mode"
            )

        # Require BigQuery valid staging table.
        if not known_args.output_table:
            parser.error(
                "--output_table is required in cloud mode"
            )

        # Require BigQuery error table.
        if not known_args.error_table:
            parser.error(
                "--error_table is required in cloud mode"
            )

    # ------------------------------------------
    # 10C. VALIDATE LOCAL CONFIGURATION
    # ------------------------------------------

    else:

        # Convert input file into a Path object.
        input_path = Path(
            known_args.input_file
        )

        # Verify that the input file exists.
        if not input_path.is_file():
            parser.error(
                f"Local input file does not exist: {input_path}"
            )

        # Create the output directory if needed.
        Path(
            known_args.output_dir
        ).mkdir(
            parents=True,
            exist_ok=True,
        )

    # Log the selected execution mode.
    logger.info(
        "Starting orders streaming pipeline in %s mode",
        known_args.mode,
    )

    # ------------------------------------------
    # 10D. CREATE THE BEAM PIPELINE
    # ------------------------------------------

    # The context manager waits for bounded local
    # pipelines to finish and handles pipeline resources.
    with beam.Pipeline(options=options) as pipeline:

        # ------------------------------------------
        # 10E. READ INPUT DATA
        # ------------------------------------------

        if known_args.mode == "local":

            # Read records from the local JSONL file.
            input_records = (
                pipeline
                | "ReadLocalJSONL"
                >> beam.io.ReadFromText(
                    known_args.input_file
                )
            )

        else:

            # Read message payloads from Pub/Sub.
            # Pub/Sub attributes are not needed here.
            input_records = (
                pipeline
                | "ReadFromPubSubSubscription"
                >> beam.io.ReadFromPubSub(
                    subscription=(
                        known_args.input_subscription
                    ),
                    with_attributes=False,
                )
            )

        # ------------------------------------------
        # 10F. PARSE, VALIDATE, AND TRANSFORM
        # ------------------------------------------

        # Apply the processing function.
        # Separate valid and invalid records using tags.
        processing_results = (
            input_records
            | "ParseValidateTransform"
            >> beam.ParDo(
                ParseValidateTransformFn()
            ).with_outputs(
                VALID_TAG,
                ERROR_TAG,
            )
        )

        # Extract valid records.
        valid_records = processing_results[
            VALID_TAG
        ]

        # Extract invalid records.
        error_records = processing_results[
            ERROR_TAG
        ]

        # ------------------------------------------
        # 10G. APPLY THE APPROPRIATE WINDOWING
        # ------------------------------------------

        if known_args.mode == "local":

            # Local input is a bounded file.
            #
            # Use one global window so all records in the
            # test file can be grouped by order ID together.
            #
            # This gives the local test a true global
            # deduplication result across that input file.
            windowed_records = (
                valid_records
                | "ApplyLocalGlobalWindow"
                >> beam.WindowInto(
                    beam.window.GlobalWindows()
                )
            )

        else:

            # Cloud input is an unbounded Pub/Sub stream.
            #
            # Use fixed 60-second event-time windows.
            windowed_records = (
                valid_records
                | "ApplyCloudEventTimeWindows"
                >> beam.WindowInto(
                    beam.window.FixedWindows(
                        WINDOW_SIZE_SECONDS
                    ),

                    # Emit after the event-time watermark passes.
                    # Fire another pane when a late event arrives.
                    trigger=trigger.AfterWatermark(
                        late=trigger.AfterCount(1)
                    ),

                    # Do not accumulate earlier pane contents
                    # into later panes.
                    #
                    # This reduces repeated pane contents,
                    # but does not guarantee global uniqueness.
                    accumulation_mode=(
                        trigger.AccumulationMode.DISCARDING
                    ),

                    # Retain window state for late events
                    # for up to one hour.
                    allowed_lateness=(
                        ALLOWED_LATENESS_SECONDS
                    ),
                )
            )

        # ------------------------------------------
        # 10H. GROUP RECORDS BY ORDER ID
        # ------------------------------------------

        # Create key-value pairs using order ID.
        keyed_records = (
            windowed_records
            | "KeyRecordsByOrderId"
            >> beam.Map(
                lambda row: (
                    row["order_id"],
                    row,
                )
            )
        )

        # Group records with the same order ID
        # within the selected window and pane.
        grouped_records = (
            keyed_records
            | "GroupRecordsByOrderId"
            >> beam.GroupByKey()
        )

        # ------------------------------------------
        # 10I. DEDUPLICATE GROUPED RECORDS
        # ------------------------------------------

        # Retain the newest-ingested record
        # from each grouped collection.
        deduplicated_records = (
            grouped_records
            | "DeduplicateOrderRecords"
            >> beam.Map(
                deduplicate_windowed_group
            )
        )

        # ------------------------------------------
        # 10J. WRITE OUTPUTS
        # ------------------------------------------

        if known_args.mode == "local":

            # Convert output directory into a Path object.
            output_directory = Path(
                known_args.output_dir
            )

            # Write valid and error records locally.
            write_local_outputs(
                deduplicated_records,
                error_records,
                output_directory,
            )

        else:

            # Append valid and error records to BigQuery.
            write_bigquery_outputs(
                deduplicated_records,
                error_records,
                known_args.output_table,
                known_args.error_table,
            )

    # Log pipeline completion.
    logger.info(
        "Pipeline execution completed or was successfully submitted."
    )


# ============================================================
# 11. PYTHON ENTRY POINT
# ============================================================

# Execute the pipeline only when this file is run directly.
if __name__ == "__main__":

    # Start pipeline execution.
    run()
