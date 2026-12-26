# Cloud-Native Data Platform on Google Cloud

## Milestone Evaluation – Batch, Streaming, BigLake, Schema Registry & Data Governance

An end-to-end cloud-native data engineering platform implemented on **Google Cloud Platform (GCP)** in `us-central1`, using project `bigquery-practice-lab`.

The platform demonstrates two ingestion patterns:

- **Batch ingestion:** Parquet and Avro files land in Google Cloud Storage (GCS), which acts as the data lake. BigLake external tables provide a query interface over lake data, while BigQuery staging tables support structured ELT processing.
- **Streaming ingestion:** HTTP JSON events are accepted by a Cloud Run service, published to a schema-bound Pub/Sub topic, validated against a registered Pub/Sub schema, and consumed by an Apache Beam Dataflow pipeline.

Both ingestion paths feed a governed BigQuery warehouse using raw, processed, and reporting layers. The platform also demonstrates data quality checks, deduplication, dead-letter handling, late-arriving events, Dataplex governance, BigQuery security, Data Catalog metadata, BigQuery Data Lineage, Cloud Logging, and Cloud DLP inspection.

---

# 1. Project Information

| Property             | Value                                  |
| -------------------- | -------------------------------------- |
| Google Cloud project | `bigquery-practice-lab`                |
| Project number       | `602118101700`                         |
| Region               | `us-central1`                          |
| Cloud Storage bucket | `gs://bigquery-practice-lab-data-lake` |
| Pub/Sub schema       | `orders-event-schema`                  |
| Pub/Sub topic        | `orders-stream-topic`                  |
| Pub/Sub subscription | `orders-stream-sub`                    |
| Cloud Run service    | `orders-ingestion-api`                 |
| Dataflow pipeline    | `orders-streaming-pipeline`            |
| BigQuery datasets    | `raw`, `processed`, `reporting`        |
| Dataplex lake        | `orders-governance-lake`               |
| Dataplex zones       | `raw-zone`, `curated-zone`             |

---

# 2. High-Level Design (HLD)

## 2.1 Overall Architecture

The platform has two independent ingestion paths that converge into a common BigQuery warehouse.

1. Batch data is stored in GCS and exposed through BigLake external tables.
2. Streaming data is published through a schema-bound Pub/Sub topic and processed by Dataflow.
3. Both paths use BigQuery staging, validation, and deduplication before loading the curated warehouse.
4. Reporting views expose analytical data to Looker Studio.
5. Dataplex, Data Catalog, IAM, CLS, RLS, DLP, and Data Lineage provide governance and security.

```mermaid
flowchart TB
    subgraph BATCH["BATCH INGESTION - DATA LAKE AND BIGLAKE"]
        BP["Parquet File"]
        BA["Avro File"]
        GCS[("Cloud Storage Data Lake")]
        BL["BigLake External Tables"]
        BST["BigQuery raw.orders_batch_staging"]
        BSQL["SQL Validation and Deduplication"]

        BP --> GCS
        BA --> GCS
        GCS --> BL
        GCS -->|"BigQuery load"| BST
        BL -.->|"Lake query access"| BST
        BST --> BSQL
    end

    subgraph STREAM["STREAMING INGESTION - SCHEMA-VALIDATED PUB/SUB"]
        HTTP["HTTP JSON Events"]
        CR["Cloud Run orders-ingestion-api"]
        SCHEMA["Pub/Sub Schema Registry"]
        TOPIC[["Schema-bound Pub/Sub Topic<br/>orders-stream-topic"]]
        SUB["Pub/Sub Subscription<br/>orders-stream-sub"]
        DF["Dataflow Apache Beam Pipeline"]
        SST["BigQuery raw.orders_stream_staging"]

        HTTP --> CR
        SCHEMA -.->|"Schema definition and validation"| TOPIC
        CR -->|"Publish JSON messages"| TOPIC
        TOPIC --> SUB
        SUB --> DF
        DF -->|"Valid events"| SST
    end

    BSQL --> PROC["BigQuery processed.orders"]
    SST --> SQLS["Streaming Deduplication and MERGE"]
    SQLS --> PROC

    BSQL -->|"Invalid batch records"| DLQ["BigQuery raw.error_records"]
    DF -->|"Invalid or malformed events"| DLQ

    PROC --> VIEW["reporting.vw_daily_region_sales"]
    VIEW --> BI["Looker Studio Dashboard"]

    GCS -.-> DP["Dataplex Governance"]
    BL -.-> DP
    BST -.-> DP
    PROC -.-> DP
    VIEW -.-> DP

    DLQ --> LOG["Cloud Logging and Error Monitoring"]
    DF --> LOG
    CR --> LOG
```

_The diagram represents the logical architecture. Solid arrows show data movement; dotted arrows show governance, metadata, or schema relationships._

## 2.2 Batch HLD – Cloud Storage Data Lake and BigLake

The batch architecture uses GCS as the persistent data lake and BigLake as the query layer over files stored in the lake.

