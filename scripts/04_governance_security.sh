
#!/bin/bash

set -e

# ==========================================
# 1. GCP CONFIGURATION
# ==========================================

PROJECT_ID="bigquery-practice-lab"
REGION="us-central1"

DATASET_NAME="processed"
TABLE_NAME="orders"

echo "Starting governance and security setup..."

gcloud config set project "$PROJECT_ID"

# ==========================================
# 2. REQUIRED SERVICE ACCOUNTS
# ==========================================

# Set these environment variables before running.
# Do not assume these are your actual service accounts.

if [ -z "$CLOUD_RUN_SA" ]; then
    echo "ERROR: Set CLOUD_RUN_SA to your Cloud Run service account email."
    exit 1
fi

if [ -z "$DATAFLOW_SA" ]; then
    echo "ERROR: Set DATAFLOW_SA to your Dataflow worker service account email."
    exit 1
fi

if [ -z "$RLS_USER_EMAIL" ]; then
    echo "ERROR: Set RLS_USER_EMAIL to the user's email for row-level access."
    exit 1
fi

# ==========================================
# 3. CLOUD RUN IAM PERMISSION
# ==========================================

echo "Granting Pub/Sub publishing permission to Cloud Run..."

gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:$CLOUD_RUN_SA" \
    --role="roles/pubsub.publisher" \
    --quiet

# ==========================================
# 4. DATAFLOW IAM PERMISSIONS
# ==========================================

echo "Granting Dataflow worker permissions..."

gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/dataflow.worker" \
    --quiet

gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/pubsub.subscriber" \
    --quiet

gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/bigquery.dataEditor" \
    --quiet

gcloud projects add-iam-policy-binding "$PROJECT_ID" \
    --member="serviceAccount:$DATAFLOW_SA" \
    --role="roles/storage.objectAdmin" \
    --quiet

# ==========================================
# 5. CHECK BIGQUERY TABLE
# ==========================================

echo "Checking processed orders table..."

bq --project_id="$PROJECT_ID" \
    --location="$REGION" \
    show "$PROJECT_ID:$DATASET_NAME.$TABLE_NAME"

# ==========================================
# 6. CREATE ROW-LEVEL SECURITY POLICY
# ==========================================

echo "Creating BigQuery row-level security policy..."

bq query \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    --use_legacy_sql=false \
    "
    CREATE ROW ACCESS POLICY IF NOT EXISTS region_access_policy
    ON \`$PROJECT_ID.$DATASET_NAME.$TABLE_NAME\`
    GRANT TO ('user:$RLS_USER_EMAIL')
    FILTER USING (region = 'West');
    "

echo "Row-level security policy created."

# ==========================================
# 7. VERIFY ROW-LEVEL SECURITY POLICY
# ==========================================

echo "Checking row-level security policy..."

bq query \
    --project_id="$PROJECT_ID" \
    --location="$REGION" \
    --use_legacy_sql=false \
    "
    SELECT
        policy_name,
        grantee_list,
        filter_predicate
    FROM
        \`$PROJECT_ID.$DATASET_NAME.INFORMATION_SCHEMA.ROW_ACCESS_POLICIES\`
    WHERE
        table_name = '$TABLE_NAME';
    "

echo "=========================================="
echo "GOVERNANCE AND SECURITY SETUP COMPLETED"
echo "=========================================="
