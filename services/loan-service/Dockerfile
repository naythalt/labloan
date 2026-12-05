FROM python:3.12-slim

WORKDIR /app

COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

COPY app.py .
COPY static ./static

# Jalan sebagai user biasa (bukan root). Folder /data disiapkan dulu
# supaya volume baru otomatis dimiliki user ini.
RUN useradd --uid 10001 --no-create-home appuser \
    && mkdir -p /data && chown appuser:appuser /data
USER appuser

# Data SQLite disimpan di volume agar tidak hilang saat container diganti
ENV DB_PATH=/data/loans.db \
    ITEM_SERVICE_URL=http://item-service:8081 \
    PYTHONUNBUFFERED=1
VOLUME ["/data"]

EXPOSE 8080

# Docker menandai container "healthy"/"unhealthy" (terlihat di `docker ps`)
HEALTHCHECK --interval=30s --timeout=3s --start-period=10s --retries=3 \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://localhost:8080/health', timeout=2)"

CMD ["gunicorn", "--bind", "0.0.0.0:8080", "--workers", "2", "app:app"]
