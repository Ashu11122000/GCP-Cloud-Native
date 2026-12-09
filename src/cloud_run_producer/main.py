import json
import logging
import os
from fastapi import FastAPI, Request, Response
from google.cloud import pubsub_v1

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s %(levelname)s [cloud-run-producer] %(message)s",
)
logger = logging.getLogger("cloud-run-producer")

PROJECT_ID = os.getenv("GCP_PROJECT_ID", "bigquery-practice-lab")
TOPIC_ID = os.getenv("PUBSUB_TOPIC_ID", "orders-stream-topic")
ENABLE_PUBSUB = os.getenv("ENABLE_PUBSUB", "false").lower() == "true"

app = FastAPI(title="Order Ingestion Producer", version="1.0.0")

publisher = pubsub_v1.PublisherClient() if ENABLE_PUBSUB else None
topic_path = publisher.topic_path(PROJECT_ID, TOPIC_ID) if publisher else None


@app.get("/health")
def health():
    return {
        "status": "ok",
        "project": PROJECT_ID,
        "topic": TOPIC_ID,
        "pubsub_enabled": ENABLE_PUBSUB,
    }


@app.post("/ingest")
async def ingest_order(request: Request):
    raw_body = await request.body()
    raw_text = raw_body.decode("utf-8", errors="replace").strip()

    # Emit a warning log if payload is malformed JSON, while still forwarding
    # raw payloads downstream so Dataflow exercises its dead-letter queue (DLQ).
    try:
        parsed = json.loads(raw_text)
        if not isinstance(parsed, dict):
            logger.warning("Non-object JSON payload received: %s", raw_text[:200])
    except json.JSONDecodeError:
        logger.warning("Malformed JSON payload received: %s", raw_text[:200])

    if publisher and topic_path:
        future = publisher.publish(topic_path, data=raw_text.encode("utf-8"))
        message_id = future.result(timeout=10)
        logger.info("Published message_id=%s bytes=%d", message_id, len(raw_text))
        return {"status": "published", "message_id": message_id}

    logger.info("[LOCAL DRY-RUN] Accepted payload: %s", raw_text)
    return Response(
        content=json.dumps({"status": "local_dry_run", "received": raw_text}),
        media_type="application/json",
    )
