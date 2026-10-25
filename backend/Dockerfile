# Build from this directory (the compose file here does exactly that):
#
#   docker build -t kontaa-backend .
#
# Configuration is environment-only — no `.env` is baked into the image. See
# `deploy.env.example` for every variable the stack reads.

FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1

WORKDIR /srv/backend

# A dedicated account. The API only ever writes inside /data.
RUN groupadd --system --gid 10001 kontaa \
    && useradd --system --uid 10001 --gid kontaa --no-create-home \
        --shell /usr/sbin/nologin kontaa

COPY requirements.txt ./
RUN pip install --no-cache-dir -r requirements.txt

COPY app ./app

# /data holds the legacy JSON licence registry; /releases holds published app
# builds served by /api/v1/app/*. Both are volumes, owned by the runtime user so
# a fresh named volume is writable without a chown step.
RUN mkdir -p /data /releases \
    && chown -R kontaa:kontaa /srv/backend /data /releases

USER kontaa

EXPOSE 8000

# /health answers without touching MySQL, so a database hiccup is reported by
# the sync endpoints (503) instead of Docker restarting a healthy API.
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s --retries=3 \
    CMD python -c "import sys,urllib.request; sys.exit(0 if urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=4).status == 200 else 1)"

CMD ["python", "-m", "uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--proxy-headers"]
