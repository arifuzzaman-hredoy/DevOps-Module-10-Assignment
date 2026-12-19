# syntax=docker/dockerfile:1
# =============================================================================
# ShipFast backend (Rust / Axum) - production multi-stage image
#   Stage 1 "builder": pinned Rust toolchain on Alpine (musl) compiles a release
#                      binary. Cargo dependencies are built in their own layer
#                      so source-only changes rebuild just the app crate.
#   Stage 2 "runtime": pinned minimal Alpine with CA certs, a non-root user and
#                      the single static-ish binary. No compiler, no cargo, no
#                      source code, no secrets.
# =============================================================================

# ---------- Stage 1: build ----------
FROM rust:1.94.1-alpine3.23 AS builder

# build-base provides the C toolchain needed by ring/argon2 build scripts on musl.
RUN apk add --no-cache build-base

WORKDIR /build

# 1) Dependency layer: compile only third-party crates against a dummy main.
#    This layer is reused on every subsequent build until Cargo.toml/Cargo.lock change.
COPY Cargo.toml Cargo.lock ./
RUN mkdir -p src \
    && printf 'fn main() {}\n' > src/main.rs \
    && cargo build --locked --release \
    && rm -rf src

# 2) Application layer: copy the real source + embedded migrations and rebuild.
#    `touch` guarantees Cargo sees the replaced source even when layer mtimes are reused.
COPY src ./src
COPY migrations ./migrations
RUN touch src/main.rs \
    && cargo build --locked --release

# ---------- Stage 2: minimal runtime ----------
FROM alpine:3.23.8 AS runtime

# ca-certificates for outbound TLS; dedicated unprivileged account (UID/GID 10001).
RUN apk add --no-cache ca-certificates \
    && addgroup -S -g 10001 shipfast \
    && adduser -S -D -H -u 10001 -G shipfast -s /sbin/nologin shipfast

WORKDIR /app

# Only the compiled binary crosses the stage boundary.
COPY --from=builder /build/target/release/backend /usr/local/bin/shipfast-backend

# Never run as root.
USER 10001:10001

EXPOSE 3000

# Readiness probe: /ready executes SELECT 1 against PostgreSQL.
HEALTHCHECK --interval=10s --timeout=3s --start-period=20s --retries=5 \
    CMD wget -q -O /dev/null http://127.0.0.1:3000/ready || exit 1

ENTRYPOINT ["/usr/local/bin/shipfast-backend"]
