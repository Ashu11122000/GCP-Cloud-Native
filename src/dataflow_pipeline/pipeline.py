
# ============================================================
# GCP CLOUD-NATIVE DATA PLATFORM
# FILE: src/dataflow_pipeline/pipeline.py
#
# PURPOSE:
# Implement the streaming ETL pipeline using Apache Beam.
#
# EXECUTION MODES:
#
# 1. LOCAL MODE:
#    Reads JSONL records from the local filesystem.
#    Processes records using Apache Beam DirectRunner.
#    Writes valid records and errors to local JSONL files.
#
# 2. CLOUD MODE:
#    Reads messages from a Google Cloud Pub/Sub subscription.
#    Processes messages using Apache Beam DataflowRunner.
#    Writes valid records to a BigQuery staging table.
#    Writes invalid records to a BigQuery error table.
#
# STREAMING ARCHITECTURE:
#
# Local JSONL producer / Cloud Run API
#              |
#              v
#     Pub/Sub Schema Registry
#              |
#              v
#        Pub/Sub Topic
#              |
#              v
#        Subscription
#              |
#              v
#       Apache Beam / Dataflow
#              |
#       Parse and Validate
#              |
#       Transform and Window
#              |
#         Deduplicate
#              |
#       +------+------+
#       |             |
#       v             v
#    Valid          Invalid
#       |             |
#       v             v
#   BigQuery       BigQuery
#   Staging        Error Table
#       |
#       v
#   BigQuery SQL
#       |
#       v
# processed.orders
#
# IMPORTANT:
# Pub/Sub Schema Registry validates message structure before
# publishing. This pipeline performs business validation.
#
# BigLake and Cloud DLP are separate platform components.
# They are not directly implemented in this Beam pipeline.
# ============================================================


# ============================================================
# 1. IMPORT REQUIRED LIBRARIES
# ============================================================

# Import argparse to read command-line arguments.
import argparse

# Import json to parse incoming JSON messages.
import json

# Import logging to record pipeline activity and errors.
import logging

# Import re to validate email addresses using a basic pattern.
import re

# Import uuid to generate unique error identifiers.
import uuid

# Import datetime utilities for UTC timestamps.
from datetime import datetime, timezone

# Import Decimal for safer monetary calculations.
from decimal import Decimal, InvalidOperation, ROUND_HALF_UP

# Import Path to manage local file and folder paths.
from pathlib import Path

# Import Apache Beam for distributed data processing.
import apache_beam as beam

# Import Beam pipeline configuration classes.
from apache_beam.options.pipeline_options import (
    PipelineOptions,
    SetupOptions,
    StandardOptions,
    GoogleCloudOptions,
)

# Import Beam trigger functionality for event-time windowing.
from apache_beam.transforms import trigger


# ============================================================
# 2. CONFIGURE LOGGING AND PIPELINE CONSTANTS
# ============================================================

# Configure logging for local and cloud execution.
logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s [orders-streaming] %(message)s",
)

# Create a dedicated pipeline logger.
logger = logging.getLogger("orders-streaming")

# Define the output tag for successfully processed records.
VALID_TAG = "valid"

# Define the output tag for failed records.
ERROR_TAG = "error"

# Flag events that are more than five minutes older than ingestion time.
LATE_THRESHOLD_SECONDS = 300

# Group events into fixed 60-second event-time windows.
WINDOW_SIZE_SECONDS = 60

# Allow late events for up to one hour after their window closes.
ALLOWED_LATENESS_SECONDS = 3600

# Define the maximum length retained for a failed raw message.
MAX_ERROR_PAYLOAD_LENGTH = 1000

# Define a simple email validation pattern.
EMAIL_PATTERN = re.compile(
    r"^[^@\s]+@[^@\s]+\.[^@\s]+$"
)


# ============================================================
# 3. DEFINE THE BIGQUERY VALID-RECORD SCHEMA
# ============================================================

# These fields must match the transformed output records.
# The BigQuery staging table must have this compatible schema.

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
# 4. DEFINE THE BIGQUERY ERROR-RECORD SCHEMA
# ============================================================

# These fields describe records rejected during parsing
# or business validation.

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
    # Return the current UTC timestamp without microseconds.
    return datetime.now(timezone.utc).replace(microsecond=0)


def format_utc_timestamp(timestamp):
    # Convert a timezone-aware datetime into ISO 8601 UTC format.
    return (
        timestamp.astimezone(timezone.utc)
        .isoformat()
        .replace("+00:00", "Z")
    )


