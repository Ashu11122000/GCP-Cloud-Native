# Cloud-Native Data Platform on Google Cloud (Milestone Evaluation)

An end-to-end batch and streaming data engineering platform built and executed on Google Cloud Platform (`us-central1`, project `bigquery-practice-lab`). The platform ingests multi-format batch files (**Parquet** and **Avro**) and real-time HTTP events (**Cloud Run -> Pub/Sub -> Dataflow**), enforces schema and business-rule validation with dead-letter queue (DLQ) routing, curates a partitioned and clustered Medallion warehouse in **BigQuery** (`raw`, `processed`, `reporting`), and demonstrates **Dataplex**, **Column-Level Security (CLS)**, **Row-Level Security (RLS)**, **BigQuery Data Lineage**, **Cloud Logging**, and **Looker Studio** reporting.

---

## Architecture Overview

```mermaid
flowchart LR
    subgraph Batch["Batch Ingestion (ELT)"]
        P[orders_batch.parquet] --> GCS[(Cloud Storage Bucket<br/>bigquery-practice-lab-data-lake)]
        A[orders_batch.avro] --> GCS
        GCS -->|bq load| RAW_B[BigQuery: raw.orders_batch_staging]
    end

    subgraph Stream["Streaming Ingestion (ETL)"]
        HTTP[HTTP JSON Events] --> CR[Cloud Run: orders-ingestion-api]
        CR --> PS[[Pub/Sub: orders-stream-topic]]
        PS --> DF[Dataflow: orders-streaming-pipeline]
        DF -->|Valid Windowed Events| RAW_S[BigQuery: raw.orders_stream_staging]
    end

    RAW_B -->|Invalid Rows| DLQ[BigQuery: raw.error_records]
    DF -->|Malformed JSON / Bad Fields| DLQ
    DF -->|Structured Error Logs| LOG[Cloud Logging]

    RAW_B -->|Idempotent MERGE| PROC[BigQuery: processed.orders<br/>Partitioned + CLS + RLS]
    RAW_S -->|Idempotent MERGE| PROC

    PROC --> VIEW[BigQuery: reporting.vw_daily_region_sales]
    VIEW --> BI[Looker Studio Dashboard]

    GCS -.-> DP[Dataplex: orders-governance-lake<br/>Data Catalog & Lineage]
    RAW_B -.-> DP
    PROC -.-> DP
    VIEW -.-> DP
```

---

## Detailed Folder Structure

