# syntax=docker/dockerfile:1
# =============================================================================
# MEASUREMENT BASELINE ONLY - NOT USED IN PRODUCTION OR CI/CD.
# A naive single-stage frontend image, kept to reproduce the Question 1.1
# before/after comparison. Build from the ./frontend context:
#   docker build -f ../docker/baseline/frontend.Dockerfile -t shipfast-frontend:baseline .
# It ships the full Node.js image, every devDependency, node_modules, the
# TypeScript source and a Vite preview server running as root.
# =============================================================================
FROM node:22.24.0

WORKDIR /app
COPY . .
RUN npm ci --no-audit --no-fund \
    && npm run build

EXPOSE 5173
CMD ["npm", "run", "preview", "--", "--host", "0.0.0.0", "--port", "5173"]
