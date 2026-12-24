
# ============================================================
# GCP CLOUD-NATIVE DATA PLATFORM
# FILE: src/generate_data.py
# PURPOSE:
# Generate sample batch and streaming datasets for the
# GCP Cloud-Native Data Platform.
#
# GENERATED FILES:
# 1. orders_batch.parquet
# 2. orders_batch.avro
# 3. stream_events.jsonl
# 4. stream_events_pubsub.jsonl
# 5. stream_events_malformed.jsonl
#
# BATCH FLOW:
# Parquet / Avro -> Cloud Storage -> BigLake -> BigQuery
#
# STREAMING FLOW:
# Pub/Sub-ready JSONL -> Cloud Run -> Pub/Sub -> Dataflow
#
# NOTE:
# This file generates local sample data only.
# It does not upload data to GCP or publish Pub/Sub messages.
# ============================================================


# Import json to convert Python dictionaries into JSON strings.
import json

# Import math to validate numeric values.
import math

# Import Path to create reliable file paths on Windows and Linux.
from pathlib import Path

# Import datetime utilities to generate UTC timestamps.
from datetime import datetime, timedelta, timezone

# Import fastavro to generate Avro files.
import fastavro

# Import pandas to create DataFrames and Parquet files.
import pandas as pd


# ============================================================
# 1. PROJECT DIRECTORY CONFIGURATION
# ============================================================

# Get the absolute path of the current Python file.
SCRIPT_PATH = Path(__file__).resolve()

# Move two directory levels up to reach the project root.
PROJECT_ROOT = SCRIPT_PATH.parent.parent

# Define the local data directory.
DATA_DIR = PROJECT_ROOT / "data"

# Create the data directory if it does not already exist.
DATA_DIR.mkdir(parents=True, exist_ok=True)


# ============================================================
# 2. TIMESTAMP GENERATION
# ============================================================

# Get the current date and time in UTC.
# Remove microseconds to keep timestamps consistent.
NOW = datetime.now(timezone.utc).replace(microsecond=0)

# Convert the current timestamp into ISO 8601 UTC format.
# The Z suffix indicates that the timestamp is in UTC.
TS_NOW = NOW.isoformat().replace("+00:00", "Z")

# Generate a timestamp 20 minutes before the current time.
# This timestamp simulates a late-arriving event.
TS_LATE = (
    NOW - timedelta(minutes=20)
).isoformat().replace("+00:00", "Z")


# ============================================================
# 3. COMMON ORDER DATA DEFINITIONS
# ============================================================

# Define the sample Parquet batch records.
# These records contain valid, duplicate, and invalid data.
PARQUET_RECORDS = [
    {
        "orderId": "ORD-1001",
        "custEmail": "aarav@example.com",
        "region": "NORTH",
        "productName": "Wireless Mouse",
        "quantity": 2,
        "unitPrice": 25.50,
        "orderTs": TS_NOW,
        "sourceFormat": "parquet",
    },
    {
        "orderId": "ORD-1002",
        "custEmail": "priya@example.com",
        "region": "SOUTH",
        "productName": "Mechanical Keyboard",
        "quantity": 1,
        "unitPrice": 120.00,
        "orderTs": TS_NOW,
        "sourceFormat": "parquet",
    },
    {
        "orderId": "ORD-1001",
        "custEmail": "aarav@example.com",
        "region": "NORTH",
        "productName": "Wireless Mouse",
        "quantity": 2,
        "unitPrice": 25.50,
        "orderTs": TS_NOW,
        "sourceFormat": "parquet",
    },
    {
        "orderId": "ORD-1003",
        "custEmail": "bad-email",
        "region": "WEST",
        "productName": "USB-C Hub",
        "quantity": -3,
        "unitPrice": 40.00,
        "orderTs": "not-a-valid-timestamp",
        "sourceFormat": "parquet",
    },
]


# Define the sample Avro batch records.
# All records follow the Avro data types.
# Business-invalid values are intentionally included.
AVRO_RECORDS = [
    {
        "orderId": "ORD-2001",
        "custEmail": "rohan@example.com",
        "region": "EAST",
        "productName": "27-inch Monitor",
        "quantity": 1,
        "unitPrice": 299.99,
        "orderTs": TS_NOW,
        "sourceFormat": "avro",
    },
    {
        "orderId": "ORD-2002",
        "custEmail": "neha@example.com",
        "region": "NORTH",
        "productName": "Laptop Stand",
        "quantity": 2,
        "unitPrice": 45.00,
        "orderTs": TS_NOW,
        "sourceFormat": "avro",
    },
    {
        "orderId": "ORD-2001",
        "custEmail": "rohan@example.com",
        "region": "EAST",
        "productName": "27-inch Monitor",
        "quantity": 1,
        "unitPrice": 299.99,
        "orderTs": TS_NOW,
        "sourceFormat": "avro",
    },
    {
        "orderId": "ORD-2003",
        "custEmail": "invalid_user",
        "region": "SOUTH",
        "productName": "Webcam HD",
        "quantity": 1,
        "unitPrice": 0.0,
        "orderTs": TS_NOW,
        "sourceFormat": "avro",
    },
]