```text
D:\gcp-cloud-native-data-platform\
├── .gitignore                              # Excludes venv/, __pycache__/, *.pyc, output/, .env, and credential JSONs
├── README.md                               # Complete architecture, implementation guide, governance & conceptual docs
├── requirements.txt                        # Root Python dependencies for local generation, FastAPI & Apache Beam
├── data\                                   # Synthetic datasets generated via src/generate_data.py
│   ├── orders_batch.parquet                # Batch Parquet dataset (2 valid, 1 duplicate, 1 malformed record)
│   ├── orders_batch.avro                   # Batch Avro dataset (2 valid, 1 duplicate, 1 malformed record)
│   └── stream_events.jsonl                 # Streaming JSONL events (2 valid, 1 duplicate, 1 late, 2 malformed)
├── output\                                 # Local DirectRunner & Uvicorn dry-run outputs (gitignored)
│   ├── cloud_run_local.log                 # Captured local Uvicorn logs from FastAPI producer verification
│   ├── valid_stream.jsonl                  # Deduplicated valid streaming records from DirectRunner
│   └── error_stream.jsonl                  # Malformed records routed to DLQ during DirectRunner test
├── screenshots\                            # Google Cloud Console proof screenshots for evaluation submission
│   ├── Data Studio Reporting.png           # Looker Studio dashboard connected to reporting.vw_daily_region_sales
│   ├── Lineage-Graph.png                   # End-to-end BigQuery Data Lineage graph from staging to reporting view
│   ├── order-ingestion-api-metrics.png     # Cloud Run orders-ingestion-api service request metrics
│   ├── order-streaming-pipeline.png        # Dataflow Apache Beam streaming DAG & worker execution metrics
│   └── processed-schema.png                # BigQuery processed.orders schema showing CLS Policy Tag on customer_email
├── scripts\                                # Automated Bash CLI scripts executed in Google Cloud Shell
│   ├── 01_setup_gcp.sh                     # Enables 11 GCP APIs; creates GCS bucket, Pub/Sub topic/sub, BQ datasets/tables
│   ├── 02_batch_load.sh                    # Uploads Parquet & Avro to GCS; loads to BQ; runs batch DLQ & MERGE SQL
│   ├── 03_deploy_streaming.sh              # Binds Dataflow worker IAM; deploys Cloud Run & Dataflow; replays live events
│   ├── 04_governance_security.sh           # Creates reporting view, Data Catalog Policy Tag (CLS) & RLS access policy
│   ├── 05_cleanup.sh                       # Drains active Dataflow job & verifies zero running Compute Engine VMs
│   └── 06_dataplex_governance.sh           # Creates Dataplex Lake, Raw/Curated Zones & attaches GCS/BQ assets
├── sql\                                    # BigQuery DDL, transformations, reporting views & security policies
│   ├── 01_ddl_tables.sql                   # DDL for raw staging tables, error_records DLQ & partitioned processed.orders
│   ├── 02_batch_transform_merge.sql        # Batch quality validation, DLQ insert & idempotent MERGE into processed.orders
│   ├── 03_streaming_dedup_merge.sql        # Streaming deduplication (QUALIFY ROW_NUMBER) & idempotent MERGE
│   ├── 04_reporting_views.sql              # Gold reporting view (vw_daily_region_sales) & analytical verification queries
│   └── 05_row_level_security.sql           # BigQuery Row-Level Security (ROW ACCESS POLICY) filtered by region
└── src\                                    # Application & data pipeline source code
    ├── generate_data.py                    # Generates valid, duplicate, malformed & late test records (Parquet/Avro/JSONL)
    ├── send_test_events.py                 # Replays stream_events.jsonl over HTTP POST to Cloud Run /ingest
    ├── cloud_run_producer\                 # Serverless ingestion microservice (Stretch Goal #1)
    │   ├── main.py                         # FastAPI service accepting JSON orders and publishing to Pub/Sub
    │   ├── Dockerfile                      # Python 3.11-slim container build definition for Cloud Run
    │   └── requirements.txt                # Minimal container dependencies (fastapi, uvicorn, google-cloud-pubsub)
    └── dataflow_pipeline\                  # Unified Apache Beam ETL pipeline (DirectRunner & DataflowRunner)
        └── pipeline.py                     # Schema validation, DLQ routing, transforms, windowing & late-data handling
```

---

## Dependencies

### Local Development (`requirements.txt`)

- **`apache-beam[gcp]>=2.64.0`** (`2.78.0`) — Unified batch and streaming ETL framework supporting `DirectRunner` and `DataflowRunner`.
- **`pandas>=2.2.3`** & **`pyarrow>=18.1.0`** — Tabular data creation and Apache Parquet serialization.
- **`fastavro>=1.9.7`** — Schema-enforced Apache Avro binary serialization.
- **`fastapi>=0.115.6`** & **`uvicorn>=0.34.0`** — ASGI web framework and server for the Cloud Run ingestion service.
- **`google-cloud-pubsub>=2.27.1`** — Publishes incoming order events to Google Cloud Pub/Sub.
- **`requests>=2.32.3`** — HTTP client for replaying JSONL test payloads to Cloud Run.

### Cloud Run Container (`src/cloud_run_producer/requirements.txt`)

- `fastapi==0.115.6`, `uvicorn==0.34.0`, `google-cloud-pubsub==2.27.1`

---

## Complete Step-by-Step Implementation & Commands

### Part A: Local Windows Implementation & Dry-Run Verification

#### 1. Scaffold Repository & Virtual Environment (PowerShell)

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

#### 2. Generate Synthetic Batch & Streaming Datasets

```powershell
python src\generate_data.py
```

- Creates `data/orders_batch.parquet` (4 rows: 2 valid, 1 duplicate `ORD-1001`, 1 malformed `ORD-1003`).
- Creates `data/orders_batch.avro` (4 rows: 2 valid, 1 duplicate `ORD-2001`, 1 malformed `ORD-2003`).
- Creates `data/stream_events.jsonl` (6 events: 2 valid, 1 duplicate `ORD-3001`, 1 late arrival `ORD-3003` timestamped 20 minutes in the past, 1 business-rule invalid `ORD-3004`, and 1 corrupted JSON payload `ORD-3005`).