```mermaid
flowchart TD
    A["Synthetic Batch Data Generator<br/>src/generate_data.py"]
    P["orders_batch.parquet"]
    V["orders_batch.avro"]

    GCS[("GCS Data Lake<br/>bigquery-practice-lab-data-lake")]
    RAWPATH["batch/ folder<br/>Raw Parquet and Avro files"]

    BL["BigLake External Tables"]
    BQLOAD["BigQuery Load Job"]
    STAGE["raw.orders_batch_staging"]

    VALIDATE["SQL Data Quality Validation"]
    DUP["Duplicate Detection"]
    DLQ["raw.error_records"]
    MERGE["Idempotent BigQuery MERGE"]
    CURATED["processed.orders"]

    A --> P
    A --> V
    P --> RAWPATH
    V --> RAWPATH
    RAWPATH --> GCS

    GCS --> BL
    GCS --> BQLOAD
    BQLOAD --> STAGE

    BL -.->|"Query lake-resident data"| VALIDATE
    STAGE --> VALIDATE
    VALIDATE --> DUP
    DUP -->|"Invalid records"| DLQ
    DUP --> MERGE
    MERGE --> CURATED
```

### Batch processing sequence

1. `src/generate_data.py` generates synthetic order records.
2. The generator creates two batch formats:
   - `orders_batch.parquet`
   - `orders_batch.avro`
3. Both files are uploaded to:

   `gs://bigquery-practice-lab-data-lake/batch/`

4. GCS stores the original files as the raw data lake layer.
5. BigLake external tables expose lake-resident data through BigQuery without requiring the source files to be copied into native BigQuery storage for every query.
6. The batch load process loads the Parquet and Avro files into `raw.orders_batch_staging`.
7. SQL transformations validate required fields and business rules.
8. Duplicate records are identified and removed.
9. Invalid records are routed to `raw.error_records`.
10. Valid records are inserted or updated in `processed.orders` using an idempotent `MERGE`.

### Why both Cloud Storage and BigLake?

| Component                | Responsibility                                             |
| ------------------------ | ---------------------------------------------------------- |
| Cloud Storage            | Durable object storage for original Parquet and Avro files |
| Data Lake                | Logical storage layer containing raw source data           |
| BigLake                  | Provides governed query access to data stored in the lake  |
| BigQuery staging         | Holds records loaded for structured ELT processing         |
| BigQuery processed layer | Stores validated and deduplicated warehouse records        |

**Important distinction:** GCS stores the original files. BigLake provides a table interface over lake data. BigQuery staging and processed tables support the warehouse transformations and reporting workload.

## 2.3 Streaming HLD – Pub/Sub Schema Registry and Schema-Bound Topic

The streaming architecture uses a registered Avro schema with JSON message encoding for the Pub/Sub topic.

```mermaid
flowchart TD
    SOURCE["HTTP JSON Order Events"]
    RUN["Cloud Run<br/>orders-ingestion-api"]
    SCHEMA["Pub/Sub Schema Registry<br/>orders-event-schema<br/>Avro schema definition"]
    TOPIC[["Pub/Sub Topic<br/>orders-stream-topic<br/>JSON message encoding"]]
    SUB["Pub/Sub Subscription<br/>orders-stream-sub"]
    DATAFLOW["Dataflow<br/>Apache Beam streaming pipeline"]
    PARSE["Parse and Validate Events"]
    DEDUP["Deduplication and Event-Time Processing"]
    VALID["Valid Events"]
    INVALID["Invalid / Malformed Events"]
    BQVALID["raw.orders_stream_staging"]
    DLQ["raw.error_records"]
    MERGE["BigQuery SQL MERGE"]
    CURATED["processed.orders"]

    SOURCE --> RUN
    SCHEMA -.->|"Schema associated with topic"| TOPIC
    RUN -->|"Publish JSON payload"| TOPIC
    TOPIC --> SUB
    SUB --> DATAFLOW
    DATAFLOW --> PARSE
    PARSE --> DEDUP
    DEDUP --> VALID
    DEDUP --> INVALID
    VALID --> BQVALID
    INVALID --> DLQ
    BQVALID --> MERGE
    MERGE --> CURATED
```

### Streaming processing sequence

1. A client sends an HTTP JSON order event to the Cloud Run service.
2. The Cloud Run service `orders-ingestion-api` receives the event through its `/ingest` endpoint.
3. The service publishes the event to the Pub/Sub topic `orders-stream-topic`.
4. The topic is associated with the registered Pub/Sub schema `orders-event-schema`.
5. The registered schema defines the expected order-event structure using Avro schema syntax.
6. The topic uses JSON message encoding. Pub/Sub validates published messages against the associated schema.
7. The subscription `orders-stream-sub` makes published messages available to the Dataflow consumer.
8. The Apache Beam pipeline reads messages from the subscription.
9. The pipeline parses and validates event content and applies business rules.
10. Valid events are written to `raw.orders_stream_staging`.
11. Invalid or malformed events are routed to `raw.error_records`.
12. BigQuery SQL performs final deduplication and idempotent `MERGE` into `processed.orders`.

### Pub/Sub schema configuration

| Component        | Configuration                        |
| ---------------- | ------------------------------------ |
| Schema name      | `orders-event-schema`                |
| Schema format    | Avro                                 |
| Schema source    | `schemas/order_event.avsc`           |
| Topic            | `orders-stream-topic`                |
| Message encoding | JSON                                 |
| Subscription     | `orders-stream-sub`                  |
| Producer         | Cloud Run `orders-ingestion-api`     |
| Consumer         | Dataflow `orders-streaming-pipeline` |

