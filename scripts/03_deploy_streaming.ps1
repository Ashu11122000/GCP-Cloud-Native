$PROJECT_ID = "bigquery-practice-lab"
$REGION = "us-central1"
$BUCKET_NAME = "$PROJECT_ID-data-lake"
$SUB_PATH = "projects/$PROJECT_ID/subscriptions/orders-stream-sub"

# Regenerate fresh streaming timestamps (ensures only ORD-3003 is flagged late)
python src/generate_data.py

# Deploy FastAPI producer to Cloud Run with Pub/Sub enabled
gcloud run deploy orders-ingestion-api `
  --source src/cloud_run_producer `
  --region $REGION `
  --allow-unauthenticated `
  --set-env-vars "GCP_PROJECT_ID=$PROJECT_ID,PUBSUB_TOPIC_ID=orders-stream-topic,ENABLE_PUBSUB=true"

$CLOUD_RUN_URL = gcloud run services describe orders-ingestion-api --region$REGION --format="value(status.url)"
Write-Host "Cloud Run Producer URL: $CLOUD_RUN_URL"

# Launch Dataflow streaming pipeline (capped at 1 e2-medium worker to conserve credits)
python src/dataflow_pipeline/pipeline.py `
  --mode=cloud `
  --runner DataflowRunner `
  --project=$PROJECT_ID `
  --region=$REGION `
  --temp_location="gs://$BUCKET_NAME/dataflow/temp" `
  --staging_location="gs://$BUCKET_NAME/dataflow/staging" `
  --input_subscription=$SUB_PATH `
  --output_table="${PROJECT_ID}:raw.orders_stream_staging" `
  --error_table="${PROJECT_ID}:raw.error_records" `
  --job_name="orders-streaming-pipeline" `
  --machine_type=e2-medium `
  --max_num_workers=1 `
  --disk_size_gb=30

Write-Host "Waiting 210 seconds for Dataflow worker provisioning..."
Start-Sleep -Seconds 210

# Send live normal, duplicate, late-arriving, and malformed payloads through Cloud Run
python src/send_test_events.py $CLOUD_RUN_URL

Write-Host "Waiting 60 seconds for streaming inserts and window firing..."
Start-Sleep -Seconds 60

# Merge deduplicated streaming records into processed.orders
Get-Content sql/03_streaming_dedup_merge.sql -Raw | bq query --use_legacy_sql=false
