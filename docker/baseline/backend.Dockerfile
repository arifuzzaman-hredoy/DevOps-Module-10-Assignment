# syntax=docker/dockerfile:1
# =============================================================================
# MEASUREMENT BASELINE ONLY - NOT USED IN PRODUCTION OR CI/CD.
# A naive single-stage backend image, kept to reproduce the Question 1.1
# before/after comparison. Build from the ./backend context:
#   docker build -f ../docker/baseline/backend.Dockerfile -t shipfast-backend:baseline .
# It ships the entire Rust toolchain, Cargo registry, source and target/ and
# runs as root, which is exactly what the multi-stage Dockerfile fixes.
# =============================================================================
FROM rust:1.94.1

RUN apt-get update \
    && apt-get install -y --no-install-recommends ca-certificates curl \
    && rm -rf /var/lib/apt/lists/*

WORKDIR /app
COPY . .
RUN cargo build --locked --release

EXPOSE 3000
CMD ["/app/target/release/backend"]