#### 3. Local Dry-Run Verification (Cloud Run Producer & Apache Beam DirectRunner)

```powershell
# Test FastAPI producer locally
python -m uvicorn main:app --app-dir src\cloud_run_producer --host 127.0.0.1 --port 8080

# Test Apache Beam pipeline locally on DirectRunner
python src\dataflow_pipeline\pipeline.py --mode local --runner DirectRunner
Get-Content output\valid_stream.jsonl
Get-Content output\error_stream.jsonl
```

---

### Part B: Google Cloud Execution (`us-central1`, `bigquery-practice-lab`)

#### 4. Provision Core Cloud Infrastructure (`scripts/01_setup_gcp.sh`)

```bash
bash scripts/01_setup_gcp.sh
```

- Enables `storage`, `pubsub`, `dataflow`, `bigquery`, `dataplex`, `datacatalog`, `datalineage`, `run`, `cloudbuild`, `artifactregistry`, and `logging` APIs.
- Creates GCS bucket `gs://bigquery-practice-lab-data-lake` (`US-CENTRAL1`).
- Creates Pub/Sub topic `orders-stream-topic` and pull subscription `orders-stream-sub`.
- Creates BigQuery datasets `raw`, `processed`, and `reporting`, and executes `sql/01_ddl_tables.sql` to create `raw.orders_batch_staging`, `raw.orders_stream_staging`, `raw.error_records`, and partitioned/clustered `processed.orders`.

#### 5. Execute Batch Ingestion & Idempotent ELT (`scripts/02_batch_load.sh`)

```bash
bash scripts/02_batch_load.sh
```

- Uploads `orders_batch.parquet` and `orders_batch.avro` to `gs://bigquery-practice-lab-data-lake/batch/`.
- Loads both formats into `bigquery-practice-lab.raw.orders_batch_staging` using `bq load --source_format=PARQUET` and `bq load --source_format=AVRO`.
- Runs `sql/02_batch_transform_merge.sql` to route 2 malformed batch records to `raw.error_records` (`BATCH_ELT`) and idempotently `MERGE` 4 deduplicated orders (`ORD-1001`, `ORD-1002`, `ORD-2001`, `ORD-2002`) into `processed.orders`.

#### 6. Deploy Cloud Run + Dataflow Streaming Pipeline (`scripts/03_deploy_streaming.sh`)

```bash
bash scripts/03_deploy_streaming.sh
```

- Grants `roles/dataflow.worker` to the default Compute Engine service account (`602118101700-compute@developer.gserviceaccount.com`).
- Deploys `orders-ingestion-api` to Cloud Run (`https://orders-ingestion-api-602118101700.us-central1.run.app`) with `ENABLE_PUBSUB=true`.
- Submits `orders-streaming-pipeline` (`2026-12-10_20_45_51-8677231651332112189`) to `DataflowRunner` (`--machine_type=e2-medium`, `--max_num_workers=1`, `--disk_size_gb=30`).
- Replays `data/stream_events.jsonl` via `python3 src/send_test_events.py`, processes events through Beam event-time windows (`FixedWindows(60)`, `allowed_lateness=3600`), routes 2 invalid records to `raw.error_records` (`STREAMING_ETL`), and runs `sql/03_streaming_dedup_merge.sql` to merge 3 unique streaming orders (`ORD-3001`, `ORD-3002`, `ORD-3003`) into `processed.orders`.

#### 7. Apply Reporting View, Column-Level Security & Row-Level Security (`scripts/04_governance_security.sh`)

```bash
bash scripts/04_governance_security.sh
```

- Creates Gold reporting view `bigquery-practice-lab.reporting.vw_daily_region_sales` (`sql/04_reporting_views.sql`).
- Creates Data Catalog Taxonomy `PII_Governance_Taxonomy` and Policy Tag `pii_customer_email`, attaching it to `processed.orders.customer_email` (CLS).
- Applies Row Access Policy `north_region_analyst_policy` (`sql/05_row_level_security.sql`) filtering `processed.orders` to `region = 'NORTH'`.

