# Cloud-Native Data Platform on Google Cloud (Milestone Evaluation)

An end-to-end batch and streaming data engineering platform built on Google Cloud Platform (`us-central1`, project `bigquery-practice-lab`). The platform ingests multi-format batch files (**Parquet** and **Avro**) and real-time HTTP events (**Cloud Run -> Pub/Sub -> Dataflow**), enforces schema and business-rule validation with dead-letter routing, curates a partitioned Medallion warehouse in **BigQuery** (`raw`, `processed`, `reporting`), and applies **Dataplex**, **Column-Level Security (CLS)**, **Row-Level Security (RLS)**, **Data Lineage**, **Cloud Logging**, and **Looker Studio** reporting.

---

## Current Implementation Progress

- [x] **Phase 1: Local Environment & Synthetic Data Generation** — Workspace scaffolded at `D:\gcp-cloud-native-data-platform`, Git initialized, Python `venv` configured, dependencies installed (`apache-beam 2.78.0`, `pandas`, `pyarrow`, `fastavro`, `fastapi`, `google-cloud-pubsub`), and `src/generate_data.py` verified (`orders_batch.parquet`, `orders_batch.avro`, `stream_events.jsonl`).
- [x] **Phase 2: Cloud Run Ingestion Producer (Local Verification)** — FastAPI producer (`src/cloud_run_producer/main.py`) and container files (`Dockerfile`, `requirements.txt`) created and tested locally via `uvicorn` (`/health` and `/ingest` with valid + malformed JSON logging).
- [x] **Phase 3: Apache Beam Streaming & Batch ETL Pipeline (Local Verification)** — `src/dataflow_pipeline/pipeline.py` created and executed on `DirectRunner`, verifying validation, `ERROR` logging, dead-letter routing (`error_stream.jsonl`), snake_case/ISO-8601/derived transformations, event-time windowing (`allowed_lateness=3600`), late-arrival detection, and in-window deduplication (`valid_stream.jsonl`).
- [x] **Phase 4: BigQuery Medallion SQL & Security Scripts** — All 5 SQL scripts (`sql/01_ddl_tables.sql` through `sql/05_row_level_security.sql`) written and syntax-validated locally.
- [ ] **Phase 5: Day 2 Automation Scripts & Initial Git Commit** — Populate `src/send_test_events.py` and `scripts/01`–`05*.ps1`, then commit the complete local codebase.
- [ ] **Phase 6: Google Cloud Execution, Governance & Screenshots** — Provision GCP resources in `us-central1`, execute batch and streaming pipelines, configure Dataplex/CLS/RLS/Looker Studio, capture Console screenshots, and drain Dataflow.

---

## Architecture Overview

```mermaid
flowchart LR
    subgraph Batch["Batch Ingestion (ELT)"]
        P[orders_batch.parquet] --> GCS[(Cloud Storage Bucket)]
        A[orders_batch.avro] --> GCS
        GCS -->|bq load| RAW_B[BigQuery: raw.orders_batch_staging]
    end

    subgraph Stream["Streaming Ingestion (ETL)"]
        HTTP[HTTP JSON Events] --> CR[Cloud Run: FastAPI Producer]
        CR --> PS[[Pub/Sub: orders-stream-topic]]
        PS --> DF[Dataflow: Apache Beam Pipeline]
        DF -->|Valid Windowed Events| RAW_S[BigQuery: raw.orders_stream_staging]
    end

    RAW_B -->|Invalid Rows| DLQ[BigQuery: raw.error_records]
    DF -->|Malformed JSON / Bad Fields| DLQ
    DF -->|Structured Error Logs| LOG[Cloud Logging]

    RAW_B -->|Idempotent MERGE| PROC[BigQuery: processed.orders<br/>Partitioned + CLS + RLS]
    RAW_S -->|Idempotent MERGE| PROC

    PROC --> VIEW[BigQuery: reporting.vw_daily_region_sales]
    VIEW --> BI[Looker Studio Dashboard]

    GCS -.-> DP[Dataplex Lake & Zones<br/>Data Catalog & Lineage]
    RAW_B -.-> DP
    PROC -.-> DP
    VIEW -.-> DP
```

