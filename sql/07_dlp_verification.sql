-- ============================================================
-- FILE: 07_dlp_verification.sql
-- PROJECT: GCP Cloud-Native Data Platform
--
-- PURPOSE:
-- Perform SQL-based verification of potentially sensitive
-- information in BigQuery tables.
--
-- DLP ARCHITECTURE:
-- BigQuery tables
--       |
--       v
-- dlp_scanner.py
--       |
--       v
-- Google Cloud DLP API
--       |
--       v
-- Inspection job and findings
--       |
--       v
-- Review findings and apply appropriate protection
--
-- IMPORTANT:
-- This SQL file performs supplementary data checks.
-- It does NOT create or execute a Google Cloud DLP inspection.
--
-- The actual DLP inspection is performed by dlp_scanner.py.
-- ============================================================


-- ============================================================
-- STEP 1: IDENTIFY COLUMNS IN THE PROCESSED ORDERS TABLE
-- ============================================================

-- Inspect the BigQuery table schema to identify columns
-- that may contain sensitive information.
--
-- For example:
-- customer_email may contain personal information.

SELECT
    table_name,
    column_name,
    data_type

FROM `bigquery-practice-lab.processed.INFORMATION_SCHEMA.COLUMNS`

WHERE table_name = 'orders'

ORDER BY ordinal_position;


-- ============================================================
-- STEP 2: CHECK CUSTOMER EMAIL DATA
-- ============================================================

-- Count records containing customer email values.
--
-- This query does not display actual email addresses.
-- It only provides aggregate counts.

SELECT

    COUNT(*) AS total_order_records,

    COUNTIF(customer_email IS NOT NULL)
        AS records_with_customer_email,

    COUNTIF(
        customer_email IS NULL
        OR TRIM(customer_email) = ''
    ) AS records_without_customer_email

FROM `bigquery-practice-lab.processed.orders`;


-- ============================================================
-- STEP 3: IDENTIFY EMAIL-LIKE VALUES
-- ============================================================

-- Use a regular expression to identify values that look
-- like email addresses.
--
-- This is a basic SQL check, not a replacement for DLP.
-- DLP supports a wider range of sensitive information types.

SELECT

    COUNT(*) AS total_records,

    COUNTIF(
        REGEXP_CONTAINS(
            customer_email,
            r'^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$'
        )
    ) AS email_like_records

FROM `bigquery-practice-lab.processed.orders`;


-- ============================================================
-- STEP 4: CHECK ERROR PAYLOADS FOR EMAIL-LIKE VALUES
-- ============================================================

-- Error payloads may contain original customer information.
--
-- Check whether error records contain strings that resemble
-- email addresses without displaying the actual payload.

SELECT

    pipeline_stage,

    COUNT(*) AS total_error_records,

    COUNTIF(
        REGEXP_CONTAINS(
            raw_payload,
            r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}'
        )
    ) AS error_records_with_email_like_values

FROM `bigquery-practice-lab.raw.error_records`

GROUP BY pipeline_stage

ORDER BY total_error_records DESC;


-- ============================================================
-- STEP 5: VERIFY REPORTING VIEW DOES NOT EXPOSE EMAIL
-- ============================================================

-- The Gold reporting view should exclude customer_email.
--
-- Check the view schema through INFORMATION_SCHEMA.

SELECT

    table_name,
    column_name,
    data_type

FROM `bigquery-practice-lab.reporting.INFORMATION_SCHEMA.COLUMNS`

WHERE table_name = 'vw_daily_region_sales'

ORDER BY ordinal_position;


-- ============================================================
-- STEP 6: VERIFY REPORTING VIEW RECORDS
-- ============================================================

-- Confirm that the reporting view can be queried and returns
-- aggregate sales information without displaying customer
-- email addresses.

SELECT *

FROM `bigquery-practice-lab.reporting.vw_daily_region_sales`

ORDER BY order_date DESC

LIMIT 100;


-- ============================================================
-- STEP 7: FINAL PII VERIFICATION SUMMARY
-- ============================================================

-- Produce an aggregate summary of customer email presence
-- and error payloads containing email-like values.

SELECT

    (
        SELECT COUNTIF(customer_email IS NOT NULL)
        FROM `bigquery-practice-lab.processed.orders`
    ) AS orders_with_customer_email,

    (
        SELECT COUNTIF(
            REGEXP_CONTAINS(
                raw_payload,
                r'[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}'
            )
        )
        FROM `bigquery-practice-lab.raw.error_records`
    ) AS error_records_with_email_like_values;


-- ============================================================
-- END OF DLP VERIFICATION SCRIPT
-- ============================================================