#### 8. Register Assets in Dataplex (`scripts/06_dataplex_governance.sh`)

```bash
bash scripts/06_dataplex_governance.sh
```

- Creates Dataplex Lake `orders-governance-lake` in `us-central1` with `raw-zone` (`orders-gcs-lake`, `orders-bq-raw`) and `curated-zone` (`orders-bq-processed`, `orders-bq-reporting`).

#### 9. Pause Compute & Conserve Free Trial Credits (`scripts/05_cleanup.sh`)

```bash
bash scripts/05_cleanup.sh
gcloud dataplex zones update raw-zone --lake=orders-governance-lake --location=us-central1 --no-discovery-enabled
gcloud dataplex zones update curated-zone --lake=orders-governance-lake --location=us-central1 --no-discovery-enabled
gcloud storage rm -r gs://bigquery-practice-lab-data-lake/dataflow/ || true
```

- Drains the Dataflow streaming job to stop `e2-medium` VM billing, pauses recurring Dataplex discovery scans, and removes temporary Dataflow staging objects while preserving all BigQuery tables, views, security policies, and Dataplex metadata.

---

## Verified Cloud Results Summary

- **Curated Warehouse (`bigquery-practice-lab.processed.orders`):** 7 unique deduplicated orders (`ORD-1001`, `ORD-1002` via `BATCH_PARQUET`; `ORD-2001`, `ORD-2002` via `BATCH_AVRO`; `ORD-3001`, `ORD-3002`, `ORD-3003` via `STREAMING`).
- **Dead-Letter Queue (`bigquery-practice-lab.raw.error_records`):** 4 quarantined records (`2` `BATCH_ELT` invalid emails + `2` `STREAMING_ETL` invalid email/malformed JSON).
- **Row-Level Security (RLS) Verification:** Querying `processed.orders` returns only the 3 `NORTH` region rows (`ORD-1001`, `ORD-2002`, `ORD-3001`), automatically filtering out `SOUTH`, `EAST`, and `WEST` rows.
- **Column-Level Security (CLS) Verification:** Querying `customer_email` without Fine-Grained Reader permission returns `Access Denied` protected by policy tag `PII_Governance_Taxonomy : pii_customer_email`.

---

## Console Proof Screenshots (`screenshots/`)

| Screenshot File                               | Demonstrated Capability                                                                                                              |
| :-------------------------------------------- | :----------------------------------------------------------------------------------------------------------------------------------- |
| `screenshots/order-ingestion-api-metrics.png` | Cloud Run FastAPI producer (`orders-ingestion-api`) active and handling HTTP ingestion traffic                                       |
| `screenshots/order-streaming-pipeline.png`    | Dataflow Apache Beam streaming DAG (`ReadFromPubSub` -> `ParseValidateTransform` -> `EventTimeWindowWithLateness` -> BigQuery sinks) |
| `screenshots/processed-schema.png`            | BigQuery `processed.orders` schema displaying the `pii_customer_email` Policy Tag (Column-Level Security)                            |
| `screenshots/Lineage-Graph.png`               | BigQuery Data Lineage graph tracing staging tables -> `processed.orders` -> `reporting.vw_daily_region_sales`                        |
| `screenshots/Data Studio Reporting.png`       | Looker Studio dashboard connected to `reporting.vw_daily_region_sales` visualizing regional orders and `order_tier` breakdown        |

---

## Requirement & Stretch Goal Coverage Matrix