---

## Detailed Folder Structure

```text
D:\gcp-cloud-native-data-platform\
├── .gitignore                              # Excludes venv, __pycache__, output/, .env, and credential JSONs
├── README.md                               # Project documentation, setup guide, architecture & conceptual write-ups
├── requirements.txt                        # Local Python dependencies for data generation, FastAPI & Apache Beam
├── data\                                   # Synthetic datasets generated locally via src/generate_data.py
│   ├── orders_batch.parquet                # Batch Parquet file (2 valid, 1 duplicate, 1 malformed record)
│   ├── orders_batch.avro                   # Batch Avro file (2 valid, 1 duplicate, 1 malformed record)
│   └── stream_events.jsonl                 # Streaming JSONL payloads (2 valid, 1 duplicate, 1 late, 2 malformed)
├── output\                                 # Local Apache Beam DirectRunner outputs & server logs (gitignored)
│   ├── cloud_run_local.log                 # Captured Uvicorn stdout/stderr logs from local dry-run test
│   ├── valid_stream.jsonl                  # Deduplicated valid records emitted by DirectRunner
│   └── error_stream.jsonl                  # Malformed records routed to DLQ by DirectRunner
├── screenshots\                            # GCP Console screenshots (GCS, Pub/Sub, Dataflow, BQ, Dataplex, Looker)
├── scripts\                                # Automated PowerShell CLI scripts for GCP deployment & teardown
│   ├── 01_setup_gcp.ps1                    # Enables APIs; creates GCS bucket, Pub/Sub topic/sub, BQ datasets & tables
│   ├── 02_batch_load.ps1                   # Uploads Parquet & Avro to GCS; loads to BQ; runs batch MERGE
│   ├── 03_deploy_streaming.ps1             # Deploys Cloud Run API & launches Dataflow streaming job (1 worker)
│   ├── 04_governance_security.ps1          # Creates reporting view & Data Catalog Policy Tag (CLS)
│   └── 05_cleanup.ps1                      # Drains Dataflow job & verifies zero active Compute Engine VMs
├── sql\                                    # BigQuery DDL, transformations, reporting views & security policies
│   ├── 01_ddl_tables.sql                   # Schemas for raw staging, error DLQ, and partitioned processed.orders
│   ├── 02_batch_transform_merge.sql        # Batch validation, DLQ routing & idempotent MERGE into processed.orders
│   ├── 03_streaming_dedup_merge.sql        # Streaming deduplication & idempotent MERGE into processed.orders
│   ├── 04_reporting_views.sql              # Gold reporting view (vw_daily_region_sales) & verification queries
│   └── 05_row_level_security.sql           # BigQuery Row-Level Security (ROW ACCESS POLICY) filtered by region
└── src\                                    # Application & data pipeline source code
    ├── generate_data.py                    # Generates synthetic Parquet, Avro, and JSONL test datasets
    ├── send_test_events.py                 # Replays stream_events.jsonl via HTTP POST to Cloud Run /ingest
    ├── cloud_run_producer\                 # Serverless ingestion microservice (Stretch Goal #1)
    │   ├── main.py                         # FastAPI service accepting JSON orders and publishing to Pub/Sub
    │   ├── Dockerfile                      # Python 3.11-slim container definition for Cloud Run
    │   └── requirements.txt                # Container runtime dependencies (fastapi, uvicorn, google-cloud-pubsub)
    └── dataflow_pipeline\                  # Unified Apache Beam ETL pipeline (DirectRunner & DataflowRunner)
        └── pipeline.py                     # Validation, DLQ routing, transforms, event-time windowing & lateness
```

---

## Dependencies

