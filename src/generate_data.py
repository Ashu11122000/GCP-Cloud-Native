
# ============================================================
# GCP CLOUD-NATIVE DATA PLATFORM
# FILE: src/generate_data.py
# PURPOSE: Generate sample batch and streaming datasets.
# ============================================================


# Import json to convert Python dictionaries into JSON strings.
import json

# Import Path to create reliable file paths on Windows and Linux.
from pathlib import Path

# Import datetime to generate timestamps.
# Import timedelta to calculate timestamps in the past.
# Import timezone to generate timestamps in UTC.
from datetime import datetime, timedelta, timezone

# Import fastavro to generate Avro files.
import fastavro

# Import pandas to create DataFrames and generate Parquet files.
import pandas as pd


# ============================================================
# 1. PROJECT DIRECTORY CONFIGURATION
# ============================================================

# Get the absolute path of the current Python file.
SCRIPT_PATH = Path(__file__).resolve()

# Move two directory levels up to reach the project root.
PROJECT_ROOT = SCRIPT_PATH.parent.parent

# Define the location of the data directory.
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
# This timestamp will simulate a late-arriving event.
TS_LATE = (NOW - timedelta(minutes=20)).isoformat().replace("+00:00", "Z")


# ============================================================
# 3. PARQUET BATCH DATA GENERATION
# ============================================================

def generate_parquet_data():
    # Create sample order records for the Parquet batch dataset.
    records = [

        # Valid order record.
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

        # Valid order record.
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

        # Duplicate order ID to test deduplication.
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

        # Invalid business record to test validation.
        # The email, quantity, and timestamp are deliberately invalid.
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

    # Define the output path for the Parquet file.
    output_file = DATA_DIR / "orders_batch.parquet"

    # Convert the Python list of dictionaries into a Pandas DataFrame.
    dataframe = pd.DataFrame(records)

    # Write the DataFrame into Parquet format.
    # index=False prevents Pandas from adding an unnecessary index column.
    dataframe.to_parquet(output_file, index=False)

    # Return the output path and the number of generated records.
    return output_file, len(records)


# ============================================================
# 4. AVRO BATCH DATA GENERATION
# ============================================================

def generate_avro_data():
    # Create sample order records for the Avro batch dataset.
    records = [

        # Valid order record.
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

        # Valid order record.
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

        # Duplicate order ID to test deduplication.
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

        # Invalid business record to test validation.
        # The email is invalid and the unit price is zero.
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

    # Define the Avro schema.
    # This schema describes the fields and their required data types.
    schema = {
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

    # Define the output path for the Avro file.
    output_file = DATA_DIR / "orders_batch.avro"

    # Open the Avro file in binary write mode.
    with open(output_file, "wb") as file:

        # Write all records using the defined Avro schema.
        fastavro.writer(file, schema, records)

    # Return the output path and the number of generated records.
    return output_file, len(records)


# ============================================================
# 5. STREAMING JSONL DATA GENERATION
# ============================================================

def generate_streaming_data():
    # Create sample events for the streaming dataset.
    events = [

        # Valid streaming event.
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

        # Valid streaming event.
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

        # Duplicate event to test streaming deduplication.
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

        # Late-arriving event with a timestamp 20 minutes in the past.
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

        # Invalid business record to test streaming validation.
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

    # Define the output path for the streaming JSONL file.
    output_file = DATA_DIR / "stream_events.jsonl"

    # Open the JSONL file in text write mode using UTF-8 encoding.
    with open(output_file, "w", encoding="utf-8") as file:

        # Write each event as one independent JSON line.
        for event in events:

            # Convert the event dictionary into a JSON string.
            json_line = json.dumps(event)

            # Write the JSON string followed by a newline.
            file.write(json_line + "\n")

        # Add one intentionally corrupted JSON line.
        # This tests JSON parsing errors and dead-letter handling.
        file.write(
            '{"orderId": "ORD-3005", '
            '"corrupted_json_payload": missing_quotes\n'
        )

    # Return the output path and total number of lines.
    # The total includes five valid JSON objects and one corrupted line.
    return output_file, len(events) + 1


# ============================================================
# 6. DATA GENERATION EXECUTION
# ============================================================

def main():
    # Generate the Parquet batch dataset.
    parquet_file, parquet_count = generate_parquet_data()

    # Generate the Avro batch dataset.
    avro_file, avro_count = generate_avro_data()

    # Generate the streaming JSONL dataset.
    jsonl_file, jsonl_count = generate_streaming_data()

    # Store all generated file details for verification.
    generated_files = {
        "Parquet batch": (parquet_file, parquet_count),
        "Avro batch": (avro_file, avro_count),
        "Streaming JSONL": (jsonl_file, jsonl_count),
    }

    # Display the data generation summary heading.
    print("\n========== DATA GENERATION SUMMARY ==========")

    # Display the details of each generated file.
    for file_name, (file_path, record_count) in generated_files.items():

        # Check whether the generated file exists.
        if not file_path.exists():
            raise FileNotFoundError(f"Generated file not found: {file_path}")

        # Get the actual file size in bytes.
        file_size = file_path.stat().st_size

        # Display the generated file name.
        print(f"{file_name}: {file_path.name}")

        # Display the expected record or line count.
        print(f"  Expected records/lines: {record_count}")

        # Display the generated file size.
        print(f"  File size: {file_size} bytes")

        # Ensure the generated file is not empty.
        if file_size == 0:
            raise ValueError(f"Generated file is empty: {file_path}")

    # Display a final success message.
    print("\nSample data generation completed successfully.")


# ============================================================
# 7. SCRIPT ENTRY POINT
# ============================================================

# Execute main() only when this file is run directly.
# Importing this file from another Python script will not generate files.
if __name__ == "__main__":

    # Start the data generation process.
    main()
