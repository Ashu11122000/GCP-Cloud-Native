
# Import json to convert Python dictionaries into JSON strings.
import json

# Import Path to build reliable file paths independent of the terminal's current directory.
from pathlib import Path

# Import datetime to generate timestamps for order events.
from datetime import datetime, timedelta, timezone

# Import fastavro to create Avro files using a predefined schema.
import fastavro

# Import pandas to create DataFrames and write Parquet files.
import pandas as pd


# Get the root project directory (one level above the src directory).
PROJECT_ROOT = Path(__file__).resolve().parent.parent

# Create the data directory path inside the project.
DATA_DIR = PROJECT_ROOT / "data"

# Create the data directory if it does not already exist.
DATA_DIR.mkdir(parents=True, exist_ok=True)


# Generate the current UTC timestamp without microseconds.
now = datetime.now(timezone.utc).replace(microsecond=0)

# Convert the current timestamp into ISO 8601 format with a Z suffix for UTC.
ts_now = now.isoformat().replace("+00:00", "Z")

# Generate a timestamp 20 minutes before the current timestamp.
ts_late = (now - timedelta(minutes=20)).isoformat().replace("+00:00", "Z")


# ---------------------------------------------------------
# 1. BATCH DATA IN PARQUET FORMAT
# ---------------------------------------------------------