def parse_event_timestamp(raw_timestamp):
    # Convert the input timestamp into a string.
    timestamp_text = str(raw_timestamp).strip()

    # Convert the UTC Z suffix into an ISO-compatible timezone offset.
    if timestamp_text.endswith("Z"):
        timestamp_text = timestamp_text[:-1] + "+00:00"

    # Parse the ISO 8601 timestamp.
    parsed_timestamp = datetime.fromisoformat(timestamp_text)

    # Assume UTC if the source did not specify a timezone.
    if parsed_timestamp.tzinfo is None:
        parsed_timestamp = parsed_timestamp.replace(
            tzinfo=timezone.utc
        )

    # Normalize the timestamp to UTC.
    return parsed_timestamp.astimezone(timezone.utc)


def validate_quantity(value):
    # Reject Boolean values because Python treats them as integers.
    if isinstance(value, bool):
        raise ValueError("Quantity must be a positive whole number")

    # Convert the supplied value into Decimal.
    quantity_decimal = Decimal(str(value))

    # Reject NaN and infinite values.
    if not quantity_decimal.is_finite():
        raise ValueError("Quantity must be a finite number")

    # Reject values containing fractional quantities.
    if quantity_decimal != quantity_decimal.to_integral_value():
        raise ValueError("Quantity must be a whole number")

    # Convert the validated value into an integer.
    quantity = int(quantity_decimal)

    # Reject zero and negative quantities.
    if quantity <= 0:
        raise ValueError("Quantity must be greater than zero")

    # Return the validated quantity.
    return quantity


def validate_unit_price(value):
    # Reject Boolean values as monetary amounts.
    if isinstance(value, bool):
        raise ValueError("Unit price must be a positive number")

    # Convert the supplied value into Decimal.
    price_decimal = Decimal(str(value))

    # Reject NaN and infinite monetary values.
    if not price_decimal.is_finite():
        raise ValueError("Unit price must be a finite number")

    # Reject zero and negative prices.
    if price_decimal <= 0:
        raise ValueError("Unit price must be greater than zero")

    # Return the validated Decimal amount.
    return price_decimal


# ============================================================
# 6. DEFINE THE RECORD PARSING AND VALIDATION FUNCTION
# ============================================================

