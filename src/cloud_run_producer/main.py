
# ============================================================
# GCP CLOUD-NATIVE DATA PLATFORM
# FILE: src/cloud_run/main.py
#
# PURPOSE:
# Implement the HTTP-based order ingestion API using FastAPI.
#
# RESPONSIBILITY:
# 1. Receive order events through HTTP POST requests.
# 2. Accept requests from a local producer or external client.
# 3. Publish original JSON payloads to Google Cloud Pub/Sub.
# 4. Return the Pub/Sub message ID after successful publishing.
# 5. Provide a health endpoint for Cloud Run monitoring.
#
# EXECUTION MODES:
#
# LOCAL DRY-RUN:
#   HTTP Client
#       |
#       v
#   FastAPI
#       |
#       v
#   Log received payload
#       |
#       v
#   HTTP response
#
# CLOUD MODE:
#   HTTP Client
#       |
#       v
#   Cloud Run / FastAPI
#       |
#       v
#   Pub/Sub Publisher
#       |
#       v
#   Schema-bound Pub/Sub Topic
#       |
#       v
#   Pub/Sub Subscription
#       |
#       v
#   Apache Beam / Dataflow
#
# IMPORTANT:
# - This application does not perform complete business validation.
# - Dataflow performs downstream business validation and transformation.
# - Pub/Sub Schema Registry validates message structure during publishing.
# - Schema-invalid messages are rejected before reaching Dataflow.
# - Local dry-run mode can accept malformed JSON for local Beam testing.
# - This application does not upload batch files to Cloud Storage.
# ============================================================


# ============================================================
# 1. IMPORT REQUIRED LIBRARIES
# ============================================================

# asyncio is a Python library that allows program to handle multiple tasks concurrently without waiting for each task to finish before starting another.  
import asyncio

# json is used to inspect incoming JSON messages.
import json

# logging records application activity and failures.
import logging

# os reads application configuration from environment variables.
import os

# FastAPI provides the HTTP application framework.
from fastapi import FastAPI, Request, HTTPException

# InvalidArgument identifies invalid requests rejected by Google APIs.
from google.api_core.exceptions import InvalidArgument

# Google Cloud Pub/Sub provides the message publisher client.
from google.cloud import pubsub_v1


# ============================================================
# 2. CONFIGURE APPLICATION LOGGING
# ============================================================
# %(asctime)s - Date and time log
# %(levelname)s - logging security level
# [cloud-run-producer] - Custom application Identifier
# %(message)s - Actual log message
logging.basicConfig(
    level=logging.INFO,
    format=(
        "%(asctime)s %(levelname)s "
        "[cloud-run-producer] %(message)s"
    ),
)

# Create an application-specific logger.
logger = logging.getLogger("cloud-run-producer")


# ============================================================
# 3. READ ENVIRONMENT VARIABLES
# ============================================================

# GCP project containing the Pub/Sub topic.
PROJECT_ID = os.getenv(
    "GCP_PROJECT_ID",
    "bigquery-practice-lab",
)

# Pub/Sub topic that receives streaming order events.
TOPIC_ID = os.getenv(
    "PUBSUB_TOPIC_ID",
    "orders-stream-topic",
)

# Publishing remains disabled unless explicitly enabled.
ENABLE_PUBSUB = (
    os.getenv(
        "ENABLE_PUBSUB",
        "false",
    ).strip().lower() == "true"
)

# Maximum time to wait for Pub/Sub publishing confirmation.
PUBLISH_TIMEOUT_SECONDS = int(
    os.getenv(
        "PUBSUB_PUBLISH_TIMEOUT_SECONDS",
        "10",
    )
)

# Maximum size of an HTTP event payload.
# This protects the API from unexpectedly large requests.
MAX_PAYLOAD_BYTES = int(
    os.getenv(
        "MAX_PAYLOAD_BYTES",
        str(1 * 1024 * 1024),
    )
)


# ============================================================
# 4. INITIALIZE FASTAPI APPLICATION
# ============================================================

app = FastAPI(
    title="Order Ingestion Producer",
    description=(
        "Receives order events through HTTP and "
        "publishes them to Google Cloud Pub/Sub."
    ),
    version="2.0.0",
)


# ============================================================
# 5. INITIALIZE PUB/SUB PUBLISHER
# ============================================================

# Publisher remains None in local dry-run mode.
publisher = None

# Stores the complete Pub/Sub topic resource path.
topic_path = None

if ENABLE_PUBSUB:

    # Check that required configuration is available.
    if not PROJECT_ID or not TOPIC_ID:
        raise RuntimeError(
            "GCP_PROJECT_ID and PUBSUB_TOPIC_ID must be configured."
        )

    # Create the Google Cloud Pub/Sub publisher client.
    #
    # Authentication uses Application Default Credentials.
    # On Cloud Run, the service account attached to the
    # service provides these credentials automatically.
    publisher = pubsub_v1.PublisherClient()

    # Build the complete Pub/Sub topic resource path.
    #
    # Example:
    # projects/bigquery-practice-lab/topics/orders-stream-topic
    topic_path = publisher.topic_path(
        PROJECT_ID,
        TOPIC_ID,
    )

    # Log the configured publishing destination.
    logger.info(
        "Pub/Sub publishing enabled. Topic: %s",
        topic_path,
    )

else:

    # Log that the API is running without cloud publishing.
    logger.info(
        "Pub/Sub publishing disabled. Local dry-run mode active."
    )


# ============================================================
# 6. DEFINE THE HEALTH CHECK ENDPOINT
# ============================================================