### Local Development (`requirements.txt`)
* **`apache-beam[gcp]>=2.64.0`** (installed `2.78.0`) — Unified batch/streaming ETL framework for `DirectRunner` and `DataflowRunner`.
* **`pandas>=2.2.3`** & **`pyarrow>=18.1.0`** — DataFrame construction and Apache Parquet serialization.
* **`fastavro>=1.9.7`** — Schema-enforced Apache Avro serialization.
* **`fastapi>=0.115.6`** & **`uvicorn>=0.34.0`** — ASGI web framework and server for the Cloud Run ingestion producer.
* **`google-cloud-pubsub>=2.27.1`** — Publishes incoming JSON events to Google Cloud Pub/Sub.
* **`requests>=2.32.3`** — HTTP client used by `src/send_test_events.py` to replay test events.

### Cloud Run Container (`src/cloud_run_producer/requirements.txt`)
* `fastapi==0.115.6`, `uvicorn==0.34.0`, `google-cloud-pubsub==2.27.1`

---

## Local Setup & Verification Steps Completed

### 1. Environment & Repository Initialization
```powershell
New-Item -ItemType Directory -Force -Path "D:\gcp-cloud-native-data-platform"
Set-Location "D:\gcp-cloud-native-data-platform"
git init

python -m venv venv
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
.\venv\Scripts\Activate.ps1

python -m pip install --upgrade pip
pip install -r requirements.txt
```

### 2. Synthetic Multi-Format Data Generation
```powershell
python src\generate_data.py
```
* **Output verified:** `data/orders_batch.parquet` (4 rows), `data/orders_batch.avro` (4 rows), and `data/stream_events.jsonl` (6 events including duplicates, a 20-minute late arrival, invalid business fields, and a malformed JSON line).

### 3. Local Cloud Run Producer Dry-Run
```powershell
python -m uvicorn main:app --app-dir src\cloud_run_producer --host 127.0.0.1 --port 8080
```
* **Output verified:** `GET /health` returned `{"status":"ok","pubsub_enabled":false}`; `POST /ingest` accepted valid JSON payloads (`INFO`) and logged malformed JSON payloads (`WARNING`) while forwarding raw strings downstream.

### 4. Local Apache Beam Pipeline Execution (`DirectRunner`)
```powershell
python src\dataflow_pipeline\pipeline.py --mode local --runner DirectRunner
```
* **Output verified:**
  * `output/valid_stream.jsonl`: 3 deduplicated, standardized records (`ORD-3001`, `ORD-3002`, `ORD-3003`) with `snake_case` columns, ISO-8601 timestamps, derived `total_amount` & `order_tier`, and `is_late_arrival` flags.
  * `output/error_stream.jsonl`: 2 dead-letter records (`ORD-3004` invalid email/negative quantity, `ORD-3005` JSON syntax error) logged at `ERROR` level.

### 5. BigQuery SQL Script Validation
* Verified statement counts and balanced syntax across all 5 files in `sql/` (`01_ddl_tables.sql`, `02_batch_transform_merge.sql`, `03_streaming_dedup_merge.sql`, `04_reporting_views.sql`, `05_row_level_security.sql`).

---

## Requirement & Stretch Goal Coverage Matrix