class ParseValidateTransformFn(beam.DoFn):
    """
    Parses, validates, and transforms incoming order messages.

    Valid records are emitted through the valid output tag.

    Invalid records are emitted through the error output tag.
    """

    def process(self, element):

        # Convert Pub/Sub bytes into UTF-8 text.
        # Local ReadFromText records are already strings.
        if isinstance(element, bytes):
            raw_payload = element.decode(
                "utf-8",
                errors="replace",
            )
        else:
            raw_payload = str(element)

        # Remove unnecessary spaces around the message.
        raw_payload = raw_payload.strip()

        # Capture the current UTC processing time.
        ingested_at = get_utc_timestamp()

        try:

            # ------------------------------------------
            # 6A. PARSE THE JSON MESSAGE
            # ------------------------------------------

            # Convert JSON text into a Python object.
            record = json.loads(raw_payload)

            # Require the message to be a JSON object.
            if not isinstance(record, dict):
                raise ValueError(
                    "Payload must be a JSON object"
                )

            # ------------------------------------------
            # 6B. VALIDATE REQUIRED FIELDS
            # ------------------------------------------

            # Define the fields required by the pipeline.
            required_fields = [
                "orderId",
                "custEmail",
                "region",
                "productName",
                "quantity",
                "unitPrice",
                "orderTs",
            ]

            # Identify missing, null, or empty required fields.
            missing_fields = [
                field
                for field in required_fields
                if field not in record
                or record[field] is None
                or (
                    isinstance(record[field], str)
                    and not record[field].strip()
                )
            ]

            # Reject the record if any required fields are missing.
            if missing_fields:
                raise ValueError(
                    f"Missing required fields: {missing_fields}"
                )

            # ------------------------------------------
            # 6C. VALIDATE ORDER IDENTIFIER
            # ------------------------------------------

            # Convert the order ID into a trimmed string.
            order_id = str(record["orderId"]).strip()

            # Reject an empty order ID.
            if not order_id:
                raise ValueError("Order ID cannot be empty")

            # ------------------------------------------
            # 6D. VALIDATE CUSTOMER EMAIL
            # ------------------------------------------

            # Normalize the email address.
            email = str(record["custEmail"]).strip().lower()

            # Validate the basic email format.
            if not EMAIL_PATTERN.fullmatch(email):
                raise ValueError("Invalid customer email format")

            # ------------------------------------------
            # 6E. VALIDATE REGION
            # ------------------------------------------

            # Normalize the sales region.
            region = str(record["region"]).strip().upper()

            # Reject an empty region.
            if not region:
                raise ValueError("Region cannot be empty")

            # ------------------------------------------
            # 6F. VALIDATE PRODUCT NAME
            # ------------------------------------------

            # Normalize the product name.
            product_name = str(record["productName"]).strip()

            # Reject an empty product name.
            if not product_name:
                raise ValueError("Product name cannot be empty")

            # ------------------------------------------
            # 6G. VALIDATE QUANTITY
            # ------------------------------------------

            # Validate and convert quantity into an integer.
            quantity = validate_quantity(record["quantity"])

            # ------------------------------------------
            # 6H. VALIDATE UNIT PRICE
            # ------------------------------------------

            # Validate the unit price using Decimal.
            unit_price_decimal = validate_unit_price(
                record["unitPrice"]
            )

            # Calculate the total amount.
            total_amount_decimal = (
                unit_price_decimal * quantity
            ).quantize(
                Decimal("0.01"),
                rounding=ROUND_HALF_UP,
            )

            # Convert monetary values to BigQuery FLOAT-compatible values.
            unit_price = float(unit_price_decimal)

            # Convert the calculated total amount to float.
            total_amount = float(total_amount_decimal)

            # ------------------------------------------
            # 6I. VALIDATE EVENT TIMESTAMP
            # ------------------------------------------

            # Parse and normalize the event timestamp to UTC.
            event_timestamp = parse_event_timestamp(
                record["orderTs"]
            )

            # Calculate the difference between processing time and event time.
            lag_seconds = (
                ingested_at - event_timestamp
            ).total_seconds()

            # Mark records that are older than the configured threshold.
            is_late = lag_seconds > LATE_THRESHOLD_SECONDS

            # Log late-arriving events for monitoring.
            if is_late:
                logger.warning(
                    "Late event detected: order_id=%s lag_seconds=%.1f",
                    order_id,
                    lag_seconds,
                )

            # ------------------------------------------
            # 6J. APPLY BUSINESS TRANSFORMATION
            # ------------------------------------------

            # Classify orders based on their total value.
            order_tier = (
                "HIGH"
                if total_amount >= 100.0
                else "STANDARD"
            )

            # Create a standardized output record.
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
            # This timestamp controls event-time window assignment.
            timestamped_record = beam.window.TimestampedValue(
                clean_row,
                event_timestamp.timestamp(),
            )

            # Emit the transformed record through the valid output tag.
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

            # Log the reason the message failed processing.
            logger.error(
                "Message rejected: reason=%s payload=%s",
                str(exc),
                raw_payload[:200],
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

            # Send the failed message to the error output tag.
            yield beam.pvalue.TaggedOutput(
                ERROR_TAG,
                error_row,
            )

        except Exception:

            # Log unexpected errors with the complete traceback.
            logger.exception(
                "Unexpected processing failure: payload=%s",
                raw_payload[:200],
            )

            # Re-raise unexpected errors so the pipeline can report failure.
            raise


# ============================================================
# 7. DEFINE THE WINDOWED DEDUPLICATION FUNCTION
# ============================================================

def deduplicate_windowed_group(keyed_records):
    """
    Deduplicates records having the same order ID
    within an individual event-time window.

    The record with the latest ingestion timestamp is retained.

    IMPORTANT:
    This does not guarantee global uniqueness across windows.
    A downstream BigQuery SQL deduplication step is also required.
    """

    # Separate the order ID from its grouped records.
    order_id, records = keyed_records

    # Convert the grouped records into a list.
    records_list = list(records)

    # Sort records by ingestion timestamp, newest first.
    records_list.sort(
        key=lambda row: row["ingested_at"],
        reverse=True,
    )

    # Log duplicate records when more than one record exists.
    if len(records_list) > 1:
        logger.info(
            "Duplicates found in window: order_id=%s count=%s",
            order_id,
            len(records_list),
        )

    # Return the most recently ingested record.
    return records_list[0]


# ============================================================
# 8. DEFINE LOCAL OUTPUT WRITING
# ============================================================

def write_local_outputs(
    deduplicated_records,
    error_records,
    output_directory,
):
    # Convert valid dictionaries into JSON strings.
    valid_json = (
        deduplicated_records
        | "FormatLocalValidJSON"
        >> beam.Map(
            lambda row: json.dumps(row, sort_keys=True)
        )
    )

    # Write the valid records to the local JSONL output.
    (
        valid_json
        | "WriteLocalValidRecords"
        >> beam.io.WriteToText(
            str(output_directory / "valid_stream"),
            file_name_suffix=".jsonl",
            shard_name_template="",
        )
    )

    # Convert error dictionaries into JSON strings.
    error_json = (
        error_records
        | "FormatLocalErrorJSON"
        >> beam.Map(
            lambda row: json.dumps(row, sort_keys=True)
        )
    )

    # Write failed records to a separate local JSONL output.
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
# 9. DEFINE BIGQUERY OUTPUT WRITING
# ============================================================

def write_bigquery_outputs(
    deduplicated_records,
    error_records,
    valid_table,
    error_table,
):
    # Write valid records to the BigQuery staging table.
    (
        deduplicated_records
        | "WriteValidRecordsToBigQuery"
        >> beam.io.WriteToBigQuery(
            table=valid_table,
            schema=VALID_BQ_SCHEMA,
            method=beam.io.WriteToBigQuery.Method.STREAMING_INSERTS,
            write_disposition=beam.io.BigQueryDisposition.WRITE_APPEND,
            create_disposition=beam.io.BigQueryDisposition.CREATE_NEVER,
        )
    )

    # Write invalid records to the BigQuery error table.
    (
        error_records
        | "WriteErrorRecordsToBigQuery"
        >> beam.io.WriteToBigQuery(
            table=error_table,
            schema=ERROR_BQ_SCHEMA,
            method=beam.io.WriteToBigQuery.Method.STREAMING_INSERTS,
            write_disposition=beam.io.BigQueryDisposition.WRITE_APPEND,
            create_disposition=beam.io.BigQueryDisposition.CREATE_NEVER,
        )
    )


# ============================================================
# 10. DEFINE THE MAIN PIPELINE EXECUTION FUNCTION
# ============================================================

def run():

    # Create a command-line argument parser.
    parser = argparse.ArgumentParser(
        description="GCP Orders Streaming ETL using Apache Beam"
    )

    # Select local or cloud execution.
    parser.add_argument(
        "--mode",
        choices=["local", "cloud"],
        default="local",
        help="Select local DirectRunner or cloud DataflowRunner mode.",
    )

    # Define the local input file.
    parser.add_argument(
        "--input_file",
        default="data/stream_events.jsonl",
        help="Local JSONL input file path.",
    )

    # Define the local output directory.
    parser.add_argument(
        "--output_dir",
        default="output",
        help="Local directory for valid and error JSONL outputs.",
    )

    # Define the Pub/Sub subscription used by cloud mode.
    parser.add_argument(
        "--input_subscription",
        default="",
        help="Full Pub/Sub subscription resource path.",
    )

    # Define the BigQuery valid-record destination table.
    parser.add_argument(
        "--output_table",
        default="",
        help="BigQuery valid-record staging table.",
    )

    # Define the BigQuery error-record destination table.
    parser.add_argument(
        "--error_table",
        default="",
        help="BigQuery error-record table.",
    )

    # Parse application-specific arguments.
    # Remaining arguments are passed to Apache Beam.
    known_args, beam_args = parser.parse_known_args()

    # Create Apache Beam pipeline options.
    options = PipelineOptions(beam_args)

    # Enable access to functions defined in this Python session.
    # This helps serialize the pipeline code for remote workers.
    options.view_as(SetupOptions).save_main_session = True

    # ------------------------------------------
    # 10A. VALIDATE CLOUD EXECUTION CONFIGURATION
    # ------------------------------------------

    if known_args.mode == "cloud":

        # Enable streaming execution.
        options.view_as(StandardOptions).streaming = True

        # Read Google Cloud configuration.
        google_cloud_options = options.view_as(
            GoogleCloudOptions
        )

        # Require the DataflowRunner for cloud execution.
        runner = options.view_as(StandardOptions).runner

        if runner != "DataflowRunner":
            parser.error(
                "Cloud mode requires --runner=DataflowRunner"
            )

        # Require a GCP project ID.
        if not google_cloud_options.project:
            parser.error(
                "Cloud mode requires --project"
            )

        # Require a Dataflow region.
        if not google_cloud_options.region:
            parser.error(
                "Cloud mode requires --region"
            )

        # Require a Cloud Storage staging location.
        if not google_cloud_options.staging_location:
            parser.error(
                "Cloud mode requires --staging_location"
            )

        # Require a Cloud Storage temporary location.
        if not google_cloud_options.temp_location:
            parser.error(
                "Cloud mode requires --temp_location"
            )

        # Require a Pub/Sub subscription.
        if not known_args.input_subscription:
            parser.error(
                "--input_subscription is required in cloud mode"
            )

        # Require a valid BigQuery staging table.
        if not known_args.output_table:
            parser.error(
                "--output_table is required in cloud mode"
            )

        # Require a BigQuery error table.
        if not known_args.error_table:
            parser.error(
                "--error_table is required in cloud mode"
            )

    # ------------------------------------------
    # 10B. VALIDATE LOCAL EXECUTION CONFIGURATION
    # ------------------------------------------

    else:

        # Convert the local input path into a Path object.
        input_path = Path(known_args.input_file)

        # Stop execution if the input file does not exist.
        if not input_path.is_file():
            parser.error(
                f"Local input file does not exist: {input_path}"
            )

        # Create the local output directory if necessary.
        Path(known_args.output_dir).mkdir(
            parents=True,
            exist_ok=True,
        )

    # Log the selected execution mode.
    logger.info(
        "Starting orders streaming pipeline in %s mode",
        known_args.mode,
    )

    # ------------------------------------------
    # 10C. CREATE THE APACHE BEAM PIPELINE
    # ------------------------------------------

    # Apache Beam manages pipeline execution and resources.
    with beam.Pipeline(options=options) as pipeline:

        # ------------------------------------------
        # 10D. READ THE INPUT DATA
        # ------------------------------------------

        if known_args.mode == "local":

            # Read JSONL records from the local file.
            input_records = (
                pipeline
                | "ReadLocalJSONL"
                >> beam.io.ReadFromText(
                    known_args.input_file
                )
            )

        else:

            # Read message payloads from the Pub/Sub subscription.
            # Pub/Sub message attributes are not needed by this pipeline.
            input_records = (
                pipeline
                | "ReadFromPubSubSubscription"
                >> beam.io.ReadFromPubSub(
                    subscription=known_args.input_subscription,
                    with_attributes=False,
                )
            )

        # ------------------------------------------
        # 10E. PARSE, VALIDATE, AND TRANSFORM
        # ------------------------------------------

        # Apply the processing function to each incoming message.
        # Separate successful and failed records using tagged outputs.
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

        # Extract the valid records.
        valid_records = processing_results[VALID_TAG]

        # Extract the invalid records.
        error_records = processing_results[ERROR_TAG]

        # ------------------------------------------
        # 10F. APPLY EVENT-TIME WINDOWING
        # ------------------------------------------

        # Group valid events into fixed 60-second event-time windows.
        windowed_records = (
            valid_records
            | "ApplyEventTimeWindows"
            >> beam.WindowInto(
                beam.window.FixedWindows(
                    WINDOW_SIZE_SECONDS
                ),

                # Emit records after the event-time watermark passes.
                # Accept late records and trigger another pane when one arrives.
                trigger=trigger.AfterWatermark(
                    late=trigger.AfterCount(1)
                ),

                # Retain accumulated records for late-pane processing.
                accumulation_mode=(
                    trigger.AccumulationMode.ACCUMULATING
                ),

                # Allow late events for up to one hour.
                allowed_lateness=ALLOWED_LATENESS_SECONDS,
            )
        )

        # ------------------------------------------
        # 10G. GROUP RECORDS BY ORDER ID
        # ------------------------------------------

        # Create a key-value pair using order ID as the key.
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

        # Group records with the same order ID within each event-time window.
        grouped_records = (
            keyed_records
            | "GroupRecordsByOrderId"
            >> beam.GroupByKey()
        )

        # ------------------------------------------
        # 10H. DEDUPLICATE RECORDS
        # ------------------------------------------

        # Keep the most recently ingested record for each order ID
        # within each event-time window.
        deduplicated_records = (
            grouped_records
            | "DeduplicateOrderRecords"
            >> beam.Map(
                deduplicate_windowed_group
            )
        )

        # ------------------------------------------
        # 10I. WRITE OUTPUTS
        # ------------------------------------------

        if known_args.mode == "local":

            # Convert the output directory into a Path object.
            output_directory = Path(
                known_args.output_dir
            )

            # Write valid and error records to local JSONL files.
            write_local_outputs(
                deduplicated_records,
                error_records,
                output_directory,
            )

        else:

            # Write valid and error records to BigQuery.
            write_bigquery_outputs(
                deduplicated_records,
                error_records,
                known_args.output_table,
                known_args.error_table,
            )

    # Log successful pipeline completion or submission.
    logger.info(
        "Pipeline execution completed or was successfully submitted."
    )


# ============================================================
# 11. PYTHON ENTRY POINT
# ============================================================

# Execute the pipeline only when this file is run directly.
# Importing this module will not start the pipeline.
if __name__ == "__main__":

    # Start pipeline execution.
    run()
