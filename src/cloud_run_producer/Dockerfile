
FROM python:3.11-slim

WORKDIR /app

# Copy dependencies from the project root
COPY requirements.txt .

# Install Python dependencies
RUN pip install --no-cache-dir -r requirements.txt

# Copy the Cloud Run application
COPY src/cloud_run_producer/main.py .

# Cloud Run listens on port 8080
EXPOSE 8080

# Start the FastAPI application
CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8080"]