**Why use a schema-bound topic?**

- Establishes a shared event contract between producers and consumers.
- Rejects messages that do not conform to the registered schema.
- Reduces incompatible event structures entering the streaming pipeline.
- Makes event fields and data types explicit.
- Separates schema definition from application implementation.

**Schema validation and business validation are different.**

Pub/Sub schema validation checks message compatibility with the registered schema. Dataflow performs additional parsing, data-quality, and business-rule checks, such as validating email format, required fields, and order values.

---

# 3. BigQuery Medallion Architecture

The warehouse follows a three-layer logical design.

```mermaid
flowchart TD
    RAW["RAW LAYER<br/>raw"]
    PROCESSED["PROCESSED LAYER<br/>processed"]
    REPORTING["REPORTING LAYER<br/>reporting"]

    BATCH["Batch staging"]
    STREAM["Streaming staging"]
    ERRORS["Error records / DLQ"]

    ORDERS["processed.orders<br/>Validated and deduplicated"]
    VIEW["vw_daily_region_sales"]

    BATCH --> RAW
    STREAM --> RAW
    ERRORS --> RAW

    RAW --> PROCESSED
    PROCESSED --> ORDERS
    ORDERS --> REPORTING
    REPORTING --> VIEW
    VIEW --> BI["Looker Studio"]
```

| Layer              | Dataset     | Purpose                                               |
| ------------------ | ----------- | ----------------------------------------------------- |
| Raw / Bronze       | `raw`       | Batch staging, streaming staging, and invalid records |
| Processed / Silver | `processed` | Validated, deduplicated, transformed order records    |
| Reporting / Gold   | `reporting` | Analytical views and reporting-ready datasets         |

### Main BigQuery tables and views

| Resource                          | Purpose                                        |
| --------------------------------- | ---------------------------------------------- |
| `raw.orders_batch_staging`        | Batch records loaded from Parquet and Avro     |
| `raw.orders_stream_staging`       | Valid streaming records received from Dataflow |
| `raw.error_records`               | Invalid, malformed, or rejected records        |
| `processed.orders`                | Curated order table                            |
| `reporting.vw_daily_region_sales` | Daily regional sales reporting view            |

The curated `processed.orders` table is partitioned by `order_date` and clustered by `region` and `ingestion_mode`.

---

# 4. Detailed Repository Structure

```text
D:\gcp-cloud-native-data-platform\
│
├── .gitignore
├── README.md
├── requirements.txt
├── requirements-cloud-run.txt
├── requirements-dataflow.txt
│
├── config\
│   └── orders_aspect_values.yaml
│
├── data\
│   ├── orders_batch.parquet
│   ├── orders_batch.avro
│   └── stream_events.jsonl
│
├── output\
│   ├── cloud_run_local.log
│   ├── valid_stream.jsonl
│   └── error_stream.jsonl
│
├── schemas\
│   └── order_event.avsc
│
├── screenshots\
│   ├── Data Studio Reporting.png
│   ├── Lineage-Graph.png
│   ├── order-ingestion-api-metrics.png
│   ├── order-streaming-pipeline.png
│   └── processed-schema.png
│
├── scripts\
│   ├── 01_setup_gcp.sh
│   ├── 02_batch_load.sh
│   ├── 03_deploy_streaming.sh
│   ├── 04_governance_security.sh
│   ├── 05_cleanup.sh
│   ├── 06_dataplex_governance.sh
│   ├── 07_datalake_biglake.sh
│   ├── 08_schema_registry.sh
│   ├── 09_data_catalog_metadata.sh
│   ├── 10_cloud_dlp_scan.sh
│   └── 99_cleanup.sh
│
├── sql\
│   ├── 01_ddl_tables.sql
│   ├── 02_batch_transform_merge.sql
│   ├── 03_streaming_dedup_merge.sql
│   ├── 04_reporting_views.sql
│   ├── 05_row_level_security.sql
│   ├── 06_biglake_tables.sql
│   └── 07_dlp_verification.sql
│
└── src\
    ├── generate_data.py
    ├── send_test_events.py
    ├── dlp_scanner.py
    │
    ├── cloud_run_producer\
    │   ├── main.py
    │   ├── Dockerfile
    │   └── requirements.txt
    │
    └── dataflow_pipeline\
        └── pipeline.py
```

_The structure above documents the project files and components used in the implementation. Generated local output and screenshots may be excluded from Git depending on the repository's `.gitignore` configuration._

## 4.1 Important Python files

| File                                | Responsibility                                                              |
| ----------------------------------- | --------------------------------------------------------------------------- |
| `src/generate_data.py`              | Generates synthetic Parquet, Avro, and JSONL records                        |
| `src/send_test_events.py`           | Replays streaming JSON events to the Cloud Run HTTP endpoint                |
| `src/cloud_run_producer/main.py`    | FastAPI producer that publishes order events to Pub/Sub                     |
| `src/cloud_run_producer/Dockerfile` | Container definition for Cloud Run                                          |
| `src/dataflow_pipeline/pipeline.py` | Apache Beam parsing, validation, event-time processing, and BigQuery output |
| `src/dlp_scanner.py`                | Starts and monitors Cloud DLP inspection jobs                               |