# Create four sample order records for the Parquet batch file.
parquet_records = [
    {
        "orderId": "ORD-1001",
        "custEmail": "aarav@example.com",
        "region": "NORTH",
        "productName": "Wireless Mouse",
        "quantity": 2,
        "unitPrice": 25.50,
        "orderTs": ts_now,
        "sourceFormat": "parquet",
    },
    {
        "orderId": "ORD-1002",
        "custEmail": "priya@example.com",
        "region": "SOUTH",
        "productName": "Mechanical Keyboard",
        "quantity": 1,
        "unitPrice": 120.00,
        "orderTs": ts_now,
        "sourceFormat": "parquet",
    },
    # Add a duplicate order ID to test duplicate detection and deduplication.
    {
        "orderId": "ORD-1001",
        "custEmail": "aarav@example.com",
        "region": "NORTH",
        "productName": "Wireless Mouse",
        "quantity": 2,
        "unitPrice": 25.50,
        "orderTs": ts_now,
        "sourceFormat": "parquet",
    },
    # Add invalid business data to test validation and error handling.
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

# Define the complete path for the Parquet output file.
parquet_file = DATA_DIR / "orders_batch.parquet"

# Convert the Python records into a Pandas DataFrame.
parquet_df = pd.DataFrame(parquet_records)

# Save the DataFrame in Parquet format without an unnecessary index column.
parquet_df.to_parquet(parquet_file, index=False)


# ---------------------------------------------------------
# 2. BATCH DATA IN AVRO FORMAT
# ---------------------------------------------------------

# Create four sample order records for the Avro batch file.
avro_records = [
    {
        "orderId": "ORD-2001",
        "custEmail": "rohan@example.com",
        "region": "EAST",
        "productName": "27-inch Monitor",
        "quantity": 1,
        "unitPrice": 299.99,
        "orderTs": ts_now,
        "sourceFormat": "avro",
    },
    {
        "orderId": "ORD-2002",
        "custEmail": "neha@example.com",
        "region": "NORTH",
        "productName": "Laptop Stand",
        "quantity": 2,
        "unitPrice": 45.00,
        "orderTs": ts_now,
        "sourceFormat": "avro",
    },
    # Add a duplicate order ID to test Avro batch deduplication.
    {
        "orderId": "ORD-2001",
        "custEmail": "rohan@example.com",
        "region": "EAST",
        "productName": "27-inch Monitor",
        "quantity": 1,
        "unitPrice": 299.99,
        "orderTs": ts_now,
        "sourceFormat": "avro",
    },
    # Add invalid business values while keeping the Avro data types correct.
    {
        "orderId": "ORD-2003",
        "custEmail": "invalid_user",
        "region": "SOUTH",
        "productName": "Webcam HD",
        "quantity": 1,
        "unitPrice": 0.0,
        "orderTs": ts_now,
        "sourceFormat": "avro",
    },
]

# Define the Avro schema that describes the structure and data types of each record.
avro_schema = {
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

# Define the complete path for the Avro output file.
avro_file = DATA_DIR / "orders_batch.avro"

# Open the Avro file in binary write mode.
with open(avro_file, "wb") as file:
    # Write all Avro records using the previously defined schema.
    fastavro.writer(file, avro_schema, avro_records)


# ---------------------------------------------------------
# 3. STREAMING DATA IN JSONL FORMAT
# ---------------------------------------------------------

# Create five valid JSON event objects for the streaming pipeline.
stream_events = [
    {
        "orderId": "ORD-3001",
        "custEmail": "kabir@example.com",
        "region": "NORTH",
        "productName": "Noise Cancelling Headphones",
        "quantity": 1,
        "unitPrice": 199.00,
        "orderTs": ts_now,
        "sourceFormat": "json",
    },
    {
        "orderId": "ORD-3002",
        "custEmail": "ananya@example.com",
        "region": "WEST",
        "productName": "Desk Mat",
        "quantity": 3,
        "unitPrice": 18.00,
        "orderTs": ts_now,
        "sourceFormat": "json",
    },
    # Add a duplicate event to test streaming deduplication.
    {
        "orderId": "ORD-3001",
        "custEmail": "kabir@example.com",
        "region": "NORTH",
        "productName": "Noise Cancelling Headphones",
        "quantity": 1,
        "unitPrice": 199.00,
        "orderTs": ts_now,
        "sourceFormat": "json",
    },
    # Add a late-arriving event with an event timestamp 20 minutes in the past.
    {
        "orderId": "ORD-3003",
        "custEmail": "vikram@example.com",
        "region": "SOUTH",
        "productName": "Ergonomic Chair",
        "quantity": 1,
        "unitPrice": 350.00,
        "orderTs": ts_late,
        "sourceFormat": "json",
    },
    # Add invalid business values to test streaming validation.
    {
        "orderId": "ORD-3004",
        "custEmail": "no-at-symbol",
        "region": "EAST",
        "productName": "HDMI Cable",
        "quantity": -2,
        "unitPrice": 12.00,
        "orderTs": ts_now,
        "sourceFormat": "json",
    },
]

# Define the complete path for the streaming JSONL output file.
jsonl_file = DATA_DIR / "stream_events.jsonl"

# Open the JSONL file in text write mode using UTF-8 encoding.
with open(jsonl_file, "w", encoding="utf-8") as file:
    # Process each streaming event one at a time.
    for event in stream_events:
        # Convert the Python dictionary into a JSON string and write one event per line.
        file.write(json.dumps(event) + "\n")

    # Add one deliberately corrupted JSON line to test JSON parsing errors.
    file.write('{"orderId": "ORD-3005", "corrupted_json_payload": missing_quotes\n')


# ---------------------------------------------------------
# 4. VERIFY GENERATED FILES
# ---------------------------------------------------------

# Define the expected output files and their expected record counts.
generated_files = {
    "Parquet batch": (parquet_file, len(parquet_records)),
    "Avro batch": (avro_file, len(avro_records)),
    "Streaming JSONL": (jsonl_file, len(stream_events) + 1),
}

# Print a heading before displaying the generated file information.
print("\n========== DATA GENERATION SUMMARY ==========")

# Display the name, record count, and file size for every generated file.
for file_name, (file_path, record_count) in generated_files.items():
    # Get the actual file size in bytes.
    file_size = file_path.stat().st_size

    # Print the generated file information.
    print(f"{file_name}: {file_path.name}")
    print(f"  Expected records/lines: {record_count}")
    print(f"  File size: {file_size} bytes")

# Print a final success message after all files have been created.
print("\nSample data generation completed successfully.")
