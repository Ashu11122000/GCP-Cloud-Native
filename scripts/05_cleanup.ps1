$REGION = "us-central1"

$JOB_ID = gcloud dataflow jobs list --region=$REGION --status=active --format="value(id)"
if ($JOB_ID) {
    Write-Host "Draining active Dataflow job: $JOB_ID"
    gcloud dataflow jobs drain $JOB_ID --region=$REGION
} else {
    Write-Host "No active Dataflow jobs found."
}

Write-Host "--- Active Dataflow Jobs ---"
gcloud dataflow jobs list --region=$REGION --status=active

Write-Host "--- Active Compute Engine VMs ---"
gcloud compute instances list