## 4.2 Important Bash scripts

| Script                        | Responsibility                                                                |
| ----------------------------- | ----------------------------------------------------------------------------- |
| `01_setup_gcp.sh`             | Provisions core GCP APIs and infrastructure                                   |
| `02_batch_load.sh`            | Uploads batch files, loads staging tables, and executes batch transformations |
| `03_deploy_streaming.sh`      | Configures IAM and deploys Cloud Run and Dataflow                             |
| `04_governance_security.sh`   | Configures BigQuery reporting and security controls                           |
| `05_cleanup.sh`               | Stops or drains compute resources used by the deployment                      |
| `06_dataplex_governance.sh`   | Creates Dataplex lake, zones, and asset attachments                           |
| `07_datalake_biglake.sh`      | Configures the data lake and BigLake resources                                |
| `08_schema_registry.sh`       | Creates the Pub/Sub schema, schema-bound topic, and subscription              |
| `09_data_catalog_metadata.sh` | Configures Data Catalog metadata and governance aspects                       |
| `10_cloud_dlp_scan.sh`        | Validates prerequisites and runs the Cloud DLP scanner                        |
| `99_cleanup.sh`               | Project cleanup script; review its actions before execution                   |

---

# 5. Dependencies

## 5.1 Local Python dependencies

The project uses the following libraries:

| Dependency              | Purpose                                                    |
| ----------------------- | ---------------------------------------------------------- |
| `apache-beam[gcp]`      | Batch/stream processing framework and Dataflow integration |
| `pandas`                | Tabular data generation                                    |
| `pyarrow`               | Parquet serialization                                      |
| `fastavro`              | Avro serialization                                         |
| `fastapi`               | HTTP ingestion API                                         |
| `uvicorn`               | Local ASGI server                                          |
| `google-cloud-pubsub`   | Pub/Sub publishing                                         |
| `google-cloud-dlp`      | Cloud DLP inspection                                       |
| `google-cloud-bigquery` | BigQuery access                                            |
| `requests`              | HTTP event replay                                          |

Install the project dependencies using the repository's requirements files:

```powershell
python -m pip install --upgrade pip
pip install -r requirements.txt
pip install -r requirements-cloud-run.txt
pip install -r requirements-dataflow.txt
```

The Cloud Run container uses its own dependency file:

`src/cloud_run_producer/requirements.txt`

---

# 6. Implementation Guide

## Part A – Local Development and Testing

### Step 1. Create and activate the virtual environment

Run in Windows PowerShell:

```powershell
Set-Location "D:\gcp-cloud-native-data-platform"

python -m venv venv

Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass

.\venv\Scripts\Activate.ps1

python -m pip install --upgrade pip
```

### Step 2. Install dependencies

```powershell
pip install -r requirements.txt
pip install -r requirements-cloud-run.txt
pip install -r requirements-dataflow.txt

pip check
```

### Step 3. Generate test data

```powershell
python src\generate_data.py
```

The generated datasets include:

| Dataset                | Records | Test scenarios                                  |
| ---------------------- | ------: | ----------------------------------------------- |
| `orders_batch.parquet` |       4 | Valid, duplicate, malformed                     |
| `orders_batch.avro`    |       4 | Valid, duplicate, malformed                     |
| `stream_events.jsonl`  |       6 | Valid, duplicate, late, invalid, malformed JSON |

The synthetic records are designed to test data-quality and deduplication logic. They are not production customer records.

### Step 4. Test the Cloud Run application locally

```powershell
python -m uvicorn main:app --app-dir src\cloud_run_producer --host 127.0.0.1 --port 8080
```

In a second PowerShell terminal, test the health endpoint:

```powershell
Invoke-RestMethod -Uri "http://127.0.0.1:8080/health" -Method Get
```

The local service can be tested without publishing to a real Pub/Sub topic by using the local configuration supported by the application.

### Step 5. Test the Apache Beam pipeline locally

Run the pipeline in local DirectRunner mode:

```powershell
python src\dataflow_pipeline\pipeline.py --mode local --runner DirectRunner
```

Inspect the local outputs:

```powershell
Get-Content output\valid_stream.jsonl
Get-Content output\error_stream.jsonl
```

The local test validates pipeline logic without requiring a continuously running Dataflow worker.

---

## Part B – Google Cloud Infrastructure

### Step 6. Configure the Google Cloud project

```bash
gcloud config set project bigquery-practice-lab
gcloud config set compute/region us-central1

gcloud config get-value project
gcloud config get-value compute/region
```

Confirm that the authenticated account has the required project permissions.

### Step 7. Provision core GCP resources

```bash
bash scripts/01_setup_gcp.sh
```

This setup covers the core services and resources:

- Cloud Storage bucket.
- Pub/Sub topic and subscription prerequisites.
- BigQuery datasets.
- BigQuery staging, error, and processed tables.
- Required Google Cloud APIs.

The main storage bucket is:

`gs://bigquery-practice-lab-data-lake`

The BigQuery datasets are:

- `raw`
- `processed`
- `reporting`

### Step 8. Configure the Cloud Storage Data Lake and BigLake

