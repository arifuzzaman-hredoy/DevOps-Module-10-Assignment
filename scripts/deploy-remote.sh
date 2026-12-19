#!/usr/bin/env bash
# =============================================================================
# Runs ON the EC2 host (invoked by the GitHub Actions `deploy` job over SSH).
# Pulls the exact immutable images referenced by /opt/shipfast/.env, recreates
# the stack, and records release metadata from the running image labels.
# It NEVER builds images and NEVER prints .env contents.
# =============================================================================
set -euo pipefail

APP_DIR="${APP_DIR:-/opt/shipfast}"
cd "$APP_DIR"

if [[ ! -f .env ]]; then
  echo "ERROR: $APP_DIR/.env is missing (the CD workflow must write it first)." >&2
  exit 1
fi

set -a
# shellcheck disable=SC1091
source ./.env
set +a

if [[ -z "${IMAGE_TAG:-}" || -z "${BACKEND_IMAGE:-}" || -z "${FRONTEND_IMAGE:-}" ]]; then
  echo "ERROR: IMAGE_TAG, BACKEND_IMAGE and FRONTEND_IMAGE must be set in .env" >&2
  exit 1
fi

case "$IMAGE_TAG" in
  latest|"")
    echo "ERROR: refusing to deploy mutable/empty tag '$IMAGE_TAG' - an immutable sha-* tag is required." >&2
    exit 1
    ;;
esac

echo "Deploying immutable tag: ${IMAGE_TAG}"
echo "  backend  -> ${BACKEND_IMAGE}:${IMAGE_TAG}"
echo "  frontend -> ${FRONTEND_IMAGE}:${IMAGE_TAG}"

# Pull only pre-built public images from Docker Hub. No build happens on EC2.
docker compose pull backend frontend

# Recreate changed containers and remove containers for services no longer in the compose file.
docker compose up -d --remove-orphans

# Record which immutable tag + git revision is live (derived from OCI image labels).
backend_cid="$(docker compose ps -a -q backend | head -n 1 || true)"
git_revision="unknown"
if [[ -n "$backend_cid" ]]; then
  git_revision="$(docker inspect --format '{{index .Config.Labels "org.opencontainers.image.revision"}}' "$backend_cid" 2>/dev/null || echo unknown)"
fi
cat > "$APP_DIR/release.json" <<EOF
{
  "image_tag": "${IMAGE_TAG}",
  "git_revision": "${git_revision}",
  "deployed_at": "$(date -u +%Y-%m-%dT%H:%M:%SZ)",
  "github_run_id": "${DEPLOY_RUN_ID:-manual}",
  "deployed_by": "${DEPLOY_ACTOR:-unknown}"
}
EOF
chmod 644 "$APP_DIR/release.json"
echo "Release metadata written to ${APP_DIR}/release.json (tag=${IMAGE_TAG})"