@app.get("/health")
def health():

    # Return the current application health and configuration.
    return {
        "status": "ok",
        "application": "order-ingestion-api",
        "project": PROJECT_ID,
        "topic": TOPIC_ID,
        "pubsub_enabled": ENABLE_PUBSUB,
        "publishing_mode": (
            "cloud"
            if ENABLE_PUBSUB
            else "local_dry_run"
        ),
    }


# ============================================================
# 7. DEFINE THE ORDER INGESTION ENDPOINT
# ============================================================

@app.post("/ingest")
async def ingest_order(request: Request):

    # --------------------------------------------------------
    # 7A. READ THE HTTP REQUEST BODY
    # --------------------------------------------------------

    # Read the complete incoming request body as bytes.
    raw_body = await request.body()

    # Reject an empty request.
    if not raw_body.strip():
        raise HTTPException(
            status_code=400,
            detail="Request body cannot be empty.",
        )

    # Protect the application from excessively large requests.
    if len(raw_body) > MAX_PAYLOAD_BYTES:
        raise HTTPException(
            status_code=413,
            detail="Request payload exceeds the allowed size.",
        )

    # --------------------------------------------------------
    # 7B. DECODE THE REQUEST BODY
    # --------------------------------------------------------

    try:

        # Decode the HTTP body using UTF-8.
        # Strict decoding prevents silently changing message content.
        raw_text = raw_body.decode("utf-8").strip()

    except UnicodeDecodeError as exc:

        # Log invalid character encoding.
        logger.warning(
            "Request rejected because its body is not valid UTF-8."
        )

        # Return a client error.
        raise HTTPException(
            status_code=400,
            detail="Request body must use UTF-8 encoding.",
        ) from exc

    # --------------------------------------------------------
    # 7C. INSPECT THE JSON PAYLOAD
    # --------------------------------------------------------

    try:

        # Parse the incoming JSON message.
        parsed_payload = json.loads(raw_text)

        # Order events are expected to be JSON objects.
        # isinstance() is a built-in Python function used to check whether a value belongs to a particular data type (class).
        if not isinstance(parsed_payload, dict):

            # Log the unexpected JSON structure.
            logger.warning(
                "JSON payload is not an object. Type: %s",
                type(parsed_payload).__name__,
            )

    except json.JSONDecodeError:

        # Log malformed JSON.
        #
        # LOCAL MODE:
        # The malformed payload is accepted for local testing.
        #
        # CLOUD MODE:
        # A schema-bound Pub/Sub topic will reject malformed JSON.
        # It cannot be delivered to Dataflow through that topic.
        logger.warning(
            "Malformed JSON received: %s",
            raw_text[:200],
        )

    # --------------------------------------------------------
    # 7D. CLOUD MODE: PUBLISH TO PUB/SUB
    # --------------------------------------------------------

    if publisher is not None and topic_path is not None:

        try:

            # Publish the original message without changing its content.
            #
            # The Pub/Sub topic's attached schema validates the
            # message structure during publishing.
            #
            # Dataflow receives only messages accepted by Pub/Sub.
            publish_future = publisher.publish(
                topic_path,
                data=raw_text.encode("utf-8"),
            )

            # Wait for Pub/Sub confirmation without blocking
            # FastAPI's asynchronous event loop.
            message_id = await asyncio.to_thread(
                publish_future.result,
                timeout=PUBLISH_TIMEOUT_SECONDS,
            )

            # Log successful publication.
            logger.info(
                "Pub/Sub publication successful. "
                "message_id=%s payload_bytes=%d",
                message_id,
                len(raw_body),
            )

            # Return the successful publishing response.
            return {
                "status": "published",
                "message_id": message_id,
                "project": PROJECT_ID,
                "topic": TOPIC_ID,
            }

        except InvalidArgument as exc:

            # Pub/Sub can reject a message that does not satisfy
            # the topic's schema or other request requirements.
            logger.warning(
                "Pub/Sub rejected the message: %s",
                str(exc),
            )

            # Return a client error because the message must be corrected.
            raise HTTPException(
                status_code=422,
                detail=(
                    "Pub/Sub rejected the message. "
                    "Check JSON structure and the registered topic schema."
                ),
            ) from exc

        except Exception as exc:

            # Log unexpected publishing failures.
            logger.exception(
                "Unable to publish the event to Pub/Sub."
            )

            # Return a service-unavailable response.
            # The producer can retry using an appropriate retry policy.
            raise HTTPException(
                status_code=503,
                detail="Unable to publish the event to Pub/Sub.",
            ) from exc

    # --------------------------------------------------------
    # 7E. LOCAL MODE: DRY-RUN
    # --------------------------------------------------------

    # No Google Cloud service is called in this mode.
    # The payload is only logged and returned to the caller.
    logger.info(
        "[LOCAL DRY-RUN] Received payload: %s",
        raw_text[:200],
    )

    # Return a local acknowledgement.
    return {
        "status": "local_dry_run",
        "message": "Payload received. Nothing was published to Pub/Sub.",
        "received": raw_text,
    }


# ============================================================
# 8. CLOSE PUB/SUB CLIENT DURING APPLICATION SHUTDOWN
# ============================================================

@app.on_event("shutdown")
def shutdown_event():

    # Close the publisher only when it was initialized.
    if publisher is not None:

        # Release publisher resources.
        publisher.stop()

        # Log client shutdown.
        logger.info(
            "Pub/Sub publisher stopped."
        )


# ============================================================
# 9. PYTHON ENTRY POINT
# ============================================================

# Cloud Run normally starts the application through Uvicorn
# using the configured container command.
#
# This entry point is primarily for local development.
if __name__ == "__main__":

    # Import the Uvicorn ASGI server.
    import uvicorn

    # Start the FastAPI application.
    uvicorn.run(
        "main:app",
        host="0.0.0.0",
        port=int(
            os.getenv("PORT", "8080")
        ),
        reload=False,
    )