```bash
bash scripts/07_datalake_biglake.sh
```

This part configures the data lake and BigLake resources.

The batch files are stored under:

`gs://bigquery-practice-lab-data-lake/batch/`

The BigLake external-table definitions are maintained in:

`sql/06_biglake_tables.sql`

The intended access pattern is:

```text
Parquet / Avro files
        |
        v
Cloud Storage Data Lake
        |
        v
BigLake External Tables
        |
        v
BigQuery queries over lake-resident data
```

The separate warehouse loading path is:

```text
Cloud Storage files
        |
        v
BigQuery load job
        |
        v
raw.orders_batch_staging
        |
        v
SQL transformations
        |
        v
processed.orders
```

### Step 9. Execute batch ingestion

```bash
bash scripts/02_batch_load.sh
```

The batch process:

1. Uploads Parquet and Avro files to GCS.
2. Loads source data into BigQuery staging.
3. Validates order fields and business rules.
4. Identifies duplicate order IDs.
5. Routes invalid records to `raw.error_records`.
6. Executes an idempotent `MERGE` into `processed.orders`.

Expected logical flow:

```text
Parquet + Avro
      |
      v
GCS Data Lake
      |
      +------> BigLake external tables
      |
      +------> BigQuery load
                    |
                    v
            raw.orders_batch_staging
                    |
                    v
             Validation / Dedup
                    |
          +---------+---------+
          |                   |
          v                   v
    error_records       processed.orders
```

### Step 10. Configure Pub/Sub Schema Registry

```bash
bash scripts/08_schema_registry.sh
```

The schema definition is stored in:

`schemas/order_event.avsc`

The schema resource is:

`orders-event-schema`

The schema-bound topic is:

`orders-stream-topic`

The subscription is:

`orders-stream-sub`

The configured message encoding is JSON.

The logical relationship is:

```text
schemas/order_event.avsc
          |
          v
Pub/Sub Schema Registry
          |
          v
orders-event-schema
          |
          v
orders-stream-topic
          |
          v
orders-stream-sub
```

The topic is associated with the registered schema. The Cloud Run producer publishes JSON-encoded events to this topic, and Pub/Sub validates messages against the schema configuration.

### Step 11. Deploy Cloud Run and Dataflow

```bash
bash scripts/03_deploy_streaming.sh
```

The deployment covers:

- Cloud Run service `orders-ingestion-api`.
- Pub/Sub publishing permissions for the producer.
- Dataflow worker IAM configuration.
- Dataflow pipeline `orders-streaming-pipeline`.
- Dataflow staging and temporary storage configuration.

The streaming flow is:

```text
HTTP Client
    |
    v
Cloud Run
orders-ingestion-api
    |
    v
Pub/Sub schema-bound topic
orders-stream-topic
    |
    v
Pub/Sub subscription
orders-stream-sub
    |
    v
Dataflow Apache Beam
    |
    +--------------------+
    |                    |
    v                    v
Valid events        Invalid events
    |                    |
    v                    v
raw.orders_         raw.error_
stream_staging      records
    |
    v
BigQuery MERGE
    |
    v
processed.orders
```

### Step 12. Apply BigQuery transformations

The batch transformation SQL is:

`sql/02_batch_transform_merge.sql`

The streaming transformation SQL is:

`sql/03_streaming_dedup_merge.sql`

These transformations implement:

- Required-field validation.
- Business-rule validation.
- Duplicate removal.
- Standardized field naming.
- Derived order values.
- Idempotent `MERGE` operations.
- Invalid-record routing.

### Step 13. Configure reporting and security

```bash
bash scripts/04_governance_security.sh
```

The security and reporting configuration includes:

- Reporting view `reporting.vw_daily_region_sales`.
- Data Catalog taxonomy `PII_Governance_Taxonomy`.
- Policy tag `pii_customer_email`.
- Column-Level Security on `processed.orders.customer_email`.
- Row-Level Security through `north_region_analyst_policy`.

The RLS filter is:

```sql
region = 'NORTH'
```

The RLS definition is maintained in:

`sql/05_row_level_security.sql`

### Step 14. Configure Dataplex governance

```bash
bash scripts/06_dataplex_governance.sh
```

The Dataplex lake is:

`orders-governance-lake`

The zones are:

- `raw-zone`
- `curated-zone`

The project organizes its data assets into logical raw and curated governance areas.

### Step 15. Configure Data Catalog metadata

```bash
bash scripts/09_data_catalog_metadata.sh
```

The metadata configuration uses:

`config/orders_aspect_values.yaml`

This supports business and technical metadata associated with the platform's data assets.

### Step 16. Run Cloud DLP inspection

```bash
bash scripts/10_cloud_dlp_scan.sh
```

The scanner is implemented in:

`src/dlp_scanner.py`

The current scanner inspects the configured BigQuery table:

`bigquery-practice-lab.processed.orders`

The scanner checks supported sensitive information types, including:

- Email addresses.
- Phone numbers.
- Person names.
- Credit card numbers.
- US Social Security numbers.

**Important:** The current scanner inspects the configured table; the `customer_email` setting is validated by the Bash script but does not restrict the Python inspection to that column alone.

