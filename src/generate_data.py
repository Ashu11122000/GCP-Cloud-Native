# This Python script generates sample datasets for GCP cloud-native Platform.
# Google cloud-native is a way to build and run apps from the start for Google Cloud using small parts, and containers.

# json converts Python Dictionaries into JSON strings.
import json

# os creates directories and handles operating-system operations.
import os

# datetime generates current timestamps
# timedelta calculates a timestamp 20 minutes in the past
# timezone allows timestamps to be generated in UTC.
from datetime import datetime, timedelta, timezone

# Creates Avro files
import fastavro

# Creates DataFrames and write Parquet files
import pandas as pd

# Creates a folder named data if it doesn't exist and prevents an error if the folder already exists.
os.makedirs("data", exist_ok=True)

# Gets the current date and time
now = datetime.now(timezone.utc)

# Converts the current timestamp into a standard date-time string
ts_now = now.strftime("%Y-%m-%dT%H:%M:%SZ")

# Creates a timestamp 20 minutes earlier than the current time to simulate a late-arriving event.
# A late-arriving event is an event that reaches the pipeline later than expected, even though its event timestamp belongs to an earlier period.
ts_late = (now - timedelta(minutes=20)).strftime("%Y-%m-%dT%H:%M:%SZ")

# 1. Batch Parquet Records (2 valid, 1 duplicate, 1 malformed)
# This section creates sample batch order records.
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
    # Duplicate orderId to verify idempotent deduplication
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
    # Malformed record (bad email, negative quantity, invalid timestamp)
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

# Converts the Python records into a Pandas DataFrameand saves the DataFrame in Parquet format and prevents Pandas from adding an unnecessary index column.
# Parquet is a columnar storage file format commonly used in data engineering and analytics. 
# It stores data by columns rather than storing complete rows together which makes it useful for analytical queries that real selected columns.
pd.DataFrame(parquet_records).to_parquet("data/orders_batch.parquet", index=False)

# 2. Batch Avro Records (2 valid, 1 duplicate, 1 malformed)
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
    # Duplicate orderId across Avro batch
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
    # Malformed record (bad email, zero unitPrice)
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

# open() creates the Avro file.
# "wb" means write in binary mode.
# f is a variable that represents the opened file object that holds the reference to the opened file.
# fastavro.writer() writes the records using the defined schema.
# Avro is a row-oriented serialization format. It is useful for data exchange and systems where a defined schema is important.
with open("data/orders_batch.avro", "wb") as f:
    fastavro.writer(f, avro_schema, avro_records)

# 3. Streaming JSONL Events (valid, duplicate, late-arriving, invalid values, corrupted JSON)
# JSONL means JSON Lines. Unilke a regular JSON array, each line contains one independent JSON object.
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
    # Duplicate streaming event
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
    # Late-arriving event (timestamped 20 minutes in the past)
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
    # Invalid business values (bad email & negative quantity)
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

with open("data/stream_events.jsonl", "w", encoding="utf-8") as f:
    for event in stream_events:
        f.write(json.dumps(event) + "\n")
    # Raw corrupted JSON line to test JSONDecodeError logging & dead-letter routing
    f.write('{"orderId": "ORD-3005", "corrupted_json_payload": missing_quotes\n')

print("Generated data/orders_batch.parquet, data/orders_batch.avro, and data/stream_events.jsonl")
