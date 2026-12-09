-- Row-Level Security (RLS): Restrict regional view to NORTH region records
-- Note: Replace <YOUR_GCP_EMAIL> with your active Google Cloud user email before running
CREATE OR REPLACE ROW ACCESS POLICY north_region_analyst_policy
ON `bigquery-practice-lab.processed.orders`
GRANT TO ("user:<YOUR_GCP_EMAIL>")
FILTER USING (region = 'NORTH');