# Define streaming events that follow the expected message structure.
# These events are suitable for testing Pub/Sub schema validation.
STREAMING_EVENTS = [
    {
        "orderId": "ORD-3001",
        "custEmail": "kabir@example.com",
        "region": "NORTH",
        "productName": "Noise Cancelling Headphones",
        "quantity": 1,
        "unitPrice": 199.00,
        "orderTs": TS_NOW,
        "sourceFormat": "json",
    },
    {
        "orderId": "ORD-3002",
        "custEmail": "ananya@example.com",
        "region": "WEST",
        "productName": "Desk Mat",
        "quantity": 3,
        "unitPrice": 18.00,
        "orderTs": TS_NOW,
        "sourceFormat": "json",
    },
    {
        "orderId": "ORD-3001",
        "custEmail": "kabir@example.com",
        "region": "NORTH",
        "productName": "Noise Cancelling Headphones",
        "quantity": 1,
        "unitPrice": 199.00,
        "orderTs": TS_NOW,
        "sourceFormat": "json",
    },
    {
        "orderId": "ORD-3003",
        "custEmail": "vikram@example.com",
        "region": "SOUTH",
        "productName": "Ergonomic Chair",
        "quantity": 1,
        "unitPrice": 350.00,
        "orderTs": TS_LATE,
        "sourceFormat": "json",
    },
    {
        "orderId": "ORD-3004",
        "custEmail": "no-at-symbol",
        "region": "EAST",
        "productName": "HDMI Cable",
        "quantity": -2,
        "unitPrice": 12.00,
        "orderTs": TS_NOW,
        "sourceFormat": "json",
    },
]


# ============================================================
# 4. AVRO SCHEMA DEFINITION
# ============================================================

# Define the Avro schema used by the batch Avro file.
# It specifies the required fields and their data types.
AVRO_SCHEMA = {
    "doc": "Batch Order Schema",
    "name": "Order",
    "namespace": "com.gcp.milestone",
    "type": "record",
    "fields": [
        {"name": "orderId", "type": "string"},
        {"name": "custEmail", "type": "string"},
        {"name": "region", "type": "string"},
        {"name": "productName", "type": "string"},
        {"name": "quantity", "type": "long"},
        {"name": "unitPrice", "type": "double"},
        {"name": "orderTs", "type": "string"},
        {"name": "sourceFormat", "type": "string"},
    ],
}


# ============================================================
# 5. PARQUET BATCH DATA GENERATION
# ============================================================

def generate_parquet_data():
    # Define the output path for the Parquet file.
    output_file = DATA_DIR / "orders_batch.parquet"

    # Convert the sample records into a Pandas DataFrame.
    dataframe = pd.DataFrame(PARQUET_RECORDS)

    # Write the DataFrame to Parquet format.
    # index=False prevents an unnecessary index column.
    dataframe.to_parquet(output_file, index=False)

    # Return the generated file path and record count.
    return output_file, len(PARQUET_RECORDS)


# ============================================================
# 6. AVRO BATCH DATA GENERATION
# ============================================================

def generate_avro_data():
    # Define the output path for the Avro file.
    output_file = DATA_DIR / "orders_batch.avro"

    # Open the output file in binary write mode.
    with open(output_file, "wb") as file:

        # Write records using the defined Avro schema.
        fastavro.writer(file, AVRO_SCHEMA, AVRO_RECORDS)

    # Return the generated file path and record count.
    return output_file, len(AVRO_RECORDS)


# ============================================================
# 7. STREAMING JSONL DATA GENERATION
# ============================================================

def write_jsonl_file(output_file, records):
    # Open the output file in UTF-8 text write mode.
    with open(output_file, "w", encoding="utf-8") as file:

        # Process each event individually.
        for record in records:

            # Convert the Python dictionary into a JSON string.
            json_line = json.dumps(record)

            # Write one JSON object per line.
            file.write(json_line + "\n")

    # Return the output path and number of records written.
    return output_file, len(records)


