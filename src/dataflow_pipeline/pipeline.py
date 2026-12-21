# pipeline.py reads incoming order events, validate them, transforms them into a 
# standard format, identifies late events, removes duplicates within event-time windows, and
# sends valid and invalid records to different destinations.
# In simple terms, an event is something that happens in a system and is recorded as a data.
# In data engineering, an event usually represents an action or occurrence that we want to capture, process, and analyze.
# It supports two execution modes:
# - Local mode means reads JSONL files from computer and writes the results into local output files.
# - Cloud mode means reads messages from Pub/Sub and writes processed records into BigQuery.

# Accepts command-line arguments such as local or cloud mode.
import argparse

# Reads and converts JSON messages.
import json

# Records errors, warnings, and execution information.
import logging

# Generates uique IDs for error records.
import uuid
from datetime import datetime, timezone

# Apache Beam is a programming framework used to define data processing pipelines
# Apache Beam is a programming framework used to process large amounts of data, either in batches or continuously as data arrives
# Apache Beam provides transformations such as read data, filter records, transform records, group records, time windows, write results, etc.
# Provides data processing transformations
import apache_beam as beam

# PipelineOptions configures the Beam pipeline
# SetupOptions configures worker execution settings.
# StandardOptions configures options such as streaming mode
from apache_beam.options.pipeline_options import (
    PipelineOptions,
    SetupOptions,
    StandardOptions,
)

# trigger controls when windowed results are emitted.
# Windowing means dividing continuously arriving data into smaller groups based on time.
from apache_beam.transforms import trigger

# This section configures logging and defines constants.
# - INFO controls the minimum logging level.
# - logger creates a loffer for the pipeline
# - VALID_TAG identifies valid records
# - ERROR_TAG identifies invalid records
logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s [beam-pipeline] %(message)s",
)
logger = logging.getLogger("beam-pipeline")

VALID_TAG = "valid"
ERROR_TAG = "error"

# The five-minute threshold is used to flag records whose event timestamps are more than five minutes older than their ingestion time.
LATE_THRESHOLD_SECONDS = 300  # Events older than 5 minutes are flagged as late