The DLP inspection is a detection operation. It identifies potential sensitive data but does not automatically mask, redact, or delete the original values.

### Step 17. Conserve cloud resources

After completing the evaluation, review and run the cleanup script appropriate to the resources currently deployed:

```bash
bash scripts/05_cleanup.sh
```

The cleanup process is intended to stop or drain active Dataflow compute and reduce unnecessary resource usage.

Before running a full project cleanup script such as `scripts/99_cleanup.sh`, inspect its commands carefully. A full cleanup may delete resources and data that are needed for evaluation evidence.

---

# 7. Data Quality and Error Handling

The platform deliberately generates invalid records to demonstrate data-quality controls.

## 7.1 Batch validation

Batch data is checked for:

- Missing required fields.
- Invalid customer email formats.
- Invalid numeric values.
- Duplicate order identifiers.
- Business-rule violations.

Invalid records are routed to:

`raw.error_records`

The batch error source is identified as:

`BATCH_ELT`

## 7.2 Streaming validation

Streaming events are checked for:

- JSON parsing errors.
- Missing required fields.
- Invalid customer email formats.
- Duplicate event identifiers.
- Late-arriving events.
- Business-rule violations.

Invalid streaming records are routed to:

`raw.error_records`

The streaming error source is identified as:

`STREAMING_ETL`

## 7.3 Deduplication

The platform uses two levels of deduplication:

1. Apache Beam processing for streaming events.
2. BigQuery SQL using `ROW_NUMBER()` and `MERGE` for warehouse-level deduplication.

The objective is to make repeated event delivery or repeated batch loads safe for the curated warehouse.

## 7.4 Late-arriving events

The streaming pipeline uses event-time processing with:

- `TimestampedValue`.
- `FixedWindows(60)`.
- Allowed lateness of 3600 seconds.
- An `is_late_arrival` indicator.

This allows the pipeline to account for events that arrive after their event-time window has started or closed, subject to the configured lateness policy.

---

# 8. Data Governance and Security

## 8.1 Dataplex

Dataplex provides a logical governance structure for the platform.

| Resource                 | Name                     |
| ------------------------ | ------------------------ |
| Lake                     | `orders-governance-lake` |
| Raw zone                 | `raw-zone`               |
| Curated zone             | `curated-zone`           |
| GCS asset                | `orders-gcs-lake`        |
| Raw BigQuery asset       | `orders-bq-raw`          |
| Processed BigQuery asset | `orders-bq-processed`    |
| Reporting BigQuery asset | `orders-bq-reporting`    |

Dataplex helps organize data assets and provides a governance context across storage and warehouse resources.

## 8.2 Column-Level Security (CLS)

The platform uses a Data Catalog taxonomy:

`PII_Governance_Taxonomy`

The policy tag is:

`pii_customer_email`

The tag is attached to:

`processed.orders.customer_email`

This protects the sensitive email column through BigQuery fine-grained access controls.

A user without the required policy-tag permissions cannot access the protected column.

## 8.3 Row-Level Security (RLS)

The platform creates the row access policy:

`north_region_analyst_policy`

Its filter is:

```sql
region = 'NORTH'
```

This restricts the rows visible to the configured analyst principal.

The policy is maintained separately from column-level controls.

## 8.4 DLP service-agent access

The DLP service agent is:

`service-602118101700@dlp-api.iam.gserviceaccount.com`

The platform includes a dedicated row access policy:

`dlp_service_agent_full_access`

with a `TRUE` filter for the DLP service agent.

This allows the DLP inspection service agent to inspect all rows in the configured table while retaining the separate analyst policy.

**Security consideration:** This is an intentional service-principal exception. Review the service-agent permissions and policy whenever changing the DLP workflow. Do not grant the same unrestricted access to ordinary analyst accounts.

## 8.5 Cloud DLP inspection result

A successful inspection was completed against:

`bigquery-practice-lab.processed.orders`

Verified result:

| Metric                 | Result |
| ---------------------- | -----: |
| Job state              | `DONE` |
| Bytes processed        |    883 |
| Estimated bytes        |    883 |
| Job errors             |      0 |
| Email address findings |      7 |
| Person name findings   |      2 |
| Total findings         |      9 |

The scanner completed successfully and reported sensitive information findings.

The DLP job detects potential sensitive information. It does not modify the source table or automatically apply masking.

---

# 9. Metadata and Data Lineage

The platform uses metadata to make data assets understandable, discoverable, and governable.

### Technical metadata

Examples include:

- Table names and column schemas.
- Data types.
- Partitioning and clustering definitions.
- BigLake external-table definitions.
- Pub/Sub schema definitions.
- Policy tags.

### Operational metadata

Examples include:

- `ingestion_mode`.
- `ingested_at`.
- `is_late_arrival`.
- Cloud Run execution logs.
- Dataflow job execution information.
- DLP inspection job status.

### Business metadata

Examples include:

- Order identifiers.
- Region definitions.
- Order tier definitions.
- Daily regional sales metrics.

### Data lineage

BigQuery Data Lineage supports tracing data dependencies between staging tables, curated tables, and reporting views.

The intended warehouse lineage is:

```text
raw.orders_batch_staging
             |
             v
       processed.orders
             |
             v
reporting.vw_daily_region_sales
```