| Category                   | Deliverable                                    | Implementation                                                                                        |
| :------------------------- | :--------------------------------------------- | :---------------------------------------------------------------------------------------------------- |
| **Mandatory**              | Git Repository                                 | Structured repo with Python pipelines, Bash CLI scripts, BigQuery SQL, screenshots, and `README.md`   |
| **Mandatory**              | Core GCP Services                              | Cloud Storage, Pub/Sub, Dataflow, BigQuery, and Dataplex provisioned in `us-central1`                 |
| **Mandatory + Stretch #2** | Batch Ingestion (`Parquet` & `Avro`)           | `src/generate_data.py` creates both formats; staged in GCS and loaded via `bq load`                   |
| **Mandatory + Stretch #1** | Streaming Ingestion (`Cloud Run` & `Dataflow`) | FastAPI service on Cloud Run (`POST /ingest`) publishes to Pub/Sub; Dataflow consumes via Apache Beam |
| **Mandatory + Stretch #3** | Idempotent Deduplication                       | Beam `GroupByKey` within event-time windows + BigQuery `QUALIFY ROW_NUMBER()` + `MERGE`               |
| **Mandatory + Stretch #4** | Invalid Record Handling & Error Table          | Bad records routed to `raw.error_records` from both Beam (`TaggedOutput`) and Batch SQL               |
| **Mandatory + Stretch #8** | Failure Logging & Cloud Logging                | Structured Python logging (`WARNING` and `ERROR`) captured in Cloud Logging                           |
| **Mandatory**              | Simple Transformations                         | `camelCase` to `snake_case` renaming, UTC ISO-8601 dates, derived `total_amount` and `order_tier`     |
| **Stretch #5**             | Late-Arriving Records                          | `TimestampedValue` + `FixedWindows(60)` + `allowed_lateness=3600` + `is_late_arrival` flag            |
| **Mandatory**              | BigQuery Medallion Warehouse                   | `raw`, `processed` (partitioned & clustered), and `reporting.vw_daily_region_sales`                   |
| **Stretch #6**             | Column-Level & Row-Level Security              | Data Catalog Policy Tag on `customer_email` (CLS) + `CREATE ROW ACCESS POLICY` on `region` (RLS)      |
| **Mandatory**              | Data Governance                                | Dataplex Lake/Zones/Assets, Data Catalog metadata inspection, BigQuery Data Lineage graph             |
| **Stretch #7 & #9**        | Looker Studio & Architecture Comparison        | Looker Studio report connected to `reporting.vw_daily_region_sales` + batch vs. streaming comparison  |

---

## Purpose of Metadata and Data Governance

- **Purpose of Metadata:** Metadata provides essential context across three dimensions: **technical metadata** (table schemas, column data types, partition/clustering keys, and Policy Tags), **operational metadata** (`ingestion_mode`, `ingested_at` timestamps, `is_late_arrival` flags, and Dataflow/Cloud Run execution logs), and **business metadata** (standardized definitions for `order_tier` and regional sales KPIs). Without structured metadata, cloud storage buckets and warehouse tables quickly degrade into unsearchable, untrusted "data swamps."
- **Purpose of Data Governance:** Data governance establishes unified discovery, access control, data quality enforcement, and end-to-end auditability across the platform. In this architecture, **Dataplex** organizes Cloud Storage and BigQuery datasets into logical `raw-zone` and `curated-zone` domains; **Data Catalog Policy Tags** (Column-Level Security) and **BigQuery Row-Level Security** enforce least-privilege access over sensitive PII (`customer_email`) and regional slices (`region`); and **BigQuery Data Lineage** provides full impact analysis from raw Parquet/Avro files and streaming topics to the final reporting view.

---

## Batch vs. Streaming Processing Comparison

| Dimension                           | Batch Processing (ELT in This Project)                                                                                          | Streaming Processing (ETL in This Project)                                                                                            |
| :---------------------------------- | :------------------------------------------------------------------------------------------------------------------------------ | :------------------------------------------------------------------------------------------------------------------------------------ |
| **Pipeline Path**                   | `orders_batch.parquet` & `.avro` -> Cloud Storage -> `bq load` (`raw.orders_batch_staging`) -> SQL `MERGE` (`processed.orders`) | HTTP JSON -> Cloud Run (`POST /ingest`) -> Pub/Sub -> Dataflow (`pipeline.py`) -> `raw.orders_stream_staging` -> SQL `MERGE`          |
| **Data Characteristics**            | Bounded, finite historical files processed in discrete scheduled runs                                                           | Unbounded, continuous event stream processed record-by-record in real time                                                            |
| **Latency & Cost Profile**          | Minutes-to-hours latency; optimizes throughput and compute cost with zero idle worker overhead                                  | Sub-second to seconds latency; requires continuously running streaming workers (drained after testing)                                |
| **Transformation & Quality Timing** | **ELT:** Raw files land in BigQuery first; SQL rules route invalid rows to `raw.error_records` and deduplicate via `MERGE`      | **ETL:** Apache Beam parses, validates, routes bad JSON to `raw.error_records`, and handles late events via watermarks before storage |
