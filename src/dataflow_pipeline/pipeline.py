import argparse
import json
import logging
import uuid
from datetime import datetime, timezone

import apache_beam as beam
from apache_beam.options.pipeline_options import (
    PipelineOptions,
    SetupOptions,
    StandardOptions,
)
from apache_beam.transforms import trigger

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s [beam-pipeline] %(message)s",
)
logger = logging.getLogger("beam-pipeline")

VALID_TAG = "valid"
ERROR_TAG = "error"
LATE_THRESHOLD_SECONDS = 300  # Events older than 5 minutes are flagged as late


class ParseValidateTransformFn(beam.DoFn):
    def process(self, element):
        raw_str = (
            element.decode("utf-8", errors="replace")
            if isinstance(element, bytes)
            else str(element)
        ).strip()
        ingested_now = datetime.now(timezone.utc)

        try:
            record = json.loads(raw_str)
            if not isinstance(record, dict):
                raise ValueError("Payload is not a JSON object")

            required_keys = [
                "orderId",
                "custEmail",
                "region",
                "productName",
                "quantity",
                "unitPrice",
                "orderTs",
            ]
            missing = [
                k for k in required_keys if k not in record or record[k] is None or str(record[k]).strip() == ""
            ]
            if missing:
                raise ValueError(f"Missing required fields: {missing}")

            email = str(record["custEmail"]).strip()
            if "@" not in email or "." not in email.split("@")[-1]:
                raise ValueError(f"Invalid email format: {email}")

            quantity = int(record["quantity"])
            unit_price = float(record["unitPrice"])
            if quantity <= 0 or unit_price <= 0:
                raise ValueError(
                    f"Non-positive quantity ({quantity}) or unitPrice ({unit_price})"
                )

            raw_ts = str(record["orderTs"]).strip().replace("Z", "+00:00")
            parsed_ts = datetime.fromisoformat(raw_ts)
            if parsed_ts.tzinfo is None:
                parsed_ts = parsed_ts.replace(tzinfo=timezone.utc)
            parsed_ts_utc = parsed_ts.astimezone(timezone.utc)

            lag_seconds = (ingested_now - parsed_ts_utc).total_seconds()
            is_late = lag_seconds > LATE_THRESHOLD_SECONDS
            if is_late:
                logger.warning(
                    "Late-arriving record detected: order_id=%s lag_seconds=%.1f",
                    record["orderId"],
                    lag_seconds,
                )

            total_amount = round(quantity * unit_price, 2)
            order_tier = "HIGH" if total_amount >= 100.0 else "STANDARD"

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

            yield beam.pvalue.TaggedOutput(
                VALID_TAG,
                beam.window.TimestampedValue(clean_row, parsed_ts_utc.timestamp()),
            )

        except Exception as exc:
            logger.error(
                "Malformed streaming record routed to DLQ: reason=%s payload=%s",
                str(exc),
                raw_str[:200],
            )
            error_row = {
                "error_id": str(uuid.uuid4()),
                "pipeline_stage": "STREAMING_ETL",
                "error_reason": str(exc),
                "raw_payload": raw_str[:1000],
                "failed_at": ingested_now.strftime("%Y-%m-%dT%H:%M:%SZ"),
            }
            yield beam.pvalue.TaggedOutput(ERROR_TAG, error_row)


def deduplicate_windowed_group(kv):
    _, records = kv
    records_list = list(records)
    # Keep the latest ingested record per order_id within the event-time window
    records_list.sort(key=lambda r: r["ingested_at"], reverse=True)
    return records_list[0]


def run():
    parser = argparse.ArgumentParser(description="Order Streaming & Batch ETL Pipeline")
    parser.add_argument("--mode", choices=["local", "cloud"], default="local")
    parser.add_argument("--input_file", default="data/stream_events.jsonl")
    parser.add_argument("--output_dir", default="output")
    parser.add_argument("--input_subscription", default="")
    parser.add_argument("--output_table", default="")
    parser.add_argument("--error_table", default="")

    known_args, pipeline_args = parser.parse_known_args()
    options = PipelineOptions(pipeline_args)
    options.view_as(SetupOptions).save_main_session = True

    if known_args.mode == "cloud":
        options.view_as(StandardOptions).streaming = True

    with beam.Pipeline(options=options) as p:
        if known_args.mode == "local":
            lines = p | "ReadLocalJSONL" >> beam.io.ReadFromText(known_args.input_file)
        else:
            lines = p | "ReadFromPubSub" >> beam.io.ReadFromPubSub(
                subscription=known_args.input_subscription
            )

        results = lines | "ParseValidateTransform" >> beam.ParDo(
            ParseValidateTransformFn()
        ).with_outputs(VALID_TAG, ERROR_TAG)

        # Stateful event-time windowing with 1-hour allowed lateness & in-window deduplication
        windowed_valid = (
            results[VALID_TAG]
            | "EventTimeWindowWithLateness"
            >> beam.WindowInto(
                beam.window.FixedWindows(60),
                trigger=trigger.AfterWatermark(late=trigger.AfterCount(1)),
                accumulation_mode=trigger.AccumulationMode.DISCARDING,
                allowed_lateness=3600,
            )
            | "KeyByOrderId" >> beam.Map(lambda row: (row["order_id"], row))
            | "GroupByOrderIdInWindow" >> beam.GroupByKey()
            | "DeduplicateWindowedRecords" >> beam.Map(deduplicate_windowed_group)
        )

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
                    table=known_args.output_table,
                    method=beam.io.WriteToBigQuery.Method.STREAMING_INSERTS,
                    write_disposition=beam.io.BigQueryDisposition.WRITE_APPEND,
                    create_disposition=beam.io.BigQueryDisposition.CREATE_NEVER,
                )
            )
            (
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
