#!/usr/bin/env bash
# =============================================================================
# Local convenience script: build the production Dockerfiles for this machine
# and start the whole three-tier stack with the build override.
#
#   cp .env.example .env   # then edit IMAGE_TAG, BACKEND_IMAGE, FRONTEND_IMAGE, POSTGRES_PASSWORD
#   ./scripts/local-up.sh
# =============================================================================
set -euo pipefail

cd "$(dirname "$0")/.."

if [[ ! -f .env ]]; then
  echo "ERROR: .env not found. Copy .env.example to .env and fill in the values." >&2
  exit 1
fi

set -a
# shellcheck disable=SC1091
source ./.env
set +a

if [[ "${IMAGE_TAG:-}" == "latest" || -z "${IMAGE_TAG:-}" ]]; then
  echo "ERROR: set IMAGE_TAG in .env to an immutable/non-latest value (e.g. local-dev)." >&2
  exit 1
fi

echo "Building backend and frontend images tagged ${BACKEND_IMAGE}:${IMAGE_TAG} / ${FRONTEND_IMAGE}:${IMAGE_TAG} ..."
docker compose -f docker-compose.yml -f docker-compose.build.yml build

echo "Starting the stack ..."
docker compose -f docker-compose.yml -f docker-compose.build.yml up -d --remove-orphans
docker compose ps
