# Python's built-in JSON module stands for JavaScript Object Notation. 
# It is a format used to exchange data between applications.
import json

# Logging means recording information about what an application is doing
import logging

# This reads the GCP project ID from an environment because configuration can change between local development and cloud deploment without changing the Python code.
import os

# FastAPI - Creeates the API application
# Request - Provides access to incoming HTTP request information and data
# Response - Allows to construct an HTTP response
from fastapi import FastAPI, Request, Response

# Imports Google's Python client library for Pub/Sub.
# A client library is a collection of ready-made functions that allows your Python application to communicate with an external service.
# Instead of manually creating all the network requests required to publish a Pub/Sub message, we can use Google's library.
from google.cloud import pubsub_v1

# This configures how application records logs.
# logging.basicConfig() - Configures the basic logging system,
logging.basicConfig(
    
    # level-logging.INFO - Sets the minimum logging to INFO.
    # DEBUG - Detailed information for debugging
    # INFO - Normal application activity
    # WARNING - Something unusual happened
    # ERROR - An operation failed
    # CRITICAL - A serious failure occured
    level=logging.INFO,
    
    # %(asctime)s -> Date and Time
    # %(levelname)s -> Logging Level
    # [cloud-run-producer] -> Application name written as fixed text
    # %(message)s -> Actual log message
    format="%(asctime)s %(levelname)s [cloud-run-producer] %(message)s",
)

# This creates a logger object with the name cloud-run-producer which is used to generate log messages from application.
logger = logging.getLogger("cloud-run-producer")

# This reads the environment variable. If the variable is not configured, it uses: bigquery-practice-lab.
PROJECT_ID = os.getenv("GCP_PROJECT_ID", "bigquery-practice-lab")

# It reads the Pub/Sub topic name from the environment. If it is not configured, it uses: orders-stream-topic.
# This is the topic where order messages will be published.
TOPIC_ID = os.getenv("PUBSUB_TOPIC_ID", "orders-stream-topic")

# This line decides whether application should publish messaged to Pub/Sub.
# Reads the environment variable and converts the text into lowercase.
ENABLE_PUBSUB = os.getenv("ENABLE_PUBSUB", "false").lower() == "true"

# This creates our FastAPI application.
# API named: Order Ingestion Producer.
# An application object is the main object that represents API application and use it to define endpoints and configure API behavior.
app = FastAPI(title="Order Ingestion Producer", version="1.0.0")

# This line creates a Pub/Sub publisher client only when Pub/Sub is enabled.
# A publisher is an application or component that sends messages to a Pub/Sub topic.
# PublisherClient() creates a Google Cloud Pub/Sub publisher client. 
# This client provides methods for publishing messages to Pub/Sub.
publisher = pubsub_v1.PublisherClient() if ENABLE_PUBSUB else None
topic_path = publisher.topic_path(PROJECT_ID, TOPIC_ID) if publisher else None

# "/health" - GET HTTP Method - Checks whether the application is running.
# A decorator is a Python feature that modifies or registers a function's behavior.
# This endpoint confirms that the API endpoint responds. 
# It does not prove that Pub/Sub publishing or Dataflow processing is working correctly.
@app.get("/health")
def health():
    
    # This function returns a Python dictionary.
    # FastAPI automatically converts this dictionary into a JSON HTTP response.
    # It helps verify that Cloud Run application is responding.
    # It also gives us information about the current configuration.
    return {
        "status": "ok",
        "project": PROJECT_ID,
        "topic": TOPIC_ID,
        "pubsub_enabled": ENABLE_PUBSUB,
    }

# This creates a POST endpoint named "/ingest"
@app.post("/ingest")
# async def defines an asynchronous function.
# request is the parameter containing the incoming HTTP request and Request is the FastAPI request type.
# It allows the function to access the incoming request body and other request information.
async def ingest_order(request: Request):
    # A request body is the actual data send by the client to the API.
    # await tells Python to wait for the asynchronous operation to finish and return its result.
    # body() - It returns the raw request body as bytes.
    raw_body = await request.body()
    
    # This converts the incoming bytes into readable text.
    raw_text = raw_body.decode("utf-8", errors="replace").strip()

    # Emit a warning log if payload is malformed JSON, while still forwarding
    # raw payloads downstream so Dataflow exercises its dead-letter queue (DLQ).
    try:
        # This converts JSON text into a Python object.
        parsed = json.loads(raw_text)
        
        # isinstance is a Python built-in function that checkes whether a value belongs to a particular data type.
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
