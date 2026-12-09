$PROJECT_ID = "bigquery-practice-lab"
$REGION = "us-central1"

# Create Gold reporting view and run analytical verification queries
Get-Content sql/04_reporting_views.sql -Raw | bq query --use_legacy_sql=false

# Create Data Catalog Taxonomy and Policy Tag for Column-Level Security (CLS)
$TAXONOMY_NAME = gcloud data-catalog taxonomies create `
  --location=$REGION `
  --display-name="PII_Governance_Taxonomy" `
  --description="Policy tags for sensitive customer PII columns" `
  --activated-policy-types="FINE_GRAINED_ACCESS_CONTROL" `
  --format="value(name)"

$POLICY_TAG_NAME = gcloud data-catalog taxonomies policy-tags create `
  --taxonomy=$TAXONOMY_NAME `
  --display-name="pii_customer_email" `
  --description="Restricts access to customer email addresses" `
  --format="value(name)"

Write-Host "Created Policy Tag: $POLICY_TAG_NAME"
Write-Host "Next: Attach this Policy Tag to processed.orders.customer_email in BigQuery Studio and run sql/05_row_level_security.sql."
