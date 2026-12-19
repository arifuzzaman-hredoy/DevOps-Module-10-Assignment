# syntax=docker/dockerfile:1
# =============================================================================
# ShipFast frontend (React + Vite + TypeScript) - production multi-stage image
#   Stage 1 "builder": pinned Node.js on Alpine installs exact lockfile
#                      dependencies, then builds static assets.
#   Stage 2 "runtime": pinned unprivileged Nginx serves the static bundle on
#                      port 8080 as UID 101 and reverse-proxies /api, /health
#                      and /ready to the backend service.
# =============================================================================

# ---------- Stage 1: build ----------
FROM node:22.24.0-alpine3.25 AS builder

WORKDIR /app

# 1) Dependency layer: cached unless package.json / package-lock.json change.
COPY package.json package-lock.json ./
RUN npm ci --no-audit --no-fund

# 2) Build layer: only files required by tsc + Vite are copied.
COPY index.html ./
COPY tsconfig.json tsconfig.app.json tsconfig.node.json vite.config.ts ./
COPY src ./src
RUN npm run build

# ---------- Stage 2: unprivileged Nginx runtime ----------
FROM nginxinc/nginx-unprivileged:1.29.8-alpine3.23 AS runtime

# nginx-unprivileged already runs as the unprivileged "nginx" user (UID 101)
# and listens on 8080; no root privileges are required at runtime.
COPY nginx.conf /etc/nginx/conf.d/default.conf
COPY --from=builder /app/dist /usr/share/nginx/html

EXPOSE 8080

HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=5 \
    CMD wget -q -O /dev/null http://127.0.0.1:8080/healthz || exit 1