The streaming path contributes to the same curated table:

```text
raw.orders_stream_staging
             |
             v
       processed.orders
             |
             v
reporting.vw_daily_region_sales
```

Cloud Storage and BigLake provide the source data lake layer. Their relationship to BigQuery transformations should be documented using the actual configured external tables and load jobs; do not assume that every GCS-to-BigQuery load automatically appears as a complete end-to-end lineage edge.

---

# 10. Verified Cloud Results

The following results were observed during project validation.

## 10.1 Curated BigQuery table

Table:

`bigquery-practice-lab.processed.orders`

The verified table contained seven unique order IDs:

| Order ID   | Ingestion source |
| ---------- | ---------------- |
| `ORD-1001` | `BATCH_PARQUET`  |
| `ORD-1002` | `BATCH_PARQUET`  |
| `ORD-2001` | `BATCH_AVRO`     |
| `ORD-2002` | `BATCH_AVRO`     |
| `ORD-3001` | `STREAMING`      |
| `ORD-3002` | `STREAMING`      |
| `ORD-3003` | `STREAMING`      |

The table was verified with seven rows and seven distinct order IDs.

## 10.2 Dead-letter records

Table:

`bigquery-practice-lab.raw.error_records`

The previously verified result contained four quarantined records:

| Source          | Records |
| --------------- | ------: |
| `BATCH_ELT`     |       2 |
| `STREAMING_ETL` |       2 |
| Total           |       4 |

## 10.3 Row-Level Security

The configured analyst policy was verified:

```text
north_region_analyst_policy
region = 'NORTH'
```

The analyst query was restricted to NORTH-region records.

## 10.4 Column-Level Security

The `customer_email` column has the `pii_customer_email` policy tag.

A query attempting to access this protected column without the required fine-grained permission returned an access-denied response.

## 10.5 Cloud DLP

Two successful DLP inspection runs processed the configured table and reported:

- 883 bytes processed.
- 7 email address findings.
- 2 person name findings.
- 9 total findings.
- 0 job errors.

These findings are inspection results, not proof that the source values have been masked or removed.

---

# 11. Console Evidence and Screenshots

The `screenshots/` directory is intended to contain evidence collected from the Google Cloud Console and Looker Studio.

| Screenshot                        | Evidence                                                |
| --------------------------------- | ------------------------------------------------------- |
| `order-ingestion-api-metrics.png` | Cloud Run service metrics and HTTP ingestion activity   |
| `order-streaming-pipeline.png`    | Dataflow pipeline graph and execution metrics           |
| `processed-schema.png`            | BigQuery processed table schema and policy tag          |
| `Lineage-Graph.png`               | BigQuery Data Lineage view                              |
| `Data Studio Reporting.png`       | Looker Studio dashboard connected to the reporting view |

Additional recommended evidence for the extended architecture:

| Evidence                     | What it demonstrates                                        |
| ---------------------------- | ----------------------------------------------------------- |
| BigLake table details        | External tables configured over the GCS data lake           |
| GCS bucket objects           | Parquet and Avro source files stored in the batch folder    |
| Pub/Sub schema details       | Registered `orders-event-schema`                            |
| Pub/Sub topic details        | `orders-stream-topic` associated with the registered schema |
| Pub/Sub subscription details | `orders-stream-sub`                                         |
| Dataplex lake and zones      | Lake, raw zone, curated zone, and asset organization        |
| Data Catalog metadata        | Configured metadata and aspects                             |
| DLP job details              | Successful inspection job and findings summary              |

Only include screenshots that have actually been captured. A documented architecture component is not, by itself, evidence of successful deployment.

---

# 12. Requirement and Stretch-Goal Coverage

| Category  | Requirement             | Implementation                                                    |
| --------- | ----------------------- | ----------------------------------------------------------------- |
| Mandatory | Git repository          | Python, SQL, Bash, configuration, schema, and documentation       |
| Mandatory | GCP infrastructure      | Cloud Storage, Pub/Sub, Dataflow, BigQuery, and Dataplex          |
| Mandatory | Batch ingestion         | Parquet and Avro files uploaded to GCS                            |
| Stretch   | Data Lake               | Cloud Storage bucket organized as the raw data lake               |
| Stretch   | BigLake                 | External tables provide query access to lake-resident data        |
| Mandatory | Streaming ingestion     | Cloud Run producer publishes HTTP events to Pub/Sub               |
| Stretch   | Pub/Sub Schema Registry | Registered Avro schema `orders-event-schema`                      |
| Stretch   | Schema-bound topic      | `orders-stream-topic` configured with JSON message encoding       |
| Mandatory | Stream processing       | Apache Beam pipeline executed on Dataflow                         |
| Mandatory | Data validation         | Schema, parsing, required-field, and business-rule checks         |
| Mandatory | Deduplication           | Beam deduplication and BigQuery SQL `MERGE`                       |
| Mandatory | Error handling          | Invalid batch and streaming records routed to `raw.error_records` |
| Stretch   | Late-arriving events    | Event-time windows and allowed lateness                           |
| Mandatory | Medallion architecture  | Raw, processed, and reporting BigQuery layers                     |
| Stretch   | BigQuery optimization   | Partitioning and clustering                                       |
| Stretch   | CLS                     | Data Catalog policy tag on `customer_email`                       |
| Stretch   | RLS                     | Region-based row access policy                                    |
| Mandatory | Data governance         | Dataplex lake, zones, and assets                                  |
| Stretch   | Data Catalog metadata   | Metadata configuration and aspect values                          |
| Stretch   | Data lineage            | BigQuery Data Lineage                                             |
| Stretch   | Cloud DLP               | Sensitive information inspection of the processed table           |
| Stretch   | Monitoring              | Cloud Logging and service/job execution logs                      |
| Stretch   | Reporting               | Looker Studio dashboard using the reporting view                  |

