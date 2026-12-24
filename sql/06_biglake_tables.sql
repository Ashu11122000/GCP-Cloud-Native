-- ============================================================
-- FILE: 06_biglake_tables.sql
-- PROJECT: GCP Cloud-Native Data Platform
--
-- PURPOSE:
-- Create BigLake external tables over Parquet and Avro files
-- stored in Google Cloud Storage.
--
-- DATA FLOW:
-- Local Parquet / Avro files
--          |
--          v
-- Google Cloud Storage
--          |
--          v
-- BigLake external tables
--          |
--          v
-- BigQuery SQL queries
--          |
--          v
-- Batch transformation
--
-- IMPORTANT:
-- These are external tables. They reference files in GCS
-- rather than loading another copy into BigQuery.
--
-- PREREQUISITES:
-- 1. The GCS files must already be uploaded.
-- 2. The BigQuery raw dataset must exist.
-- 3. A BigQuery Cloud Resource connection must exist.
-- 4. The connection service account must have permission
--    to read objects from the GCS bucket.
--
-- Replace YOUR_BQ_LOCATION and YOUR_CONNECTION_ID below
-- with the actual connection location and connection ID.
-- ============================================================


-- ============================================================
-- STEP 1: CREATE BIGLAKE EXTERNAL TABLE FOR PARQUET
-- ============================================================

-- This table references Parquet files stored in the GCS bucket.
--
-- BigQuery reads the Parquet data directly from Cloud Storage
-- when this external table is queried.

CREATE OR REPLACE EXTERNAL TABLE
`bigquery-practice-lab.raw.orders_batch_parquet_external`

WITH CONNECTION
`bigquery-practice-lab.YOUR_BQ_LOCATION.YOUR_CONNECTION_ID`

OPTIONS
(
    -- File format stored in Cloud Storage
    format = 'PARQUET',

    -- Location of Parquet files in the GCS bucket.
    -- This assumes files are uploaded to the bucket root.
    uris = [
        'gs://bigquery-practice-lab-data-lake/orders_batch.parquet'
    ],

    -- Provide a description for documentation.
    description = 'BigLake external table referencing batch order data stored in Parquet format in Google Cloud Storage.'
);


-- ============================================================
-- STEP 2: CREATE BIGLAKE EXTERNAL TABLE FOR AVRO
-- ============================================================

-- This table references Avro files stored in the same GCS bucket.
--
-- Avro is a row-oriented serialization format that stores
-- records together with schema information.

CREATE OR REPLACE EXTERNAL TABLE
`bigquery-practice-lab.raw.orders_batch_avro_external`

WITH CONNECTION
`bigquery-practice-lab.YOUR_BQ_LOCATION.YOUR_CONNECTION_ID`

OPTIONS
(
    -- File format stored in Cloud Storage
    format = 'AVRO',

    -- Location of Avro files in the GCS bucket.
    -- This assumes files are uploaded to the bucket root.
    uris = [
        'gs://bigquery-practice-lab-data-lake/orders_batch.avro'
    ],

    -- Provide a description for documentation.
    description = 'BigLake external table referencing batch order data stored in Avro format in Google Cloud Storage.'
);


-- ============================================================
-- STEP 3: VERIFY PARQUET EXTERNAL TABLE
-- ============================================================

-- Read sample records directly from the Parquet files
-- through the BigLake external table.

SELECT *

FROM `bigquery-practice-lab.raw.orders_batch_parquet_external`

LIMIT 100;


-- ============================================================
-- STEP 4: VERIFY AVRO EXTERNAL TABLE
-- ============================================================

-- Read sample records directly from the Avro files
-- through the BigLake external table.

SELECT *

FROM `bigquery-practice-lab.raw.orders_batch_avro_external`

LIMIT 100;


-- ============================================================
-- STEP 5: COMPARE RECORD COUNTS
-- ============================================================

-- Compare the number of records available in both formats.
-- The counts should match if both files contain the same
-- batch dataset.

SELECT
    'PARQUET' AS source_format,
    COUNT(*) AS total_records

FROM `bigquery-practice-lab.raw.orders_batch_parquet_external`

UNION ALL

SELECT
    'AVRO' AS source_format,
    COUNT(*) AS total_records

FROM `bigquery-practice-lab.raw.orders_batch_avro_external`;


-- ============================================================
-- END OF BIGLAKE EXTERNAL TABLE SCRIPT
-- ============================================================