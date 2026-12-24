
-- ================================================================
-- FILE: 02_batch_validation_and_transformation.sql
--
-- PURPOSE:
--   1. Validate batch records loaded into BigQuery raw staging.
--   2. Send invalid records to raw.error_records.
--   3. Remove duplicate records.
--   4. Transform valid records into the standardized schema.
--   5. MERGE the results into processed.orders.
--
-- DATA FLOW:
--
-- Local Parquet / Avro
--          |
--          v
-- Google Cloud Storage (Data Lake - Raw Zone)
--          |
--          v
-- BigLake External Tables
--          |
--          v
-- BigQuery raw.orders_batch_staging
--          |
--          v
-- This SQL script
--          |
--          +------> raw.error_records
--          |
--          v
-- BigQuery processed.orders
--          |
--          v
-- DLP / Policy Tags / RLS / Reporting
--
-- IMPORTANT:
--   This SQL assumes the BigLake ingestion/load process has already
--   populated raw.orders_batch_staging.
--
--   This script does not upload files, create BigLake tables,
--   configure Pub/Sub Schema Registry, or launch Dataflow.
-- ================================================================


-- ================================================================
-- STEP 0: CREATE A TEMPORARY VALIDATION VIEW
--
-- PURPOSE:
--   Parse timestamps once and calculate validation conditions.
--   This makes the error-routing and transformation logic consistent.
--
-- NOTE:
--   The source staging table uses the original camelCase fields.
-- ================================================================

CREATE TEMP TABLE batch_validation AS

SELECT
    t.*,

    -- Normalize order ID.
    NULLIF(TRIM(orderId), '') AS normalized_order_id,

    -- Normalize email.
    LOWER(TRIM(custEmail)) AS normalized_email,

    -- Normalize region.
    UPPER(TRIM(region)) AS normalized_region,

    -- Normalize product name.
    TRIM(productName) AS normalized_product_name,

    -- Safely parse the source timestamp.
    -- Invalid timestamps return NULL instead of stopping the query.
    SAFE.PARSE_TIMESTAMP(
        '%Y-%m-%dT%H:%M:%E*S%Ez',
        orderTs
    ) AS parsed_order_timestamp,

    -- Calculate total amount using the original source values.
    ROUND(quantity * unitPrice, 2) AS calculated_total_amount,

    -- Identify validation errors.
    CASE
        WHEN orderId IS NULL OR TRIM(orderId) = ''
            THEN 'Missing orderId'

        WHEN custEmail IS NULL
             OR NOT REGEXP_CONTAINS(
                 TRIM(custEmail),
                 r'^[^@\s]+@[^@\s]+\.[^@\s]+$'
             )
            THEN CONCAT(
                'Invalid email: ',
                COALESCE(custEmail, 'NULL')
            )

        WHEN region IS NULL OR TRIM(region) = ''
            THEN 'Missing region'

        WHEN productName IS NULL OR TRIM(productName) = ''
            THEN 'Missing productName'

        WHEN quantity IS NULL OR quantity <= 0
            THEN 'Invalid quantity'

        WHEN unitPrice IS NULL OR unitPrice <= 0
            THEN 'Invalid unitPrice'

        WHEN SAFE.PARSE_TIMESTAMP(
            '%Y-%m-%dT%H:%M:%E*S%Ez',
            orderTs
        ) IS NULL
            THEN CONCAT(
                'Invalid timestamp: ',
                COALESCE(orderTs, 'NULL')
            )

        ELSE NULL
    END AS validation_error

FROM `bigquery-practice-lab.raw.orders_batch_staging` AS t;


-- ================================================================
-- STEP 1: ROUTE INVALID BATCH RECORDS TO THE ERROR TABLE
--
-- PURPOSE:
--   Store rejected records for troubleshooting and data-quality
--   monitoring instead of silently discarding them.
--
-- DESTINATION:
--   bigquery-practice-lab.raw.error_records
--
-- DLP:
--   The raw payload can contain customer email addresses.
--   Access to this error table should therefore be restricted.
--   DLP inspection is handled separately by dlp_scanner.py.
-- ================================================================

INSERT INTO `bigquery-practice-lab.raw.error_records` (
    error_id,
    pipeline_stage,
    error_reason,
    raw_payload,
    failed_at
)

SELECT
    GENERATE_UUID() AS error_id,

    'BATCH_ELT' AS pipeline_stage,

    validation_error AS error_reason,

    -- Preserve the original row for troubleshooting.
    TO_JSON_STRING(t) AS raw_payload,

    CURRENT_TIMESTAMP() AS failed_at

FROM batch_validation AS t

WHERE validation_error IS NOT NULL;