# This is the main processing class
# beam.DoFn is an Apache Beam class used to define custom processing logic.
# Custom processing logic means writing own rules or instructions to process data according to business requirements.
class ParseValidateTransformFn(beam.DoFn):
    
    # The process() method runs for each incoming message.
    # self refers to the current object or instance of the class.
    # element represents one individual record that Apache Beam is currently processing.
    def process(self, element):
        # Pub/Sub messages commonly arrive as bytes.
        raw_str = (
            
            # decode("utf-8") converts bytes into readable text.
            element.decode("utf-8", errors="replace")
            if isinstance(element, bytes)
            else str(element)
            # strip() removes unnecessary spaces.
        ).strip()
        ingested_now = datetime.now(timezone.utc)

        try:
            # json.loads() converts JSON text into Python dictionary.
            # If the payload is not valid JSON, parsing fails and the record goes into error handeling.
            record = json.loads(raw_str)
            if not isinstance(record, dict):
                raise ValueError("Payload is not a JSON object")

            # This defines the fields that every order must contain
            required_keys = [
                "orderId",
                "custEmail",
                "region",
                "productName",
                "quantity",
                "unitPrice",
                "orderTs",
            ]
            
            # The next block checks whether any field is missing, null or empty.
            missing = [
                k for k in required_keys if k not in record or record[k] is None or str(record[k]).strip() == ""
            ]
            
            # If required fields are missing, the record is rejected and sent to the error-handling branch
            if missing:
                raise ValueError(f"Missing required fields: {missing}")

            # This checks for a basic email format
            email = str(record["custEmail"]).strip()
            if "@" not in email or "." not in email.split("@")[-1]:
                raise ValueError(f"Invalid email format: {email}")

            # This ensures that quantity and unit price must be greater than zero
            # This is called business rule validation because it checks whether the values make sense for the business.
            quantity = int(record["quantity"])
            unit_price = float(record["unitPrice"])
            if quantity <= 0 or unit_price <= 0:
                raise ValueError(
                    f"Non-positive quantity ({quantity}) or unitPrice ({unit_price})"
                )

            raw_ts = str(record["orderTs"]).strip().replace("Z", "+00:00")
            parsed_ts = datetime.fromisoformat(raw_ts)
            
            # This ensures the timestamp is handled in UTC.
            # Because events may originate from different time zones. UTC provides a consistent reference for processing and comparing event timestamp.
            if parsed_ts.tzinfo is None:
                parsed_ts = parsed_ts.replace(tzinfo=timezone.utc)
            parsed_ts_utc = parsed_ts.astimezone(timezone.utc)

            # This calculates the difference between ingestion time and event time.
            # If the difference is greater than 300 seconds, the record is marked as late.
            lag_seconds = (ingested_now - parsed_ts_utc).total_seconds()
            is_late = lag_seconds > LATE_THRESHOLD_SECONDS
            if is_late:
                logger.warning(
                    "Late-arriving record detected: order_id=%s lag_seconds=%.1f",
                    record["orderId"],
                    lag_seconds,
                )

            # This calculates the total order value.
            total_amount = round(quantity * unit_price, 2)
            order_tier = "HIGH" if total_amount >= 100.0 else "STANDARD"

            # This creates a standardized record.
            # Basically, this is an example of ETL transformation.
            clean_row = {
                "order_id": str(record["orderId"]).strip(),
                "customer_email": email.lower(),
                "region": str(record["region"]).strip().upper(),
                "product_name": str(record["productName"]).strip(),
                "quantity": quantity,
                "unit_price": unit_price,
                "total_amount": total_amount,
                "order_tier": order_tier,
                "order_timestamp": parsed_ts_utc.strftime("%Y-%m-%dT%H:%M:%SZ"),
                "order_date": parsed_ts_utc.strftime("%Y-%m-%d"),
                "ingestion_mode": "STREAMING",
                "is_late_arrival": is_late,
                "ingested_at": ingested_now.strftime("%Y-%m-%dT%H:%M:%SZ"),
            }

            # yield is a keyword in Python used to create a Generator. It allows a function to return values one at a time without ending the function's execution permanently.
            # TaggedOutput sends the processed record to the valid output branch.
            # Timestampedvalue attaches the actual event timestamp to the record. 
            yield beam.pvalue.TaggedOutput(
                VALID_TAG,
                beam.window.TimestampedValue(clean_row, parsed_ts_utc.timestamp()),
            )

        # This block catches errors from the JSON parsing, required field checks, email checks, quantity/price validation, and timestamp parsing.
        # Instead of stopping the entire pipeline, it handles the failed record separately.
        except Exception as exc:
            logger.error(
                "Malformed streaming record routed to DLQ: reason=%s payload=%s",
                str(exc),
                raw_str[:200],
            )
            error_row = {
                "error_id": str(uuid.uuid4()),  # unique ID for the error record
                "pipeline_stage": "STREAMING_ETL",  # Identify where the error occurred
                "error_reason": str(exc),  # Explains why the record failed
                "raw_payload": raw_str[:1000],  # Stores the original message for investigation
                "failed_at": ingested_now.strftime("%Y-%m-%dT%H:%M:%SZ"),  # Records when the failure happened
            }
            yield beam.pvalue.TaggedOutput(ERROR_TAG, error_row)

# DLQ stands for Dead Letter Queue. It is a place where messages that cannot be processed successfully are sent for investivation or posible reprocessing.

# This function removed duplicate order records within a particular event-time window.
def deduplicate_windowed_group(kv):
    _, records = kv    # function receives a key-value pair
    records_list = list(records)   # Converts the records into a list.
    # Keep the latest ingested record per order_id within the event-time window
    records_list.sort(key=lambda r: r["ingested_at"], reverse=True)
    return records_list[0]    # Returns the latest ingested record