---

# 13. Batch vs. Streaming Comparison

| Dimension         | Batch                                                | Streaming                                          |
| ----------------- | ---------------------------------------------------- | -------------------------------------------------- |
| Input             | Parquet and Avro files                               | HTTP JSON events                                   |
| Source            | Local generated files                                | HTTP client                                        |
| Ingestion         | GCS upload                                           | Cloud Run                                          |
| Data lake         | Cloud Storage                                        | Not the primary streaming transport                |
| Query layer       | BigLake external tables                              | Pub/Sub subscription and Dataflow                  |
| Schema handling   | File formats and BigLake/BigQuery table definitions  | Pub/Sub registered schema and topic validation     |
| Processing        | BigQuery load and SQL ELT                            | Apache Beam ETL                                    |
| Data volume       | Bounded datasets                                     | Continuous event stream                            |
| Execution         | Discrete load jobs                                   | Continuously running pipeline while deployed       |
| Validation        | SQL data-quality rules                               | Pub/Sub schema validation plus Beam business rules |
| Deduplication     | SQL `ROW_NUMBER()` and `MERGE`                       | Beam processing plus BigQuery `MERGE`              |
| Error handling    | `raw.error_records`                                  | `raw.error_records`                                |
| Final destination | `processed.orders`                                   | `processed.orders`                                 |
| Main advantage    | Efficient processing of historical or scheduled data | Low-latency event processing                       |

---

# 14. Purpose of Data Governance

Data governance ensures that data is discoverable, understandable, secure, and traceable throughout its lifecycle.

This project demonstrates governance through several GCP capabilities:

- **Dataplex:** Organizes data assets into a logical lake and zone structure.
- **BigLake:** Provides a governed query interface over data stored in Cloud Storage.
- **Pub/Sub Schema Registry:** Defines the expected structure of streaming events.
- **Data Catalog:** Stores metadata and policy-tag information.
- **BigQuery CLS:** Protects sensitive columns.
- **BigQuery RLS:** Restricts records based on row-level access policies.
- **Cloud DLP:** Inspects data for potential sensitive information.
- **BigQuery Data Lineage:** Helps trace data dependencies and understand downstream impact.
- **Cloud Logging:** Supports operational monitoring and troubleshooting.

The objective is to prevent the data lake and warehouse from becoming unstructured, ungoverned data stores.

---

# 15. Cost and Resource Management

The project uses a combination of serverless and managed services.

| Service       | Cost consideration                                  |
| ------------- | --------------------------------------------------- |
| Cloud Storage | Stored data and operations                          |
| BigLake       | Underlying BigQuery query and storage-related usage |
| BigQuery      | Query processing and storage                        |
| Pub/Sub       | Message volume and retention                        |
| Cloud Run     | Request processing and allocated resources          |
| Dataflow      | Worker compute and job duration                     |
| Dataplex      | Governance and discovery-related usage              |
| Cloud DLP     | Inspection operations and processed data            |
| Cloud Logging | Log ingestion and retention                         |

To reduce unnecessary costs:

1. Use local DirectRunner for pipeline development and basic testing.
2. Avoid repeatedly creating Dataflow jobs when an existing deployment is sufficient.
3. Stop or drain streaming Dataflow jobs after evaluation.
4. Disable recurring Dataplex discovery when it is not required.
5. Remove temporary staging data only after confirming it is no longer needed.
6. Review BigQuery query usage and storage.
7. Inspect full cleanup scripts before executing them.

The cleanup process should preserve the tables, schemas, metadata, screenshots, and other evidence required for the milestone evaluation.

---

# 16. Final Architecture Summary

The completed platform demonstrates how batch and streaming data engineering patterns can coexist within one governed Google Cloud environment.

The **batch pipeline** uses Parquet and Avro files, Cloud Storage as a data lake, BigLake external tables for lake querying, and BigQuery SQL for validation and curation.

The **streaming pipeline** uses Cloud Run to receive HTTP events, Pub/Sub Schema Registry to define an event contract, a schema-bound Pub/Sub topic to validate published messages, and Dataflow to process the subscription stream.

Both pipelines converge into a common BigQuery Medallion architecture. Invalid records are isolated in a dead-letter table, while validated and deduplicated records are stored in the processed warehouse layer.

Finally, Dataplex, Data Catalog, CLS, RLS, DLP, Data Lineage, Cloud Logging, and Looker Studio demonstrate governance, security, observability, and analytics.

**The project demonstrates an end-to-end cloud-native data platform covering ingestion, storage, schema enforcement, processing, quality control, governance, security, and reporting.**
