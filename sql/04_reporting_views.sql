-- ============================================================
-- FILE: 04_reporting_views.sql
-- PROJECT: GCP Cloud-Native Data Platform
--
-- PURPOSE:
-- Create Gold-layer reporting views in BigQuery.
--
-- DATA FLOW:
-- raw batch + raw streaming
--          |
--          v
-- processed.orders
--          |
--          v
-- reporting views
--          |
--          v
-- Looker Studio / BI dashboards
--
-- SECURITY:
-- Customer email and other direct PII fields are excluded
-- from the reporting views.
--
-- IMPORTANT:
-- A view does not create a physical copy of the data.
-- It stores a SQL query that reads the underlying table.
-- ============================================================


-- ============================================================
-- STEP 1: CREATE GOLD DAILY REGION SALES VIEW
-- ============================================================

-- This view provides daily sales metrics grouped by:
--   1. Order date
--   2. Region
--   3. Ingestion mode (BATCH or STREAMING)
--   4. Order tier (HIGH or STANDARD)
--
-- It excludes customer_email to reduce unnecessary exposure
-- of personally identifiable information (PII).

CREATE OR REPLACE VIEW
`bigquery-practice-lab.reporting.vw_daily_region_sales`

OPTIONS
(
    description = 'Gold reporting view containing daily order, sales, revenue, and late-arrival metrics by region, ingestion mode, and order tier. Excludes customer PII.'
)

AS

SELECT

    -- Calendar date of the order
    order_date,

    -- Sales region
    region,

    -- Identifies the source of ingestion:
    -- BATCH_PARQUET, BATCH_AVRO, or STREAMING
    ingestion_mode,

    -- Business classification of the order
    order_tier,

    -- Number of unique orders
    COUNT(DISTINCT order_id) AS total_orders,

    -- Total number of product units sold
    SUM(quantity) AS total_units_sold,

    -- Total sales revenue
    ROUND(SUM(total_amount), 2) AS total_revenue,

    -- Number of records marked as late arrivals
    COUNTIF(is_late_arrival IS TRUE) AS late_arriving_orders,

    -- Number of orders received through batch ingestion
    COUNTIF(STARTS_WITH(ingestion_mode, 'BATCH_'))
        AS batch_orders,

    -- Number of orders received through streaming ingestion
    COUNTIF(ingestion_mode = 'STREAMING')
        AS streaming_orders,

    -- Latest time a record in this reporting group was ingested
    MAX(ingested_at) AS latest_ingestion_timestamp

FROM `bigquery-practice-lab.processed.orders`

-- Aggregate records at the required reporting grain.
GROUP BY
    order_date,
    region,
    ingestion_mode,
    order_tier;


-- ============================================================
-- STEP 2: CREATE GOLD ERROR MONITORING VIEW
-- ============================================================

-- This view summarizes failed records captured by the batch
-- and streaming validation processes.
--
-- It helps data engineers identify:
--   - Which pipeline stage is producing errors.
--   - Which validation rules fail most frequently.
--   - When errors are being recorded.
--
-- Raw payloads are deliberately excluded because they may
-- contain sensitive customer information.

CREATE OR REPLACE VIEW
`bigquery-practice-lab.reporting.vw_data_quality_errors`

OPTIONS
(
    description = 'Gold monitoring view summarizing data quality errors by processing stage and error reason. Excludes raw payloads.'
)

AS

SELECT

    -- Processing stage where the record failed
    pipeline_stage,

    -- Reason for the failure
    error_reason,

    -- Total number of failed records
    COUNT(*) AS failed_count,

    -- First time this type of error was recorded
    MIN(failed_at) AS first_failure_timestamp,

    -- Most recent time this type of error was recorded
    MAX(failed_at) AS latest_failure_timestamp

FROM `bigquery-practice-lab.raw.error_records`

GROUP BY
    pipeline_stage,
    error_reason;


-- ============================================================
-- STEP 3: ANALYTICAL VERIFICATION QUERY
-- DAILY REVENUE AND ORDER BREAKDOWN
-- ============================================================

-- Verify that the Gold reporting view returns the expected
-- daily sales information.

SELECT *

FROM `bigquery-practice-lab.reporting.vw_daily_region_sales`

ORDER BY
    order_date DESC,
    total_revenue DESC;


-- ============================================================
-- STEP 4: ANALYTICAL VERIFICATION QUERY
-- DATA QUALITY ERROR SUMMARY
-- ============================================================

-- Identify the most common data quality failures.

SELECT *

FROM `bigquery-practice-lab.reporting.vw_data_quality_errors`

ORDER BY
    failed_count DESC,
    latest_failure_timestamp DESC;


-- ============================================================
-- STEP 5: ANALYTICAL VERIFICATION QUERY
-- BATCH VS STREAMING REVENUE
-- ============================================================

-- Compare revenue and order volumes between batch and
-- streaming ingestion sources.

SELECT

    ingestion_mode,

    COUNT(DISTINCT order_id) AS total_orders,

    SUM(quantity) AS total_units_sold,

    ROUND(SUM(total_amount), 2) AS total_revenue

FROM `bigquery-practice-lab.processed.orders`

GROUP BY ingestion_mode

ORDER BY total_revenue DESC;


-- ============================================================
-- STEP 6: ANALYTICAL VERIFICATION QUERY
-- LATE-ARRIVING ORDER MONITORING
-- ============================================================

-- Monitor late-arriving orders by date and region.

SELECT

    order_date,

    region,

    COUNT(DISTINCT order_id) AS total_orders,

    COUNTIF(is_late_arrival IS TRUE) AS late_arriving_orders,

    ROUND(
        SAFE_DIVIDE(
            COUNTIF(is_late_arrival IS TRUE),
            COUNT(DISTINCT order_id)
        ) * 100,
        2
    ) AS late_arrival_percentage

FROM `bigquery-practice-lab.processed.orders`

GROUP BY
    order_date,
    region

ORDER BY
    order_date DESC,
    late_arriving_orders DESC;


-- ============================================================
-- STEP 7: FINAL GOLD TABLE VERIFICATION
-- ============================================================

-- Check the number of records available in the curated
-- processed table and the two Gold reporting views.

SELECT

    (
        SELECT COUNT(*)
        FROM `bigquery-practice-lab.processed.orders`
    ) AS processed_order_count,

    (
        SELECT COUNT(*)
        FROM `bigquery-practice-lab.reporting.vw_daily_region_sales`
    ) AS daily_sales_view_count,

    (
        SELECT COUNT(*)
        FROM `bigquery-practice-lab.reporting.vw_data_quality_errors`
    ) AS error_monitoring_view_count;


-- ============================================================
-- END OF GOLD REPORTING SQL SCRIPT
-- ============================================================