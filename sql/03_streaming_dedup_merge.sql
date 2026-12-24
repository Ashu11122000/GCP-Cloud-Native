-- ============================================================
-- FILE: 03_streaming_dedup_merge.sql
-- PROJECT: GCP Cloud-Native Data Platform
--
-- PURPOSE:
-- Validate streaming records received from Dataflow in the
-- BigQuery raw streaming staging table.
--
-- Processing flow:
-- Pub/Sub
--    |
-- Dataflow / Apache Beam
--    |
-- raw.orders_stream_staging
--    |
-- Validation and error handling
--    |
-- Deduplication
--    |
-- MERGE
--    |
-- processed.orders
--
-- IMPORTANT:
-- This SQL script does not consume Pub/Sub messages or launch
-- Dataflow. It processes records after Dataflow writes them
-- into BigQuery.
-- ============================================================


-- ============================================================
-- STEP 1: VALIDATE STREAMING STAGING RECORDS
-- ============================================================

-- Create a temporary table containing normalized streaming
-- records and their validation results.

CREATE TEMP TABLE streaming_validation AS

SELECT
    -- Original order identifier
    order_id,

    -- Customer information
    customer_email,

    -- Product and location information
    region,
    product_name,

    -- Order quantities and prices
    quantity,
    unit_price,
    total_amount,

    -- Business classification
    order_tier,

    -- Event timestamp and partition date
    order_timestamp,
    order_date,

    -- Source and ingestion information
    ingestion_mode,
    is_late_arrival,
    ingested_at,

    -- Identify records that fail business validation.
    CASE
        WHEN order_id IS NULL OR TRIM(order_id) = ''
            THEN 'Missing order_id'

        WHEN customer_email IS NULL
             OR NOT REGEXP_CONTAINS(
                 customer_email,
                 r'^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$'
             )
            THEN 'Invalid customer email'

        WHEN region IS NULL OR TRIM(region) = ''
            THEN 'Missing region'

        WHEN product_name IS NULL OR TRIM(product_name) = ''
            THEN 'Missing product name'

        WHEN quantity IS NULL OR quantity <= 0
            THEN 'Invalid quantity'

        WHEN unit_price IS NULL OR unit_price <= 0
            THEN 'Invalid unit price'

        WHEN total_amount IS NULL OR total_amount <= 0
            THEN 'Invalid total amount'

        WHEN order_timestamp IS NULL
            THEN 'Missing order timestamp'

        WHEN order_date IS NULL
            THEN 'Missing order date'

        WHEN ingested_at IS NULL
            THEN 'Missing ingestion timestamp'

        WHEN ingestion_mode IS NULL OR TRIM(ingestion_mode) = ''
            THEN 'Missing ingestion mode'

        ELSE NULL
    END AS validation_error

FROM `bigquery-practice-lab.raw.orders_stream_staging`;


-- ============================================================
-- STEP 2: CAPTURE INVALID STREAMING RECORDS
-- ============================================================

-- Store invalid records in the centralized error table.
-- This allows us to investigate data quality problems later.

INSERT INTO `bigquery-practice-lab.raw.error_records`
(
    error_id,
    pipeline_stage,
    error_reason,
    raw_payload,
    failed_at
)

SELECT
    -- Generate a unique identifier for this error record.
    GENERATE_UUID() AS error_id,

    -- Identify the processing stage.
    'STREAMING_SQL_VALIDATION' AS pipeline_stage,

    -- Store the reason why the record failed validation.
    validation_error AS error_reason,

    -- Preserve the available record information for investigation.
    TO_JSON_STRING(
        STRUCT(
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
    ) AS raw_payload,

    -- Record when the SQL validation failed.
    CURRENT_TIMESTAMP() AS failed_at

FROM streaming_validation

WHERE validation_error IS NOT NULL;


-- ============================================================
-- STEP 3: DEDUPLICATE VALID STREAMING RECORDS
-- ============================================================

-- Keep only valid records.
--
-- ROW_NUMBER() assigns a sequence number to records having
-- the same order_id.
--
-- The newest ingested record gets row_number = 1.
--
-- This removes duplicate order IDs from the current staging
-- table before merging them into the processed table.

CREATE TEMP TABLE deduplicated_streaming AS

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

FROM streaming_validation

WHERE validation_error IS NULL

QUALIFY ROW_NUMBER() OVER
(
    PARTITION BY order_id
    ORDER BY
        ingested_at DESC,
        order_timestamp DESC
) = 1;


-- ============================================================
-- STEP 4: MERGE STREAMING RECORDS INTO PROCESSED ORDERS
-- ============================================================

-- MERGE performs both UPDATE and INSERT operations.
--
-- If the order_id already exists:
--     Update it only when the incoming record is newer.
--
-- If the order_id does not exist:
--     Insert it as a new processed order.
--
-- This supports idempotent processing of repeated staging
-- records, provided the same order data and timestamps are used.

MERGE `bigquery-practice-lab.processed.orders` AS target

USING deduplicated_streaming AS source

ON target.order_id = source.order_id


-- ------------------------------------------------------------
-- CASE 1: ORDER ALREADY EXISTS
-- ------------------------------------------------------------

WHEN MATCHED
     AND (
         target.ingested_at IS NULL
         OR source.ingested_at > target.ingested_at
     )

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


-- ------------------------------------------------------------
-- CASE 2: ORDER DOES NOT EXIST
-- ------------------------------------------------------------

WHEN NOT MATCHED THEN

INSERT
(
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

VALUES
(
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


-- ============================================================
-- STEP 5: STREAMING PROCESSING SUMMARY
-- ============================================================

-- Display the number of records processed and rejected
-- by the SQL validation step.

SELECT
    COUNT(*) AS total_staging_records,

    COUNTIF(validation_error IS NULL)
        AS valid_staging_records,

    COUNTIF(validation_error IS NOT NULL)
        AS invalid_staging_records

FROM streaming_validation;


-- ============================================================
-- STEP 6: VERIFY PROCESSED STREAMING ORDERS
-- ============================================================

-- Display the latest streaming orders stored in the
-- curated processed table.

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
    ingestion_mode,
    is_late_arrival,
    ingested_at

FROM `bigquery-practice-lab.processed.orders`

WHERE ingestion_mode = 'STREAMING'

ORDER BY ingested_at DESC

LIMIT 100;


-- ============================================================
-- END OF STREAMING TRANSFORMATION SCRIPT
-- ============================================================