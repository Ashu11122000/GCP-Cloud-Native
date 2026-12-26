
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

# Copy the Cloud Run-specific dependency file.
COPY requirements-cloud-run.txt ./requirements.txt

# Upgrade pip and install only the required Cloud Run packages.
RUN pip install --no-cache-dir --upgrade pip && \
    pip install --no-cache-dir -r requirements.txt


# ============================================================
# 4. COPY FASTAPI APPLICATION
# ============================================================

# Copy the Cloud Run application into the container.
COPY src/cloud_run_producer/main.py ./main.py


# ============================================================
# 5. CONFIGURE APPLICATION PORT
# ============================================================

# Document that the application listens on port 8080.
EXPOSE 8080


# ============================================================
# 6. START FASTAPI APPLICATION
# ============================================================

# Start Uvicorn and use the PORT environment variable
# provided by Cloud Run, defaulting to 8080 locally.
CMD ["sh", "-c", "exec uvicorn main:app --host 0.0.0.0 --port ${PORT:-8080}"]
