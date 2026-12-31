
# ============================================================
# FILE: src/cloud_run_producer/Dockerfile
# PROJECT: GCP Cloud-Native Data Platform
#
# PURPOSE:
# Build a Docker image for the FastAPI Cloud Run ingestion API.
#
# IMPORTANT:
# Docker build context must be the project root because
# main.py and requirements-cloud-run.txt are located there.
# ============================================================


# ============================================================
# 1. BASE PYTHON IMAGE
# ============================================================

# Use a lightweight Python 3.11 image.
FROM python:3.11-slim


# ============================================================
# 2. PYTHON ENVIRONMENT CONFIGURATION
# ============================================================

# Prevent Python from creating unnecessary .pyc files.
ENV PYTHONDONTWRITEBYTECODE=1

# Ensure Python logs are immediately displayed in container logs.
ENV PYTHONUNBUFFERED=1

# Set the working directory inside the container.
WORKDIR /app


# ============================================================
# 3. INSTALL CLOUD RUN DEPENDENCIES
# ============================================================

# Copy the Cloud Run-specific dependency file from the project root.
COPY requirements-cloud-run.txt ./requirements.txt

# Upgrade pip and install required Cloud Run packages.
RUN pip install --no-cache-dir --upgrade pip && \
    pip install --no-cache-dir -r requirements.txt


# ============================================================
# 4. COPY FASTAPI APPLICATION
# ============================================================

# Copy main.py from the project root into the container.
# Docker build context must be the project root.
COPY main.py ./main.py


# ============================================================
# 5. CONFIGURE APPLICATION PORT
# ============================================================

# Document that the application listens on port 8080.
EXPOSE 8080


# ============================================================
# 6. START FASTAPI APPLICATION
# ============================================================

# Start the Uvicorn server.
# Use Cloud Run's PORT environment variable when available.
# Default to port 8080 for local Docker execution.
CMD ["sh", "-c", "exec uvicorn main:app --host 0.0.0.0 --port ${PORT:-8080}"]
