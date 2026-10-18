#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

if [ ! -f .env ] && [ -f .env.example ]; then
  cp .env.example .env
  echo "Created .env from .env.example"
fi

PYTHON="${UVICORN_PYTHON:-python3}"
if ! command -v "$PYTHON" >/dev/null 2>&1; then
  echo "uvicorn python not found: $PYTHON" >&2
  exit 1
fi

if command -v uvicorn >/dev/null 2>&1; then
  exec uvicorn app.main:app \
    --host "${UVICORN_HOST:-127.0.0.1}" \
    --port "${UVICORN_PORT:-8080}" \
    ${UVICORN_RELOAD:+--reload} \
    --log-level info
fi

exec "$PYTHON" -m uvicorn app.main:app \
  --host "${UVICORN_HOST:-127.0.0.1}" \
  --port "${UVICORN_PORT:-8080}" \
  ${UVICORN_RELOAD:+--reload} \
  --log-level info
