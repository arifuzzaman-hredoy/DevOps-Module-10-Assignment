#!/usr/bin/env bash
# =============================================================================
# Post-deployment gate - runs ON the EC2 host after `docker compose up -d`.
# Waits until all three containers report `healthy` AND the public HTTP
# entrypoint answers 200 for /healthz (Nginx), /ready (backend + DB) and / (SPA).
# Prints diagnostics and exits non-zero on crash-loop, unhealthy container or
# timeout, so the GitHub Actions deploy job fails visibly.
# =============================================================================
set -euo pipefail

APP_DIR="${APP_DIR:-/opt/shipfast}"
cd "$APP_DIR"

set -a
# shellcheck disable=SC1091
source ./.env
set +a

PORT="${HTTP_PORT:-80}"
TIMEOUT="${HEALTH_TIMEOUT:-150}"
DEADLINE=$(( $(date +%s) + TIMEOUT ))

diagnostics() {
  echo "----- docker compose ps -----" >&2
  docker compose ps -a >&2 || true
  echo "----- backend logs (tail 40) -----" >&2
  docker compose logs --no-color --tail 40 backend >&2 || true
  echo "----- frontend logs (tail 15) -----" >&2
  docker compose logs --no-color --tail 15 frontend >&2 || true
}

container_info() {
  # Output: <state>|<restart_count>|<health>
  local cid
  cid="$(docker compose ps -a -q "$1" 2>/dev/null | head -n 1 || true)"
  if [[ -z "$cid" ]]; then
    echo "missing|0|none"
    return
  fi
  docker inspect --format '{{.State.Status}}|{{.RestartCount}}|{{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}}' "$cid" 2>/dev/null || echo "unknown|0|none"
}

echo "Waiting up to ${TIMEOUT}s for db, backend and frontend to become healthy..."

while true; do
  db_info="$(container_info db)"
  be_info="$(container_info backend)"
  fe_info="$(container_info frontend)"

  db_state="${db_info%%|*}"; db_rest="${db_info#*|}"; db_rest="${db_rest%%|*}"; db_health="${db_info##*|}"
  be_state="${be_info%%|*}"; be_rest="${be_info#*|}"; be_rest="${be_rest%%|*}"; be_health="${be_info##*|}"
  fe_state="${fe_info%%|*}"; fe_rest="${fe_info#*|}"; fe_rest="${fe_rest%%|*}"; fe_health="${fe_info##*|}"

  summary="db=${db_health}(restarts=${db_rest}) backend=${be_health}(state=${be_state},restarts=${be_rest}) frontend=${fe_health}(restarts=${fe_rest})"

  # Fail fast on crash loops (e.g. a broken backend that panics at startup) or unhealthy probes.
  if [[ "$db_health" == "unhealthy" || "$be_health" == "unhealthy" || "$fe_health" == "unhealthy" ]] \
     || (( db_rest >= 3 || be_rest >= 3 || fe_rest >= 3 )); then
    echo "FAIL: unhealthy or crash-looping container detected: ${summary}" >&2
    diagnostics
    exit 1
  fi

  if [[ "$db_health" == "healthy" && "$be_health" == "healthy" && "$fe_health" == "healthy" ]]; then
    code_healthz="$(curl -sS -o /dev/null -w '%{http_code}' --max-time 5 "http://127.0.0.1:${PORT}/healthz" || true)"
    code_ready="$(curl -sS -o /dev/null -w '%{http_code}' --max-time 5 "http://127.0.0.1:${PORT}/ready" || true)"
    code_index="$(curl -sS -o /dev/null -w '%{http_code}' --max-time 5 "http://127.0.0.1:${PORT}/" || true)"
    if [[ "$code_healthz" == "200" && "$code_ready" == "200" && "$code_index" == "200" ]]; then
      echo "PASS: all containers healthy: ${summary}"
      echo "PASS: HTTP via 127.0.0.1:${PORT} -> /healthz=${code_healthz}, /ready=${code_ready}, /=${code_index}"
      exit 0
    fi
  fi

  if (( $(date +%s) >= DEADLINE )); then
    echo "FAIL: health verification timed out after ${TIMEOUT}s: ${summary}" >&2
    diagnostics
    exit 1
  fi

  sleep 5
done