-- ================================================================
-- STEP 2: DEDUPLICATE VALID BATCH RECORDS
--
-- PURPOSE:
--   Multiple records may have the same orderId.
--   Keep the latest valid record for each orderId.
--
-- IMPORTANT:
--   This deduplication is performed within this batch execution.
--   The MERGE in the next step prevents duplicate order IDs from
--   being inserted into the curated table.
-- ================================================================

CREATE TEMP TABLE deduplicated_batch AS

SELECT
    normalized_order_id AS order_id,

    normalized_email AS customer_email,

    normalized_region AS region,

    normalized_product_name AS product_name,

    quantity,

    unitPrice AS unit_price,

    calculated_total_amount AS total_amount,

    -- Apply the business rule for order tiers.
    CASE
        WHEN calculated_total_amount >= 100.0
            THEN 'HIGH'
        ELSE 'STANDARD'
    END AS order_tier,

    parsed_order_timestamp AS order_timestamp,

    DATE(parsed_order_timestamp) AS order_date,

    -- Preserve the source format in the ingestion mode.
    -- Example: BATCH_PARQUET or BATCH_AVRO.
    CONCAT(
        'BATCH_',
        UPPER(TRIM(sourceFormat))
    ) AS ingestion_mode,

    FALSE AS is_late_arrival,

    CURRENT_TIMESTAMP() AS ingested_at

FROM batch_validation

WHERE validation_error IS NULL

QUALIFY ROW_NUMBER() OVER (
    PARTITION BY normalized_order_id
    ORDER BY parsed_order_timestamp DESC, sourceFormat DESC
) = 1;


-- ================================================================
-- STEP 3: IDEMPOTENT MERGE INTO PROCESSED ORDERS
--
-- PURPOSE:
--   Insert new valid orders and update existing orders.
--
-- DESTINATION:
--   bigquery-practice-lab.processed.orders
--
-- WHY MERGE?
--   Running this SQL multiple times should not insert another row
--   for an order ID that already exists.
--
-- IMPORTANT:
--   This uses order_id as the business key.
--   It assumes one order_id represents one logical order across
--   batch and streaming sources.
-- ================================================================

MERGE `bigquery-practice-lab.processed.orders` AS target

USING deduplicated_batch AS source

ON target.order_id = source.order_id

-- Update existing records when the incoming batch record is newer.
WHEN MATCHED
     AND source.order_timestamp >= target.order_timestamp
THEN UPDATE SET

    target.customer_email = source.customer_email,

    target.region = source.region,

    target.product_name = source.product_name,

    target.quantity = source.quantity,

    target.unit_price = source.unit_price,

    target.total_amount = source.total_amount,

    target.order_tier = source.order_tier,

    target.order_timestamp = source.order_timestamp,

    target.order_date = source.order_date,

    target.ingestion_mode = source.ingestion_mode,

    target.is_late_arrival = source.is_late_arrival,

    target.ingested_at = source.ingested_at


-- Insert records that do not already exist.
WHEN NOT MATCHED THEN

INSERT (
    order_id,
    customer_email,
    region,
    product_name,
    quantity,
    unit_price,
    total_amount,
    order_tier,
    order_timestamp,
    order_date,
    ingestion_mode,
    is_late_arrival,
    ingested_at
)

VALUES (
    source.order_id,
    source.customer_email,
    source.region,
    source.product_name,
    source.quantity,
    source.unit_price,
    source.total_amount,
    source.order_tier,
    source.order_timestamp,
    source.order_date,
    source.ingestion_mode,
    source.is_late_arrival,
    source.ingested_at
);


-- ================================================================
-- STEP 4: BATCH PROCESSING SUMMARY
--
-- PURPOSE:
--   Display the number of valid and invalid records in this run.
--
-- NOTE:
--   This summary is based on the current staging table contents.
--   It does not count only newly inserted or updated target rows.
-- ================================================================

SELECT
    COUNT(*) AS total_batch_records,

    COUNTIF(validation_error IS NULL) AS valid_batch_records,

    COUNTIF(validation_error IS NOT NULL) AS invalid_batch_records,

    COUNT(DISTINCT IF(
        validation_error IS NULL,
        normalized_order_id,
        NULL
    )) AS distinct_valid_order_ids

FROM batch_validation;


-- ================================================================
-- STEP 5: VERIFY CURATED BATCH DATA
--
-- PURPOSE:
--   Check the records stored in the processed table.
--   This is useful before running reporting and DLP inspection.
-- ================================================================

SELECT
    order_id,
    customer_email,
    region,
    product_name,
    quantity,
    unit_price,
    total_amount,
    order_tier,
    order_timestamp,
    order_date,
    ingestion_mode,
    is_late_arrival,
    ingested_at

FROM `bigquery-practice-lab.processed.orders`

WHERE ingestion_mode IN ('BATCH_PARQUET', 'BATCH_AVRO')

ORDER BY ingested_at DESC;