def generate_streaming_data():
    # Define the file containing all schema-compatible events.
    pubsub_file = DATA_DIR / "stream_events_pubsub.jsonl"

    # Write all structured streaming events to the Pub/Sub-ready file.
    pubsub_file, pubsub_count = write_jsonl_file(
        pubsub_file,
        STREAMING_EVENTS,
    )

    # Define the local Dataflow parser test file.
    local_file = DATA_DIR / "stream_events.jsonl"

    # Start with the schema-compatible streaming events.
    local_events = list(STREAMING_EVENTS)

    # Add one intentionally malformed JSON line for local testing.
    malformed_json = (
        '{"orderId": "ORD-3005", '
        '"corrupted_json_payload": missing_quotes'
    )

    # Open the local test file in UTF-8 text write mode.
    with open(local_file, "w", encoding="utf-8") as file:

        # Write each valid event as an independent JSON line.
        for event in local_events:

            # Convert the event dictionary into JSON.
            json_line = json.dumps(event)

            # Write the valid JSON line.
            file.write(json_line + "\n")

        # Write the malformed JSON line separately at the end.
        file.write(malformed_json + "\n")

    # Define a separate file containing only malformed JSON.
    malformed_file = DATA_DIR / "stream_events_malformed.jsonl"

    # Write the malformed JSON line to its own test file.
    with open(malformed_file, "w", encoding="utf-8") as file:

        # Write the malformed payload.
        file.write(malformed_json + "\n")

    # Return all generated streaming file details.
    return (
        (local_file, len(local_events) + 1),
        (pubsub_file, pubsub_count),
        (malformed_file, 1),
    )


# ============================================================
# 8. GENERATED FILE VALIDATION
# ============================================================

def validate_generated_files(generated_files):
    # Print the validation section heading.
    print("\n========== GENERATED FILE VALIDATION ==========")

    # Validate each generated file.
    for description, (file_path, expected_count) in generated_files.items():

        # Ensure the file exists.
        if not file_path.exists():
            raise FileNotFoundError(
                f"Generated file not found: {file_path}"
            )

        # Ensure the file is not empty.
        if file_path.stat().st_size == 0:
            raise ValueError(
                f"Generated file is empty: {file_path}"
            )

        # Validate JSONL files by parsing each line.
        if file_path.suffix == ".jsonl":

            # Initialize the actual line counter.
            actual_count = 0

            # Open the JSONL file.
            with open(file_path, "r", encoding="utf-8") as file:

                # Read each line independently.
                for line_number, line in enumerate(file, start=1):

                    # Ignore blank lines.
                    if not line.strip():
                        continue

                    # Increase the line counter.
                    actual_count += 1

                    # Attempt to parse the JSON line.
                    try:
                        json.loads(line)

                    # Allow malformed JSON only in designated test files.
                    except json.JSONDecodeError:

                        # Reject malformed JSON in Pub/Sub-ready files.
                        if file_path.name == "stream_events_pubsub.jsonl":
                            raise ValueError(
                                f"Invalid JSON in Pub/Sub file at line "
                                f"{line_number}"
                            )

                        # Confirm malformed JSON exists only in test files.
                        if file_path.name not in (
                            "stream_events.jsonl",
                            "stream_events_malformed.jsonl",
                        ):
                            raise

        else:
            # For binary formats, use the expected generated record count.
            actual_count = expected_count

        # Confirm that the expected number of records or lines was created.
        if actual_count != expected_count:
            raise ValueError(
                f"Count mismatch for {file_path.name}: "
                f"expected {expected_count}, got {actual_count}"
            )

        # Display the successful validation result.
        print(f"{description}: VALID")
        print(f"  File: {file_path.name}")
        print(f"  Records/lines: {actual_count}")
        print(f"  Size: {file_path.stat().st_size} bytes")


# ============================================================
# 9. DATA GENERATION EXECUTION
# ============================================================

def main():
    # Generate the Parquet batch dataset.
    parquet_file, parquet_count = generate_parquet_data()

    # Generate the Avro batch dataset.
    avro_file, avro_count = generate_avro_data()

    # Generate the streaming datasets.
    (
        (local_stream_file, local_stream_count),
        (pubsub_stream_file, pubsub_stream_count),
        (malformed_file, malformed_count),
    ) = generate_streaming_data()

    # Store the generated file details for validation and reporting.
    generated_files = {
        "Parquet batch": (parquet_file, parquet_count),
        "Avro batch": (avro_file, avro_count),
        "Local streaming test": (
            local_stream_file,
            local_stream_count,
        ),
        "Pub/Sub-ready streaming": (
            pubsub_stream_file,
            pubsub_stream_count,
        ),
        "Malformed JSON test": (
            malformed_file,
            malformed_count,
        ),
    }

    # Display the generation summary heading.
    print("\n========== DATA GENERATION SUMMARY ==========")

    # Display the details of each generated file.
    for description, (file_path, record_count) in generated_files.items():

        # Display the dataset description.
        print(f"\n{description}")

        # Display the generated file name.
        print(f"  File: {file_path.name}")

        # Display the expected record or line count.
        print(f"  Expected records/lines: {record_count}")

        # Display the generated file size.
        print(f"  File size: {file_path.stat().st_size} bytes")

    # Validate the generated files.
    validate_generated_files(generated_files)

    # Display the final success message.
    print("\nSample data generation completed successfully.")

    # Remind the user that this script only creates local files.
    print("No data has been uploaded to Google Cloud.")


# ============================================================
# 10. SCRIPT ENTRY POINT
# ============================================================

# Execute main() only when this file is run directly.
if __name__ == "__main__":

    # Start the data generation process.
    main()
