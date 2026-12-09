$PROJECT_ID = "bigquery-practice-lab"
$REGION = "us-central1"
$BUCKET_NAME = "$PROJECT_ID-data-lake"
$TOPIC_ID = "orders-stream-topic"
$SUB_ID = "orders-stream-sub"

gcloud config set project $PROJECT_ID

# Enable required GCP services
gcloud services enable `
  storage.googleapis.com `
  pubsub.googleapis.com `
  dataflow.googleapis.com `
  bigquery.googleapis.com `
  dataplex.googleapis.com `
  datacatalog.googleapis.com `
  datalineage.googleapis.com `
  run.googleapis.com `
  cloudbuild.googleapis.com `
  logging.googleapis.com

# Create Cloud Storage bucket
gcloud storage buckets create "gs://$BUCKET_NAME" --location=$REGION --uniform-bucket-level-access

# Create Pub/Sub topic and pull subscription
gcloud pubsub topics create $TOPIC_ID
gcloud pubsub subscriptions create $SUB_ID --topic=$TOPIC_ID

# Create BigQuery Medallion datasets (raw, processed, reporting)
bq --location=$REGION mk --dataset "${PROJECT_ID}:raw"
bq --location=$REGION mk --dataset "${PROJECT_ID}:processed"
bq --location=$REGION mk --dataset "${PROJECT_ID}:reporting"

# Create BigQuery staging, error, and curated tables
Get-Content sql/01_ddl_tables.sql -Raw | bq query --use_legacy_sql=false
