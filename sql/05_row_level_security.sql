-- ============================================================
-- FILE: 05_row_level_security.sql
-- PROJECT: GCP Cloud-Native Data Platform
--
-- PURPOSE:
-- Implement Row-Level Security (RLS) in BigQuery.
--
-- BUSINESS SCENARIO:
-- A NORTH region analyst should only be able to access
-- orders belonging to the NORTH region.
--
-- SECURITY FLOW:
-- BigQuery processed.orders
--          |
--          v
-- Row Access Policy
--          |
--          v
-- Check user's identity and region access
--          |
--          v
-- Return only authorized records
-- ============================================================


-- ============================================================
-- STEP 1: CREATE NORTH REGION ROW ACCESS POLICY
-- ============================================================

-- IMPORTANT:
-- Replace YOUR_EMAIL@example.com with the actual Google
-- account email of the analyst who should access NORTH data.
--
-- The user must authenticate to BigQuery using this identity.
--
-- This policy allows the specified user to see only records
-- where region = 'NORTH'.

CREATE OR REPLACE ROW ACCESS POLICY north_region_analyst_policy

ON `bigquery-practice-lab.processed.orders`

GRANT TO (
    "user:YOUR_EMAIL@example.com"
)

FILTER USING (
    region = 'NORTH'
);


-- ============================================================
-- STEP 2: VERIFY NORTH REGION DATA
-- ============================================================

-- This query can be used by the NORTH region analyst.
--
-- BigQuery automatically applies the row access policy.
-- The analyst should only receive NORTH region records.

SELECT
    order_id,
    region,
    product_name,
    quantity,
    unit_price,
    total_amount,
    order_timestamp,
    ingestion_mode

FROM `bigquery-practice-lab.processed.orders`

ORDER BY order_timestamp DESC;


-- ============================================================
-- STEP 3: VERIFY REGION-LEVEL DATA DISTRIBUTION
-- ============================================================

-- Use an appropriately privileged administrative account
-- to inspect the distribution of records across regions.
--
-- This helps confirm that the underlying table contains
-- data from multiple regions.

SELECT
    region,
    COUNT(*) AS total_orders,
    ROUND(SUM(total_amount), 2) AS total_revenue

FROM `bigquery-practice-lab.processed.orders`

GROUP BY region

ORDER BY region;


-- ============================================================
-- STEP 4: VERIFY ROW ACCESS POLICY CONFIGURATION
-- ============================================================

-- Inspect the configured row access policies for the dataset.
-- This metadata query should be run in the same BigQuery
-- dataset location as the processed dataset.

SELECT
    policy_name,
    grantee_list,
    filter_predicate

FROM `bigquery-practice-lab.processed.INFORMATION_SCHEMA.ROW_ACCESS_POLICIES`

WHERE policy_name = 'north_region_analyst_policy';


-- ============================================================
-- END OF ROW-LEVEL SECURITY SCRIPT
-- ============================================================