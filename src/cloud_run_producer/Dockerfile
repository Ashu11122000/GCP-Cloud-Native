
# Use a lightweight Python 3.11 image as the base image.
FROM python:3.11-slim

# Set the working directory inside the Docker container.
WORKDIR /app

# Copy the project's dependency file into the container.
COPY requirements.txt .

# Upgrade pip and install all project dependencies.
RUN pip install --no-cache-dir --upgrade pip && \
    pip install --no-cache-dir -r requirements.txt

# Copy the Cloud Run FastAPI application into the container.
COPY src/cloud_run_producer/main.py .

# Document that the application listens on port 8080.
EXPOSE 8080

# Start the FastAPI application using Uvicorn.
# Cloud Run expects the application to listen on the port provided.
CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8080"]
