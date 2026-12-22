
#!/bin/bash

# ==========================================
# 1. GCP PROJECT CONFIGURATION
# ==========================================

PROJECT_ID="bigquery-practice-lab"
REGION="us-central1"

echo "Starting GCP project setup..."

# Set the active GCP project
gcloud config set project "$PROJECT_ID"

# Set the default region
gcloud config set compute/region "$REGION"

# ==========================================
# 2. ENABLE REQUIRED GCP APIS
# ==========================================

echo "Enabling required GCP APIs..."

gcloud services enable \
    storage.googleapis.com \
    bigquery.googleapis.com \
    pubsub.googleapis.com \
    dataflow.googleapis.com \
    run.googleapis.com \
    artifactregistry.googleapis.com \
    cloudbuild.googleapis.com \
    dataplex.googleapis.com \
    logging.googleapis.com \
    iam.googleapis.com

# ==========================================
# 3. VERIFY CONFIGURATION
# ==========================================

echo "Checking active GCP project..."

gcloud config get-value project

echo "Checking configured region..."

gcloud config get-value compute/region

echo "GCP setup completed!"