# This function controls the overall pipeline execution.
# It determines:
# - Whether to run locally or in the cloud
# - Where to read input data
# - Where to write processed data
# - Which Pub/Sub subscription to read
# Which BigQuery tables to write to
def run():
    parser = argparse.ArgumentParser(description="Order Streaming & Batch ETL Pipeline")
    parser.add_argument("--mode", choices=["local", "cloud"], default="local")    # Select local or cloud execution
    parser.add_argument("--input_file", default="data/stream_events.jsonl")    # Local JSONL input file
    parser.add_argument("--output_dir", default="output")    # Folder for local output files
    parser.add_argument("--input_subscription", default="")    # Pub/Sub subscription for cloud mode
    parser.add_argument("--output_table", default="")    # Bigquery table for valid records
    parser.add_argument("--error_table", default="")    # BigQuery table for invalid records

    # known_args: Arguments that Python program recognizes
    # pipeline_args: Arguments that Python program doesn't recognize, which can be passed to another component like Apache Beam.
    known_args, pipeline_args = parser.parse_known_args()
    options = PipelineOptions(pipeline_args)    # PipelineOptions configures the Beam pipeline
    options.view_as(SetupOptions).save_main_session = True    # save_main_session=True helps make objects and functions defined in the main Python session available to remote workers when needed.

    # This tells Apache Beam that could execution is a streaming pipeline.
    # A streaming pipeline is a data-processing system that continuously receives,
    # processes, and store data as new data arrives, rather than waiting for all the data to be collected first. 
    if known_args.mode == "cloud":
        options.view_as(StandardOptions).streaming = True  

    # This creates the Beam pipeline. 
    # A Beam Pipeline is a set of instructions that tells Apache Beam where to get data, what to do with that data,
    # and where to send the processed results.
    # All processing operations are defined inside this block.
    with beam.Pipeline(options=options) as p:
        
        # In local mode, the pipeline reads the JSONL file from computer
        if known_args.mode == "local":
            lines = p | "ReadLocalJSONL" >> beam.io.ReadFromText(known_args.input_file)
        else:
            
            # This reads messaged from the specified Pub/Sub subscription
            lines = p | "ReadFromPubSub" >> beam.io.ReadFromPubSub(
                subscription=known_args.input_subscription
            )

        # This is where the custom processing class is applied to every incoming message.
        # ParDo executes ParseValidateTransformFn function
        results = lines | "ParseValidateTransform" >> beam.ParDo(
            ParseValidateTransformFn()
        ).with_outputs(VALID_TAG, ERROR_TAG)

        # Stateful event-time windowing with 1-hour allowed lateness & in-window deduplication
        windowed_valid = (
            results[VALID_TAG]
            | "EventTimeWindowWithLateness"
            >> beam.WindowInto(
                beam.window.FixedWindows(60),    # This divides events into fixed 69-second windows.
                
                # This watermark is Beam's estimate of how far event-time processing has progressed.
                trigger=trigger.AfterWatermark(late=trigger.AfterCount(1)),
                
                # The pipeline emits new results without repreatedly including previously emitted records.
                accumulation_mode=trigger.AccumulationMode.DISCARDING,
                
                # This allows late data to be considered for up to 3,600 seconds, which equals one hour after the window becomes eligible for late processing.
                allowed_lateness=3600,
            )
            | "KeyByOrderId" >> beam.Map(lambda row: (row["order_id"], row))    # This converts each record into a key-value pair
            | "GroupByOrderIdInWindow" >> beam.GroupByKey()    # This groups records that have the same key within the same window
            | "DeduplicateWindowedRecords" >> beam.Map(deduplicate_windowed_group)    # This applies the deduplication function
        )

        # Local Mode
        # - Takes the deduplicated valid records
        # - Converts Python dictionaries into JSON strings
        # - Writes the result to a local output file: output/valid_stream.jsonl
        if known_args.mode == "local":
            (
                windowed_valid
                | "FormatValidJSON" >> beam.Map(json.dumps)
                | "WriteLocalValid"
                >> beam.io.WriteToText(
                    f"{known_args.output_dir}/valid_stream",
                    file_name_suffix=".jsonl",
                    shard_name_template="",
                )
            )
            
            # This writes invalid records to: output/error_stream.jsonl
            (
                results[ERROR_TAG]
                | "FormatErrorJSON" >> beam.Map(json.dumps)
                | "WriteLocalErrors"
                >> beam.io.WriteToText(
                    f"{known_args.output_dir}/error_stream",
                    file_name_suffix=".jsonl",
                    shard_name_template="",
                )
            )
        else:
            (
                windowed_valid
                | "WriteValidToBigQuery"
                >> beam.io.WriteToBigQuery(
                    table=known_args.output_table,    # Destination BigQuery table
                    method=beam.io.WriteToBigQuery.Method.STREAMING_INSERTS,    # Inserts records using BigQuery streaming inserts
                    write_disposition=beam.io.BigQueryDisposition.WRITE_APPEND,    # Adds records without replacing existing records
                    create_disposition=beam.io.BigQueryDisposition.CREATE_NEVER,    # Does not create the table automatically
                )
            )
            (
                
                # Invalid records are written to: raw.error_records.
                results[ERROR_TAG]
                | "WriteErrorsToBigQuery"
                >> beam.io.WriteToBigQuery(
                    table=known_args.error_table,
                    method=beam.io.WriteToBigQuery.Method.STREAMING_INSERTS,
                    write_disposition=beam.io.BigQueryDisposition.WRITE_APPEND,
                    create_disposition=beam.io.BigQueryDisposition.CREATE_NEVER,
                )
            )


if __name__ == "__main__":
    run()
