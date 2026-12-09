-- Gold Reporting View (excludes PII customer_email for safe BI consumption)
CREATE OR REPLACE VIEW `bigquery-practice-lab.reporting.vw_daily_region_sales` AS
SELECT
  order_date,
  region,
  ingestion_mode,
  order_tier,
  COUNT(DISTINCT order_id) AS total_orders,
  SUM(quantity) AS total_units_sold,
  ROUND(SUM(total_amount), 2) AS total_revenue,
  COUNTIF(is_late_arrival) AS late_arriving_orders
FROM `bigquery-practice-lab.processed.orders`
GROUP BY
  order_date,
  region,
  ingestion_mode,
  order_tier;

-- Analytical Verification Query 1: Daily Revenue & Order Breakdown
SELECT *
FROM `bigquery-practice-lab.reporting.vw_daily_region_sales`
ORDER BY order_date DESC, total_revenue DESC;

-- Analytical Verification Query 2: Dead-Letter Error Summary by Stage
SELECT
  pipeline_stage,
  error_reason,
  COUNT(*) AS failed_count
FROM `bigquery-practice-lab.raw.error_records`
GROUP BY pipeline_stage, error_reason
ORDER BY failed_count DESC;