| Category | Deliverable | Implementation |
| :--- | :--- | :--- |
| **Mandatory** | Git Repository | Structured repo with Python pipelines, PowerShell CLI scripts, BigQuery SQL, screenshots, and `README.md` |
| **Mandatory** | Core GCP Services | Cloud Storage, Pub/Sub, Dataflow, BigQuery, and Dataplex provisioned in `us-central1` |
| **Mandatory + Stretch #2** | Batch Ingestion (`Parquet` & `Avro`) | `src/generate_data.py` creates both formats; staged in GCS and loaded via `bq load` |
| **Mandatory + Stretch #1** | Streaming Ingestion (`Cloud Run` & `Dataflow`) | FastAPI service on Cloud Run (`POST /ingest`) publishes to Pub/Sub; Dataflow consumes via Apache Beam |
| **Mandatory + Stretch #3** | Idempotent Deduplication | Beam `GroupByKey` within event-time windows + BigQuery `QUALIFY ROW_NUMBER()` + `MERGE` |
| **Mandatory + Stretch #4** | Invalid Record Handling & Error Table | Bad records routed to `raw.error_records` from both Beam (`TaggedOutput`) and Batch SQL |
| **Mandatory + Stretch #8** | Failure Logging & Cloud Logging | Structured Python logging (`WARNING` and `ERROR`) viewable in Cloud Logging |
| **Mandatory** | Simple Transformations | `camelCase` to `snake_case` renaming, UTC ISO-8601 dates, derived `total_amount` and `order_tier` |
| **Stretch #5** | Late-Arriving Records | `TimestampedValue` + `FixedWindows(60)` + `allowed_lateness=3600` + `is_late_arrival` flag |
| **Mandatory** | BigQuery Medallion Warehouse | `raw`, `processed` (partitioned & clustered), and `reporting.vw_daily_region_sales` |
| **Stretch #6** | Column-Level & Row-Level Security | Data Catalog Policy Tag on `customer_email` (CLS) + `CREATE ROW ACCESS POLICY` on `region` (RLS) |
| **Mandatory** | Data Governance | Dataplex Lake/Zones/Assets, Data Catalog metadata inspection, BigQuery Data Lineage graph |
| **Stretch #7 & #9** | Looker Studio & Architecture Comparison | Looker Studio report connected to `reporting.vw_daily_region_sales` + batch vs. streaming comparison |

---

## Purpose of Metadata and Data Governance

* **Purpose of Metadata:** Metadata provides essential context across three dimensions: **technical metadata** (table schemas, column data types, partition/clustering keys, and Policy Tags), **operational metadata** (`ingestion_mode`, `ingested_at` timestamps, `is_late_arrival` flags, and Dataflow/Cloud Run execution logs), and **business metadata** (standardized definitions for `order_tier` and regional sales KPIs). Without structured metadata, cloud storage buckets and warehouse tables quickly degrade into unsearchable, untrusted "data swamps."
* **Purpose of Data Governance:** Data governance establishes unified discovery, access control, data quality enforcement, and end-to-end auditability across the platform. In this architecture, **Dataplex** organizes Cloud Storage and BigQuery datasets into logical `raw-zone` and `curated-zone` domains; **Data Catalog Policy Tags** (Column-Level Security) and **BigQuery Row-Level Security** enforce least-privilege access over sensitive PII (`customer_email`) and regional slices (`region`); and **BigQuery Data Lineage** provides full impact analysis from raw Parquet/Avro files and streaming topics to the final reporting view.

---

## Batch vs. Streaming Processing Comparison

| Dimension | Batch Processing (ELT in This Project) | Streaming Processing (ETL in This Project) |
| :--- | :--- | :--- |
| **Pipeline Path** | `orders_batch.parquet` & `.avro` -> Cloud Storage -> `bq load` (`raw.orders_batch_staging`) -> SQL `MERGE` (`processed.orders`) | HTTP JSON -> Cloud Run (`POST /ingest`) -> Pub/Sub -> Dataflow (`pipeline.py`) -> `raw.orders_stream_staging` -> SQL `MERGE` |
| **Data Characteristics** | Bounded, finite historical files processed in discrete scheduled runs | Unbounded, continuous event stream processed record-by-record in real time |
| **Latency & Cost Profile** | Minutes-to-hours latency; optimizes throughput and compute cost with zero idle worker overhead | Sub-second to seconds latency; requires continuously running streaming workers (drained after testing) |
| **Transformation & Quality Timing** | **ELT:** Raw files land in BigQuery first; SQL rules route invalid rows to `raw.error_records` and deduplicate via `MERGE` | **ETL:** Apache Beam parses, validates, routes bad JSON to `raw.error_records`, and handles late events via watermarks before storage |