# ShipFast Ltd. — Operation Container Shift (Module 10)

[![CI/CD](https://github.com/arifuzzaman-hredoy/DevOps-Module-10-Assignment/actions/workflows/ci-cd.yml/badge.svg?branch=main)](https://github.com/arifuzzaman-hredoy/DevOps-Module-10-Assignment/actions/workflows/ci-cd.yml)

Production-ready multi-stage containerization and an automated GitHub Actions CI/CD pipeline for the ShipFast Ltd. three-tier application running on AWS EC2.

| | |
|---|---|
| **Application** | Nexora three-tier task manager — React + Vite + TypeScript frontend, Rust/Axum backend, PostgreSQL 16 database |
| **Source repository** | [arifuzzaman-hredoy/DevOps-Module-4-Assignment](https://github.com/arifuzzaman-hredoy/DevOps-Module-4-Assignment) (clean clone, no `.env` or build artefacts copied) |
| **Repository** | <https://github.com/arifuzzaman-hredoy/DevOps-Module-10-Assignment> |
| **Live application (AWS EC2)** | <http://13.236.223.72/> — live during development, testing and screenshot capture; **torn down after submission evidence was pushed** (instance terminated, EIP released — see section 9.4), so the URL is no longer reachable |
| **Backend image (Docker Hub)** | <https://hub.docker.com/r/hredoy404x/shipfast-backend> |
| **Frontend image (Docker Hub)** | <https://hub.docker.com/r/hredoy404x/shipfast-frontend> |
| **Actions runs** | <https://github.com/arifuzzaman-hredoy/DevOps-Module-10-Assignment/actions> |

> **Region / host:** `ap-southeast-2` (Sydney), Ubuntu 24.04 LTS `t3.micro` instance `i-0a8559bcbd455571d` with Elastic IP `13.236.223.72`. The demo is served over plain HTTP, so the application runs with `APP_ENV=development` + `SESSION_COOKIE_SECURE=false` (the backend refuses that combination in any other environment). Adding TLS and switching to `APP_ENV=production` + `SESSION_COOKIE_SECURE=true` is listed as the first hardening step in the reflection.

---

## 1. What was delivered

| Task | Deliverable | Where | Evidence |
|---|---|---|---|
| 1 | Naive single-stage baseline images measured, then production multi-stage Dockerfiles with pinned bases, non-root runtime users, `HEALTHCHECK`s, dependency-layer caching and zero build tools/secrets in the final image | [`backend/Dockerfile`](backend/Dockerfile), [`frontend/Dockerfile`](frontend/Dockerfile), [`frontend/nginx.conf`](frontend/nginx.conf), [`docker/baseline/`](docker/baseline) | [`docs/evidence/task1-image-sizes.txt`](docs/evidence/task1-image-sizes.txt), [`docs/evidence/task1-nonroot-runtime-check.txt`](docs/evidence/task1-nonroot-runtime-check.txt) |
| 2 | Full-stack `docker-compose.yml`: private database on an internal network with a named volume, health-gated startup for all three tiers, healthchecks for every service, no hard-coded secrets, env-driven immutable image tags | [`docker-compose.yml`](docker-compose.yml), [`docker-compose.build.yml`](docker-compose.build.yml), [`.env.example`](.env.example) | [`docs/evidence/task2-network-isolation-health.txt`](docs/evidence/task2-network-isolation-health.txt), [`docs/evidence/task2-local-persistence-test.log`](docs/evidence/task2-local-persistence-test.log), [`docs/evidence/task2-local-down-v-test.log`](docs/evidence/task2-local-down-v-test.log) |
| 3 | GitHub Actions CI: lint + unit tests, then build and push both images to Docker Hub tagged with the exact Git SHA (`sha-<7>` and `sha-<40>`), Docker Hub credentials from secrets only, GHA layer cache added and measured | [`.github/workflows/ci-cd.yml`](.github/workflows/ci-cd.yml) | [`docs/evidence/task3-ci-run1-no-cache.txt`](docs/evidence/task3-ci-run1-no-cache.txt), [`docs/evidence/task3-ci-run2-cache-populate.txt`](docs/evidence/task3-ci-run2-cache-populate.txt), [`docs/evidence/task3-ci-run3-cache-hit.txt`](docs/evidence/task3-ci-run3-cache-hit.txt), [`docs/evidence/task3-dockerhub-sha-tags.txt`](docs/evidence/task3-dockerhub-sha-tags.txt) |
| 4 | CD job that runs only after CI passes: SSH to EC2 using secrets, writes `.env` without echoing it, pulls the exact SHA images (no builds on the server), `docker compose up -d --remove-orphans`, retrying health verification that exits non-zero on failure, careful image pruning, plus pipeline-driven rollback | [`.github/workflows/ci-cd.yml`](.github/workflows/ci-cd.yml) (`deploy` job), [`scripts/deploy-remote.sh`](scripts/deploy-remote.sh), [`scripts/verify-health.sh`](scripts/verify-health.sh) | [`docs/evidence/task4-failure-drill.txt`](docs/evidence/task4-failure-drill.txt), [`docs/evidence/task4-rollback-and-restore.txt`](docs/evidence/task4-rollback-and-restore.txt), [`docs/evidence/task4-run6-restore-green.txt`](docs/evidence/task4-run6-restore-green.txt) |
| 5 | Reflection using real EC2 measurements (`free -h`, `df -h`, `docker stats --no-stream`, `docker ps`, `docker images`), deployment time comparison, risks and a one-week improvement plan | Section 8 below | [`docs/evidence/task5-ec2-runtime-measurements.txt`](docs/evidence/task5-ec2-runtime-measurements.txt) |

---

## 2. Architecture

### 2.1 Runtime topology (Docker Compose on one EC2 host)

```mermaid
flowchart LR
    user(["Internet / browser"])
    subgraph ec2["AWS EC2 t3.micro &mdash; 13.236.223.72 (Ubuntu 24.04, Docker 29.10.2)"]
        direction LR
        subgraph net_app["app-net (bridge)"]
            fe["frontend<br/>nginx-unprivileged 1.29.8-alpine3.23<br/>UID 101 &middot; :8080 &rarr; host :80<br/>/healthz + SPA + reverse proxy"]
            be["backend<br/>Rust/Axum release binary<br/>UID 10001 &middot; :3000 (not published)<br/>/health /ready /api/*"]
        end
        subgraph net_data["data-net (internal: true &mdash; no route off-host)"]
            db[("db<br/>postgres:16.16-alpine3.23<br/>:5432 (not published)")]
        end
        vol["named volume shipfast_db_data<br/>/var/lib/postgresql/data"]
    end
    user -->|"HTTP :80"| fe
    fe -->|"/api/, /health, /ready"| be
    be -->|"postgresql :5432"| db
    db --- vol
```

* Only the frontend publishes a host port (`${HTTP_PORT:-80}:8080`). The backend and database publish **nothing**.
* `data-net` is declared `internal: true`, so PostgreSQL has no gateway to the host or the internet; only the backend is attached to both networks.
* The database stores its data in the explicitly named volume `shipfast_db_data`.

### 2.2 CI/CD pipeline

```mermaid
flowchart LR
    dev(["git push to main"]) --> trig{{"Trigger:<br/>push / pull_request /<br/>workflow_dispatch"}}
    trig --> val["<b>validate</b> (ubuntu-latest)<br/>frontend: npm ci, eslint, vitest (29 tests)<br/>backend: cargo fmt --check (pinned rust:1.94.1-alpine3.23)"]
    val -->|"needs: validate"| build["<b>build-and-push</b><br/>Buildx + GHA layer cache (per-image scope)<br/>build backend &amp; frontend images<br/>push :sha-&lt;7&gt; :sha-&lt;40&gt; :latest (non-PR)"]
    build -->|"needs: build-and-push<br/>non-PR only"| deploy["<b>deploy</b> (environment: production)<br/>write SSH key &amp; pin host key<br/>scp compose + scripts to /opt/shipfast<br/>write .env from Secrets (0600, never printed)<br/>docker compose pull backend frontend<br/>docker compose up -d --remove-orphans"]
    deploy --> gate{"scripts/verify-health.sh<br/>wait for db/backend/frontend healthy<br/>+ HTTP 200 on /healthz /ready /<br/>(fails fast on crash-loop / unhealthy)"}
    gate -->|"pass"| smoke["external smoke test<br/>http://EC2_HOST/healthz /ready /"]
    smoke --> prune["docker image prune -f<br/>(dangling layers only)"]
    gate -->|"fail (exit 1)"| failed(["deploy job FAILS visibly<br/>diagnostics printed"])
    rb(["gh workflow run ci-cd.yml<br/>-f rollback_tag=sha-&lt;previous-good&gt;"]) --> deploy
```

**Tagging strategy**

| Tag | Example | When | Purpose |
|---|---|---|---|
| `sha-<7-char commit>` | `sha-2cef980` | every non-PR build | Immutable primary tag; **the only tag the deploy job ever deploys** |
| `sha-<full 40-char commit>` | `sha-2cef9808565…` | every non-PR build | Fully unambiguous traceability to the Git commit |
| `latest` | `latest` | non-PR builds only, alongside the SHA tags | Convenience pointer for humans; never referenced by CD, never the only tag (Dockerfiles are rejected by `deploy-remote.sh` if the tag is `latest` or empty) |
| `local-dev` | `local-dev` | local developer builds only | Not produced by CI. One `local-dev` tag remains on the frontend repository from a local verification push before the pipeline existed (the Docker Hub token has `repo:write` only, so tag deletion must be done in the Docker Hub UI); nothing references it. |

OCI labels written on every image: `org.opencontainers.image.source`, `org.opencontainers.image.revision` (full Git SHA), `org.opencontainers.image.version` (`sha-<7>`), `org.opencontainers.image.title`.

---

## 3. Repository structure

```text
.
├── .github/workflows/ci-cd.yml     # CI/CD pipeline (validate -> build-and-push -> deploy)
├── backend/                        # Rust/Axum API (source from Module 4)
│   ├── Dockerfile                  # Production multi-stage build
│   ├── .dockerignore
│   ├── Cargo.toml, Cargo.lock, migrations/, src/
├── frontend/                       # React + Vite + TypeScript SPA (source from Module 4)
│   ├── Dockerfile                  # Production multi-stage build
│   ├── nginx.conf                  # Unprivileged Nginx config + /api,/health,/ready proxy
│   ├── .dockerignore
│   ├── package.json, package-lock.json, src/, ...
├── database/                       # Reference SQL schema and seed
├── docker/baseline/                # Measurement-only single-stage baseline Dockerfiles (Q1.1 "before")
│   ├── backend.Dockerfile
│   └── frontend.Dockerfile
├── scripts/
│   ├── deploy-remote.sh            # Runs on EC2: pull exact images, up -d, write release.json
│   ├── verify-health.sh            # Runs on EC2: retrying health gate, non-zero exit on failure
│   └── local-up.sh                 # Local convenience: build + up with the build override
├── docs/evidence/                  # Sanitised real command outputs / run summaries
├── docker-compose.yml              # Production stack (image-only, used on EC2)
├── docker-compose.build.yml        # Local build override (never copied to EC2)
├── .env.example                    # Placeholder configuration (committed)
├── .gitignore / .dockerignore / .gitattributes
├── LICENSE                         # MIT
└── README.md
```

---

## 4. Running it yourself

### 4.1 Local (build the production images on your machine)

Prerequisites: Docker Engine / Docker Desktop with Compose v2+, Git, ~2 GB free disk.

```bash
git clone https://github.com/arifuzzaman-hredoy/DevOps-Module-10-Assignment.git
cd DevOps-Module-10-Assignment

cp .env.example .env
# Edit .env: set BACKEND_IMAGE, FRONTEND_IMAGE, a long random POSTGRES_PASSWORD.
# IMAGE_TAG=local-dev is already set (never "latest").

./scripts/local-up.sh            # docker compose -f docker-compose.yml -f docker-compose.build.yml build && up -d
docker compose ps                # wait until db, backend and frontend are all (healthy)
```

Open <http://localhost:8080> (or set `HTTP_PORT` in `.env`). Register a user (password: 6–128 chars with upper, lower, digit and symbol), log in and create a task.

```bash
curl -i http://localhost:8080/healthz      # 200 "healthy"            (Nginx)
curl -i http://localhost:8080/ready        # 200 {"status":"ready"...} (backend + PostgreSQL)
docker compose down                        # stops stack, KEEPS volume shipfast_db_data
docker compose -f docker-compose.yml -f docker-compose.build.yml up -d   # data is still there
docker compose down -v                     # ⚠ also deletes the named volume => data is wiped (Q2.1)
```

### 4.2 Production (what the pipeline does on every push to `main`)

1. `validate` runs ESLint, 29 Vitest tests and `cargo fmt --check`.
2. `build-and-push` builds both production Dockerfiles and pushes `sha-<7>`, `sha-<40>` (and `latest`) to Docker Hub.
3. `deploy` (only if step 2 succeeded) copies `docker-compose.yml` + scripts to `/opt/shipfast` on EC2, writes `/opt/shipfast/.env` from GitHub Secrets, runs `docker compose pull backend frontend`, `docker compose up -d --remove-orphans`, then the health gate and an external smoke test.

Manual rollback to any previously built immutable tag (no rebuild, no code change):

```bash
gh workflow run ci-cd.yml -f rollback_tag=sha-2cef980
```

Manual equivalent on the host (what the pipeline automates):

```bash
ssh -i <key> ubuntu@13.236.223.72
cd /opt/shipfast && cat release.json && docker compose ps
```

### 4.3 GitHub Actions secrets (names and purpose only — no values are stored in the repository)

| Secret | Purpose |
|---|---|
| `DOCKERHUB_USERNAME` | Docker Hub account used for `docker login` in CI and to form the image names (`<user>/shipfast-backend`, `<user>/shipfast-frontend`) |
| `DOCKERHUB_TOKEN` | Docker Hub access token (read/write) used by `docker/login-action` in the `build-and-push` job only; never present on EC2 |
| `EC2_HOST` | Public IP / DNS of the EC2 host (`13.236.223.72`) |
| `EC2_USER` | SSH user on EC2 (`ubuntu`) |
| `EC2_SSH_KEY` | Private key (OpenSSH) installed on the runner with mode 0600 for the `deploy` job |
| `POSTGRES_DB` | Database name written into `/opt/shipfast/.env` |
| `POSTGRES_USER` | Database role written into `/opt/shipfast/.env` |
| `POSTGRES_PASSWORD` | Database password written into `/opt/shipfast/.env` (mode 0600) and consumed by Compose |

No AWS access keys are stored in GitHub at all: the deploy path is SSH-only, and the EC2 instance itself holds no Docker Hub credentials.

---

## 5. Task 1 — Containerization

### 5.1 Baseline vs production images (real measured sizes)

The "before" images are deliberately naive single-stage builds kept in [`docker/baseline/`](docker/baseline): `rust:1.94.1` + `cargo build --release` as root, and `node:22.24.0` + `npm ci && npm run build` running `npm run preview` as root. Both were built and measured on 2026-12-19 with the same sources.

| Image | Baseline (single stage, root) | Production (multi stage, non-root) | Reduction |
|---|---|---|---|
| Backend (Rust/Axum) | **3.45 GB** (`3,445,777,561` bytes = 3,286.15 MiB) `shipfast-backend:baseline` | **26.6 MB** (`26,606,655` bytes = 25.37 MiB) `hredoy404x/shipfast-backend` | **−99.2 %** (≈129× smaller) |
| Frontend (React/Vite) | **1.84 GB** (`1,839,891,393` bytes = 1,754.66 MiB) `shipfast-frontend:baseline` | **81.9 MB** (`81,931,956` bytes = 78.14 MiB) `hredoy404x/shipfast-frontend` | **−95.5 %** (≈22× smaller) |
| **Both together** | **5.29 GB** (5,040.81 MiB) | **108.5 MB** (103.51 MiB) | **−97.9 %** (≈49× smaller) |

Local cold-cache build wall-clock times (PowerShell `Stopwatch` around `docker build`, logged in `docs/evidence/task1-image-sizes.txt`): backend baseline **468.4 s** → production **432.8 s**; frontend baseline **231.1 s** → production **76.9 s**.

### 5.2 Q1.1 — Before/after sizes and what made the images smaller

**Before:** naive single-stage images ship the entire toolchain and build context: the backend image contained `/usr/local/rustup` (570 MB), `/usr/local/cargo` (189 MB), `/app/target` (650 MB), `gcc`, cargo/rustc, full source and ran as `root`; the frontend image contained the full Debian Node image, `node_modules` (125 MB, including all devDependencies), TypeScript sources, the Vite preview server and ran as `root`.

**After and why they are smaller:**

1. **Multi-stage builds discard everything that is not needed at runtime.** The backend runtime receives exactly one file — the release binary `/usr/local/bin/shipfast-backend` (8,572,648 bytes). The frontend runtime receives only the built static bundle `dist/` (≈283 kB) and `nginx.conf`.
2. **Minimal pinned runtime bases instead of full toolchain images.** Backend runtime = `alpine:3.23.8` + `ca-certificates` (no compiler, no cargo, no shell tooling beyond BusyBox); frontend runtime = `nginxinc/nginx-unprivileged:1.29.8-alpine3.23` (no Node.js, no npm, no source).
3. **No dev dependencies, caches or source in the final layers.** `npm ci` devDependencies, Cargo registry, `target/` intermediates, `rustup`, `gcc`/`build-base` all stay in the builder stage.
4. **Dependency-layer caching (faster rebuilds).** `Cargo.toml`/`Cargo.lock` are compiled against a dummy `main.rs` before real sources are copied (`touch src/main.rs` forces the app crate to rebuild); `package.json`/`package-lock.json` are installed with `npm ci` before `src/` is copied. Changing application code does not re-download or re-compile third-party dependencies.
5. **Pinned exact versions everywhere:** `rust:1.94.1-alpine3.23`, `alpine:3.23.8`, `node:22.24.0-alpine3.25`, `nginxinc/nginx-unprivileged:1.29.8-alpine3.23`, `postgres:16.16-alpine3.23` — reproducible builds, no silent drift.

### 5.3 Security hardening verified

| Control | Backend | Frontend | Evidence |
|---|---|---|---|
| Non-root user | `whoami=shipfast`, `id=uid=10001(shipfast) gid=10001(shipfast)` | `whoami=nginx`, `id=uid=101(nginx) gid=101(nginx)` | `task1-nonroot-runtime-check.txt` |
| No compiler / package manager / shell tools | `cargo`, `rustc`, `gcc`, `cc`, `curl`, `git` absent; `/app` empty | `node`, `npm`, `npx`, `tsc`, `vite` absent | `task1-nonroot-runtime-check.txt` |
| No baked secrets | Image `Config.Env` contains only `PATH` | Only `PATH`, nginx build metadata | `task1-nonroot-runtime-check.txt` |
| `HEALTHCHECK` | `wget -q -O /dev/null http://127.0.0.1:3000/ready` (checks DB with `SELECT 1`) | `wget -q -O /dev/null http://127.0.0.1:8080/healthz` | Dockerfiles, `task2-network-isolation-health.txt` |
| `no-new-privileges` | `security_opt: no-new-privileges:true` in Compose | same | `docker-compose.yml` |
| Unprivileged port | n/a (`:3000` inside container only) | Nginx listens on `:8080` (no root needed to bind) | `frontend/nginx.conf` |

The official `postgres:16.16-alpine3.23` entrypoint starts as root only to perform volume initialisation and then drops to the `postgres` user (UID 70) via `gosu`; `docker compose top db` / `ps` confirms every database process runs as UID 70.

---

## 6. Task 2 — Docker Compose orchestration

`docker-compose.yml` defines the complete three-tier stack. [`docker-compose.build.yml`](docker-compose.build.yml) is an optional local override that adds `build:` for developer machines; it is never copied to EC2.

| Requirement | Implementation |
|---|---|
| Database not reachable from the host | `db` has **no `ports:`**; Docker metadata `{"5432/tcp":null}`; attached only to `data-net` (`internal: true`) |
| Backend not reachable from the host | `backend` has **no `ports:`**; metadata `{"3000/tcp":null}`; reached only through Nginx reverse proxy on `app-net` |
| Single public entrypoint | `frontend` publishes `"${HTTP_PORT:-80}:8080"` |
| Data survives `down`/`up` | explicit named volume `shipfast_db_data` mounted at `/var/lib/postgresql/data` |
| Health-gated startup | `backend.depends_on.db.condition: service_healthy` (`restart: true`), `frontend.depends_on.backend.condition: service_healthy` (`restart: true`) |
| Healthchecks on all 3 services | `db`: `pg_isready -U "$POSTGRES_USER" -d "$POSTGRES_DB"`; `backend`: `wget … /ready`; `frontend`: `wget … /healthz` |
| No hard-coded secrets | Only `.env` (gitignored) / EC2 `/opt/shipfast/.env` (mode 0600); `${VAR:?…}` makes Compose refuse to start when a required variable is missing; committed `.env.example` holds placeholders only |
| Immutable image references | `image: ${BACKEND_IMAGE:?…}:${IMAGE_TAG:?…}` and `${FRONTEND_IMAGE:?…}:${IMAGE_TAG:?…}`; the database image is pinned by exact version/digest tag `postgres:16.16-alpine3.23` |
| Restart policy / log growth | `restart: unless-stopped`; `json-file` logging capped at `10m × 3` files per container |

### 6.1 Local tests (real outputs)

*All three services reach `healthy`; `db` and `backend` show no published ports; `frontend` is the only service with a port mapping.* See [`task2-network-isolation-health.txt`](docs/evidence/task2-network-isolation-health.txt) for the raw output, including:

```text
db       Ports={"5432/tcp":null}
backend  Ports={"3000/tcp":null}
frontend Ports={"8080/tcp":[{"HostIp":"0.0.0.0","HostPort":"8080"},{"HostIp":"::","HostPort":"8080"}]}

name=shipfast_data-net internal=true containers=shipfast-db-1 shipfast-backend-1
name=shipfast_app-net  internal=false containers=shipfast-frontend-1 shipfast-backend-1
frontend -> nc db 5432 : UNREACHABLE
backend  -> nc db 5432 : REACHABLE
```

**Persistence test** ([`task2-local-persistence-test.log`](docs/evidence/task2-local-persistence-test.log)):

1. Registered `demo@example.test`, logged in, obtained a CSRF token and created a task `Persistence check - survives docker compose down` (id `46c573ae-1b9b-49d6-9189-8ff235279052`) → `201`.
2. Ran `docker compose down` (without `-v`) → containers and networks removed, volume `shipfast_db_data` **still listed**.
3. Ran `docker compose … up -d` → Compose waited for `db` Healthy → `backend` Healthy → started `frontend`; all three healthy again.
4. Listed tasks with the *same* session cookie → `HTTP 200`, the task id `46c573ae…` is still returned; a fresh login → `HTTP 200`.

### 6.2 Q2.1 — What happens to data with `docker compose down -v`? (tested)

`docker compose down` removes the containers and networks created by the project, but **named volumes are kept** (as proved above: `shipfast_db_data` survived and the task was still present after `up -d`). Adding `-v` (`--volumes`) additionally removes the named volumes declared in the `volumes:` section — here `shipfast_db_data`, which is the entire PostgreSQL data directory.

**Test** ([`task2-local-down-v-test.log`](docs/evidence/task2-local-down-v-test.log)):

| Step | Command / action | Observed result |
|---|---|---|
| 1 | State before | volume `shipfast_db_data` present; 1 task returned (`id 46c573ae…`) with `HTTP 200` |
| 2 | `docker compose down -v` | log contains `Volume shipfast_db_data Removing` / `Removed`; volume no longer listed |
| 3 | `docker compose … up -d` | all three containers healthy again; PostgreSQL entrypoint re-initialised an **empty** data directory |
| 4a | Old session cookie → `GET /api/tasks` | `401 {"error":{"code":"UNAUTHENTICATED",…}}` — session gone |
| 4b | Login with the previously registered user | `401 {"error":{"code":"AUTHENTICATION_FAILED","message":"Email or password is incorrect"}}` — user gone |
| 4c | Register the same email again | `201` with a **new** user id `20fa37cf-8686-4050-9a59-88b028725fa1` |
| 4d | Login with the re-created user → `GET /api/tasks` | `200 {"data":[],"pagination":{"total":0,…}}` — earlier task is gone |

**Conclusion:** `down -v` is a destructive reset: the users, sessions and tasks stored in PostgreSQL are permanently deleted, and the next `up` starts from a freshly initialised database (schema created by the backend's migrations). It must never be used against production; `down` + `up -d` preserves all data. On EC2 the pipeline never runs `down -v` (and `deploy-remote.sh` has no such command).

---

## 7. Task 3 — Continuous Integration and Task 4 — Continuous Deployment

Workflow file: [`.github/workflows/ci-cd.yml`](.github/workflows/ci-cd.yml). Triggers: `push` to `main`, `pull_request` to `main`, `workflow_dispatch` (optional `rollback_tag`).

### 7.1 Pipeline jobs

| Job | Runs on | What it does |
|---|---|---|
| `validate` | every push / PR | `actions/setup-node@v4` (Node 22.24.0) → `npm ci`, `npm run lint`, `npm test` (29 Vitest tests in 3 files); `docker run --rm -v "$PWD/backend:/src" -w /src rust:1.94.1-alpine3.23 sh -c "rustup component add rustfmt … && cargo fmt --check"` |
| `build-and-push` | after `validate`, non-rollback runs | Buildx; computes `IMAGE_TAG=sha-${GITHUB_SHA::7}`; tags `sha-<7>`, `sha-<40>`, and `latest` only for non-PR; logs in to Docker Hub with `DOCKERHUB_USERNAME` / `DOCKERHUB_TOKEN` (skipped on PRs — PRs build without pushing); `docker/build-push-action@v6` for backend and frontend with OCI labels and `cache-from`/`cache-to: type=gha,mode=max` scoped per image; writes a step summary |
| `deploy` | `needs: build-and-push`, non-PR, when the build succeeded **or** when dispatched with `rollback_tag` | Resolves and regex-validates the tag (`^sha-[0-9a-f]{7}([0-9a-f]{33})?$`); installs `EC2_SSH_KEY` (0600) and pins the host key with `ssh-keyscan -H`; `scp`s `docker-compose.yml`, `scripts/deploy-remote.sh`, `scripts/verify-health.sh` to `/opt/shipfast`; builds `.env` in a `mktemp` file from Secrets and streams it over SSH stdin (`umask 077 && cat > .env && chmod 600`); runs `deploy-remote.sh` (pull exact SHA images, `up -d --remove-orphans`, write `release.json`); runs `verify-health.sh` (`HEALTH_TIMEOUT=150`); external smoke test `http://EC2_HOST/healthz`, `/ready`, `/`; `docker image prune -f`; removes the deploy key in an `always()` step |

Secret hygiene: no secret is echoed (GitHub masks `secrets.*`, `.env` is never printed, only its path/mode), Docker Hub credentials are only used by the login step in `build-and-push`, the deploy job never logs in to Docker Hub (public pull from EC2), and the workflow uses `permissions: contents: read`.

### 7.2 Q3.1 — Identifying exactly which commit is running in production (in under 30 seconds)

Every image is labelled at build time with `org.opencontainers.image.revision=<full Git SHA>` and `org.opencontainers.image.version=sha-<7>`, tagged `sha-<7>` / `sha-<40>`, and the deploy script records `/opt/shipfast/release.json` from the running backend container's label. The running commit is visible **without leaving the EC2 shell**:

```bash
# Option A — one command, answers with tag + full commit + run id (measured: ~1 s over SSH)
cat /opt/shipfast/release.json
# {
#   "image_tag": "sha-2cef980",
#   "git_revision": "2cef9808565e97995da2b8c13c343ad753239262",
#   "deployed_at": "2026-12-19T16:43:43Z",
#   "github_run_id": "50512140660",
#   "deployed_by": "arifuzzaman-hredoy"
# }

# Option B — straight from the running containers
docker compose -f /opt/shipfast/docker-compose.yml ps   # IMAGE column: hredoy404x/shipfast-backend:sha-2cef980
# Option C — from anywhere, without SSH
gh run list --workflow ci-cd.yml --branch main --limit 1   # latest successful run + headSha
```

Because `sha-2cef980` is the first 7 hex characters of the commit SHA, the tag itself maps to exactly one commit; the full SHA is in `release.json`, in the image label and on the Docker Hub tag `sha-2cef9808565e97995da2b8c13c343ad753239262`. No guessing from `latest`, no rebuilds, no drift between hosts.

### 7.3 Q3.2 — GitHub Actions layer cache: before vs after (real timings)

Configuration added in commit `bdfdc9c`:

```yaml
# backend build step (frontend uses the same with scope=shipfast-frontend)
cache-from: type=gha,scope=shipfast-backend
cache-to: type=gha,mode=max,scope=shipfast-backend
```

Three real pipeline runs were recorded on 2026-12-19 (all on `ubuntu-latest`, same workflow, same runner labels). Timings are taken from GitHub Actions run/job/step timestamps; the detailed per-step tables and BuildKit log lines are in the evidence files.

| Run | Commit | Cache configuration | `build-and-push` job | Backend build & push step | Frontend build & push step | `deploy` job | Whole run (created → updated) |
|---|---|---|---|---|---|---|---|
| **1 — before** ([50512140660](https://github.com/arifuzzaman-hredoy/DevOps-Module-10-Assignment/actions/runs/50512140660)) | `2cef980` | **none** | **232 s** (3 m 52 s) | **192 s** | **18 s** | 62 s | **366 s** (6 m 06 s) |
| **2 — cache enabled, cold** ([50513019173](https://github.com/arifuzzaman-hredoy/DevOps-Module-10-Assignment/actions/runs/50513019173)) | `bdfdc9c` | `type=gha`, `mode=max`, scopes `shipfast-backend` / `shipfast-frontend`; cache empty → populating | 301 s (5 m 01 s) | 263 s | 24 s | 50 s | 396 s (6 m 36 s) |
| **3 — cache enabled, warm** ([50513767087](https://github.com/arifuzzaman-hredoy/DevOps-Module-10-Assignment/actions/runs/50513767087)) | `dde2669` | same cache config; comment-only change in `backend/src/main.rs` + `frontend/src/main.tsx` | **122 s** (2 m 02 s) | **74 s** | **23 s** | 46 s | **216 s** (3 m 36 s) |

**What the numbers show**

* **Cache hit vs no cache (run 1 → run 3):** the `build-and-push` job dropped from **232 s to 122 s (−110 s, −47.4 %)**; the backend build & push step dropped from **192 s to 74 s (−118 s, −61.5 %)**; the whole run (validate → build → deploy → smoke test) dropped from **366 s to 216 s (−150 s, −41.0 %)**.
* **Cost of populating the cache (run 1 → run 2):** the first run with an empty cache is **slower**: 301 s vs 232 s for `build-and-push` (+69 s, +29.7 %), of which BuildKit spent ~54 s exporting layers to the GitHub Actions cache (`#26 DONE 53.6s`, "exporting to gha") and the Rust dependency compile segment itself varied (171.6 s vs 147.4 s on the different runner instances). The cache pays for itself from the next run onwards.
* **Reproducibility check:** run 6 (`35dc03e`, revert commit, warm cache) took **84 s** for `build-and-push` (backend 57 s, frontend 9 s) and **181 s** end-to-end — consistent with run 3 (122 s / 216 s) and confirming that warm builds stay around 1.5–2 minutes faster overall than the uncached baseline.
* **Why the backend benefits most:** its builder stage is ~1 GB of Rust toolchain, `build-base` and compiled crates. In run 3 BuildKit restored these layers from the GHA cache (`#14 CACHED`, `#15 CACHED`, `#16 CACHED`, `#17 CACHED` followed by blob extraction of the 267 MB Rust layers; `#21 CACHED`, `#22 CACHED` for runtime layers) and only rebuilt the small application-specific layers (`COPY src`, `COPY migrations`, `cargo build` ≈ 25 s). The frontend build is dominated by fixed per-step overhead (Buildx setup, image resolution, pushing three tags) — its single dependency layer (`npm ci`) came from cache too, but the step time was essentially unchanged (18 s → 23 s, within run-to-run noise), so caching is a clear win for the backend and neutral for the small frontend.
* **Caveat:** each run is a single sample on a shared GitHub-hosted runner, so a few seconds of variance between runs is expected. The direction and magnitude of the backend saving (≈2 minutes per build) are consistent with the restored layers visible in the BuildKit logs (`docs/evidence/task3-ci-run3-cache-hit.txt`).
* `type=gha` cache entries are scoped per image, so a backend dependency change never evicts the frontend `npm ci` layer (and vice versa), and GitHub's 10 GB per-repository cache limit is shared fairly between the two images.

### 7.4 Q4.1 — Deliberate failure drill, production state, rollback

**The deliberate break.** Commit [`a200f59`](https://github.com/arifuzzaman-hredoy/DevOps-Module-10-Assignment/commit/a200f590387c7cba90a144fc7f9d2310186d1a34) (*"test(backend): deliberate startup panic to verify the CD failure gate (Q4.1 drill)"*) adds one line at the top of `main()` in `backend/src/main.rs`:

```rust
panic!("deliberate Q4.1 startup failure drill");
```

**Run 4 — CI passes, CD fails visibly:** <https://github.com/arifuzzaman-hredoy/DevOps-Module-10-Assignment/actions/runs/50514184447> ([evidence](docs/evidence/task4-failure-drill.txt))

| Job | Result | Timing (UTC) | What happened |
|---|---|---|---|
| `validate` | ✅ success | 16:58:09 → 16:58:32 (23 s) | Lint, 29 Vitest tests and `cargo fmt --check` pass — a startup panic is not a compile/lint error, so it gets through CI |
| `build-and-push` | ✅ success | 16:58:39 → 17:00:11 (92 s) | Builds with warm cache (backend step 57 s, frontend step 10 s) and pushes the **broken** images to Docker Hub as `sha-a200f59` / `sha-a200f590387c7cba90a144fc7f9d2310186d1a34` (+ `latest`) |
| `deploy` | ❌ **failure** | 17:00:17 → 17:00:48 (31 s) | Fails at step 8 *"Pull SHA-tagged images and recreate stack on EC2"* |

Exact failure from the deploy log (`docker compose up -d --remove-orphans` on EC2):

```text
shipfast-db-1        Running
shipfast-frontend-1  Stopping / Stopped / Recreate / Recreated
shipfast-backend-1   Recreate / Recreated / Starting / Started / Waiting
shipfast-backend-1   Error dependency backend failed to start
shipfast-frontend-1  not started: condition "service_healthy" of service "backend" not met
dependency failed to start: container shipfast-backend-1 is unhealthy
##[error]Process completed with exit code 1.
```

Because step 8 failed, the post-deploy health-gate step, external smoke test and prune step were skipped; the *"Write deployment summary"* step still ran (`if: always()`). The GitHub Actions run is visibly red, and the deploy job shows the failing step and the Compose error above.

**Production state while the broken release was in place** (captured over SSH at ~17:01 UTC, see evidence):

| Container | Image | State |
|---|---|---|
| `shipfast-backend-1` | `hredoy404x/shipfast-backend:sha-a200f59` | `Restarting (101)`, `RestartCount=11`, health `unhealthy`; logs repeat `thread 'main' (1) panicked at src/main.rs:23:5: deliberate Q4.1 startup failure drill` |
| `shipfast-frontend-1` | `hredoy404x/shipfast-frontend:sha-a200f59` | `Created` — never started, because its `depends_on` condition (`service_healthy` on `backend`) was not met |
| `shipfast-db-1` | `postgres:16.16-alpine3.23` | `Up (healthy)` — untouched, data intact |

Public endpoint checks from outside AWS during the failure: `GET /healthz`, `GET /ready`, `GET /` all returned **HTTP 000 (no response, after ~2.8 s)** — with the frontend never started, nothing was listening on port 80, so **the site was down** until the rollback completed. `/opt/shipfast/release.json` still named the last *successful* release (`sha-dde2669`, run `50513767087`) because `deploy-remote.sh` stops at the failed `docker compose up` before rewriting it; the `.env` and the recreated containers already referenced the broken `sha-a200f59`. The broken images stay on Docker Hub as immutable `sha-a200f59` tags (never overwritten, never deployed again).

**Run 5 — rollback through the pipeline and registry only (no rebuild, no manual server edits):** <https://github.com/arifuzzaman-hredoy/DevOps-Module-10-Assignment/actions/runs/50514730903> ([evidence](docs/evidence/task4-rollback-and-restore.txt))

```bash
gh workflow run ci-cd.yml -f rollback_tag=sha-dde2669 --ref main
```

* Dispatched at **17:03:08 UTC**; the `validate` and `build-and-push` jobs were **skipped** and only `deploy` ran (**44 s**, run completed **17:04:08 UTC**, 60 s end-to-end).
* The deploy job validated the tag against `^sha-[0-9a-f]{7}([0-9a-f]{33})?$`, wrote `IMAGE_TAG=sha-dde2669` to `/opt/shipfast/.env`, ran `docker compose pull backend frontend` (the previously built `sha-dde2669` images from Docker Hub — **no code was built**), `docker compose up -d --remove-orphans`, the health gate (`PASS`), and the external smoke test.
* Result: `release.json` → `image_tag: sha-dde2669`, `git_revision: dde2669d422271339af92b65d270c19538d98a39`, `deployed_at: 2026-12-19T17:03:53Z`, `github_run_id: 50514730903`; `docker compose ps` shows all three containers `Up … (healthy)` on `sha-dde2669`; `/healthz`, `/ready` and `/` returned `HTTP 200` again. Total time from the failed run finishing (17:00:48) to service restored (17:04:08): **3 min 20 s** (mostly reaction time before dispatching the rollback).

**Restore clean code on `main`:** the bad commit was reverted with a normal revert commit (no history rewrite, the drill stays auditable):

```text
35dc03e Revert "test(backend): deliberate startup panic to verify the CD failure gate (Q4.1 drill)"
a200f59 test(backend): deliberate startup panic to verify the CD failure gate (Q4.1 drill)
dde2669 docs(code): document API crate root and SPA entry point
```

The revert commit `35dc03e` was pushed to `main` and the normal push pipeline ran: **Run 6** <https://github.com/arifuzzaman-hredoy/DevOps-Module-10-Assignment/actions/runs/50514896977> ([evidence](docs/evidence/task4-run6-restore-green.txt)) — **success**, created 17:04:42 → completed 17:07:43 UTC (**181 s / 3 m 01 s** end-to-end: validate 25 s, build-and-push 84 s with warm cache, deploy 51 s incl. 9 s health gate). It rebuilt clean images from the reverted source, pushed `sha-35dc03e` (`sha-35dc03e4213ec6638fc2e6bd9fb603149eef474d`), deployed them to EC2 and passed the health gate and external smoke test. Final production state: `release.json` → `image_tag: sha-35dc03e`, `git_revision: 35dc03e4213ec6638fc2e6bd9fb603149eef474d`, `deployed_at: 2026-12-19T17:07:29Z`, `github_run_id: 50514896977`; all three containers healthy; `http://13.236.223.72/` answering `200`. The bad commit and its images remain in Git history / Docker Hub for audit; `main` contains clean code.

**Lessons from the drill**

1. The gate worked: a broken image can be built and pushed (CI cannot execute the binary), but it never reaches a healthy production state — Compose's health-gated dependency refused to start the frontend and the deploy job failed loudly with diagnostics.
2. The failure was **not zero-downtime**: recreating the backend also stopped the old frontend (`restart: true` on `depends_on`), so the site was unavailable until rollback. In a real production system the next step would be a blue/green or `docker compose up -d --wait` with automatic rollback step (`if: failure()`) that redeploys the previous tag without human intervention.
3. Rollback is fast and deterministic because every release is an immutable Docker Hub artefact: 60 s from `gh workflow run` to healthy, with no rebuild, no SSH login and no manual edits on the server.
4. `release.json` is only written after a successful `docker compose up`; during a failed deploy on-disk files differ from `release.json` — an operator should read the container image tags (`docker compose ps`) during an incident, or `deploy-remote.sh` should write a `pending` marker before `up`.

### 7.5 Q4.2 — "Build once, deploy the same image everywhere"

**Build once, deploy the same image everywhere.** Each commit is built exactly once — by the `build-and-push` job — which produces `hredoy404x/shipfast-backend:sha-2cef980` and `hredoy404x/shipfast-frontend:sha-2cef980` and pushes them to Docker Hub. Every environment then consumes that identical artefact by immutable tag instead of rebuilding: local development builds the same Dockerfiles (tagged `local-dev`), while the EC2 production host runs `docker compose pull backend frontend` with `IMAGE_TAG=sha-2cef980` and **never compiles code on the server** (`deploy-remote.sh` only pulls and recreates). The rollback in Q4.1 re-deployed the very same `sha-dde2669` images from the registry without building anything, and `release.json` + the `org.opencontainers.image.revision` label prove which commit those exact bytes came from. That is why the image tested in CI is the image serving traffic — no environment drift, and "rollback" is just pointing the tag back at a previously built digest.

---

## 8. Task 5 — Reflection

### 8.1 What changed, in one paragraph

Module 4 deployed Nexora by hand: three EC2 instances (`nexora-web`, `nexora-app`, `nexora-db`), a PostgreSQL server installed and configured on a VM, a systemd unit for the Rust binary, a manually configured Nginx reverse proxy, DNS and certbot — no containers, no immutable artefacts, no automated verification. This module moved the whole stack into three containers on one EC2 host with an image-only Compose file, immutable SHA-tagged images on Docker Hub, and a GitHub Actions pipeline that lints, tests, builds, pushes, pulls on the server, health-gates the rollout and can roll back by tag.

### 8.2 Real EC2 measurements (captured 2026-12-19 17:15 UTC; `docs/evidence/task5-ec2-runtime-measurements.txt`)

Host: `t3.micro` in `ap-southeast-2` (`ip-172-31-33-16`, Linux 7.0.0-1021-aws x86_64, Ubuntu 24.04.5 LTS, 2 vCPU, Docker 29.10.2, Compose v5.8.1), serving `sha-35dc03e` over Elastic IP `13.236.223.72`.

| Measurement | Real output |
|---|---|
| `free -h` | `Mem: total 909Mi, used 442Mi, free 83Mi, shared 19Mi, buff/cache 523Mi, available 467Mi` · `Swap: 0B` |
| `df -h /` | `/dev/root 19G size, 3.3G used, 16G available, 18 %` |
| `docker ps` | `shipfast-frontend-1 … :sha-35dc03e — Up 7 minutes (healthy) — 0.0.0.0:80->8080/tcp`; `shipfast-backend-1 … :sha-35dc03e — Up 8 minutes (healthy) — 3000/tcp`; `shipfast-db-1 … postgres:16.16-alpine3.23 — Up 31 minutes (healthy) — 5432/tcp` |
| `docker images` | backend `sha-35dc03e` / `sha-dde2669` **26.6 MB**, broken `sha-a200f59` 15.9 MB; frontend `sha-*` **82 MB** each; `postgres:16.16-alpine3.23` 418 MB. `docker system df`: 11 images, 3 active, 554.1 MB total, 40.1 MB reclaimable (7 %); 1 volume, 48.68 MB; build cache 0 B |
| `docker stats --no-stream` | frontend `3.48 MiB / 909.4 MiB (0.38 %)`, backend `1.578 MiB (0.17 %)`, db `36.39 MiB (4.00 %)`; CPU 0.00 % at idle; 3 / 3 / 7 PIDs |
| Listening sockets (`ss -tln`) | only `0.0.0.0:80`, `[::]:80`, `0.0.0.0:22`, `[::]:22` and the local resolver — no 3000 or 5432 on the host |
| File modes | `/opt/shipfast/.env` `600 ubuntu:ubuntu`; `/opt/shipfast/release.json` `644 ubuntu:ubuntu` |
| Public checks | `GET /healthz` → 200 (0.29 s), `GET /ready` → 200, `GET /` → 200 `text/html` 518 bytes |
| Identify running commit (Q3.1) | `ssh … cat /opt/shipfast/release.json`: **2.23 s, 1.91 s, 1.99 s** (avg 2.04 s incl. SSH round-trip); `gh run list --workflow ci-cd.yml --branch main --limit 1`: **1.19 s** |

The container memory figures are idle values and are small; the host's 442 MiB "used" is mostly OS, Docker daemon and page cache, leaving 467 MiB available with no swap — comfortable at idle, but with little headroom for spikes (e.g. a Postgres vacuum plus a traffic burst) on a 909 MiB machine.

### 8.3 Deployment time: automated pipeline vs the old manual Module 4 procedure

| Flow | Measured / documented |
|---|---|
| **This module — full release** (validate → build & push → pull on EC2 → health gate → external smoke test), warm cache | **181 s** (Run 6, final code) and **216 s** (Run 3); build-and-push 84–122 s, deploy 46–51 s |
| **This module — first run without cache** | **366 s** (Run 1); **396 s** with the cache being populated (Run 2) |
| **This module — rollback** (`workflow_dispatch` with `rollback_tag`, no rebuild) | **60 s** end-to-end (deploy job 44 s), Run 5 (`50514730903`) |
| **Module 4 — manual deployment** | **No stopwatch timing was ever recorded.** `docs/DEPLOYMENT.md` (770 lines, 19 sections, 64 code blocks, 86 non-comment command/config lines) provisions 3 EC2 instances across a VPC, installs PostgreSQL on a VM, writes a systemd unit, configures Nginx, DNS and certbot, and verifies each tier by hand on 3 SSH hosts (`docs/evidence/task5-module4-manual-runbook-baseline.txt`). |

I did not invent a "before" duration: Module 4's repository contains no timing data (verified by searching every Markdown file). What can be said honestly is structural: the old flow required an operator to repeat dozens of manual steps across three servers for every change — including compiling on the application server — with no immutable artefact, no automated health gate and no tested rollback path. The new flow does all of that unattended in about **3 minutes** (under 1.5 minutes once built with warm cache for the build itself; 51 s on the server) and a developer only runs `git push`; a rollback takes **1 minute** and is a single command.

### 8.4 Risks and weaknesses I can see in my own solution

1. **Plain HTTP.** The demo runs with `APP_ENV=development` and `SESSION_COOKIE_SECURE=false` because there is no TLS certificate for the raw IP. Session cookies and login credentials cross the internet unencrypted. This is the first thing to fix.
2. **Single host, single database copy.** One `t3.micro` with 909 MiB RAM and no swap runs all three tiers; there is no redundancy, no read replica and no backup of the `shipfast_db_data` volume (it lives only on the instance's EBS volume). Losing the instance or the volume loses the data — ironic given Q2.1 is all about the volume.
3. **Deploy = recreate, so brief downtime — and a failed deploy takes the site down.** In Q4.1 the health gate stopped the pipeline and produced a red run, but the old frontend had already been stopped because of `depends_on … restart: true`; production was unreachable for about 3 min 20 s until I dispatched the rollback. There is no automatic rollback and no blue/green or `--wait` rollout.
4. **Access and secret exposure.** The security group allows SSH (22) and HTTP (80) from `0.0.0.0/0`; the Docker Hub token with write scope lives in GitHub Secrets; database credentials sit in `/opt/shipfast/.env` (mode 0600) and in GitHub Secrets. None of this is wrong for a lab, but production should use SSM Session Manager (no open SSH), OIDC instead of long-lived cloud credentials, and a secret manager or at least scoped, rotatable tokens.
5. **Operational blind spots.** `release.json` is stale after a failed `docker compose up` (it showed the previous tag while broken containers were on disk — I had to read `docker compose ps` during the incident); there are no alerts, no centralised logs and no metrics dashboard; monitoring was the unstarted bonus part.
6. **Supply chain.** Base images are pinned by tag, not by digest; there is no vulnerability scan (Trivy) or SBOM; the convenience `latest` tag is still pushed alongside the SHA tags and could be misused by a careless manual `docker run`.

### 8.5 What I would improve in the next week

* **Day 1–2 — close the obvious gaps:** put TLS in front of Nginx (Caddy with automatic Let's Encrypt or an ACM certificate on an ALB), switch to `APP_ENV=production` + `SESSION_COOKIE_SECURE=true`, restrict port 22 to my IP or move to SSM Session Manager.
* **Day 2–3 — zero-downtime and automatic rollback:** record the previous good tag in `release.json`/`.env`, run `docker compose up -d --wait`, and add an `if: failure()` step that re-dispatches the last healthy tag automatically (or go blue/green on two hosts behind an ALB). Re-run the Q4.1 drill to prove the site never goes down.
* **Day 3–4 — observability:** add Loki + Grafana for container logs and Prometheus + cAdvisor + Grafana for metrics on a slightly larger instance (`t3.small`), with alerts for container restarts, health failures and disk usage.
* **Day 5 — data protection:** nightly `pg_dump` to S3 with a tested restore, and an EBS snapshot schedule for the volume.
* **Day 6–7 — supply chain and cost:** pin base images by digest, add Trivy image scanning to CI, drop or restrict the `latest` tag, clean up unused Docker Hub tags (`local-dev`, broken `sha-a200f59` kept for audit), and add a Docker Hub pull-through cache or ECR mirror to remove the anonymous-pull rate-limit risk.

---

## 9. Evidence index and visual evidence (screenshots)

### 9.1 Sanitised evidence files in [`docs/evidence/`](docs/evidence)

| File | Contents |
|---|---|
| [`task1-image-sizes.txt`](docs/evidence/task1-image-sizes.txt) | `docker images` + exact byte sizes, baseline vs production, build durations |
| [`task1-nonroot-runtime-check.txt`](docs/evidence/task1-nonroot-runtime-check.txt) | `whoami`/`id` in baseline and production images and running containers, absence of toolchains, image env check, DB process owner |
| [`task2-network-isolation-health.txt`](docs/evidence/task2-network-isolation-health.txt) | Compose health status, port-binding metadata, network membership, reachability tests, healthcheck definitions, HTTP checks |
| [`task2-local-persistence-test.log`](docs/evidence/task2-local-persistence-test.log) | Register → login → CSRF → create task → `down` → `up -d` → task & session still valid |
| [`task2-local-down-v-test.log`](docs/evidence/task2-local-down-v-test.log) | Q2.1 `down -v` test: volume removed, DB re-initialised, old data gone |
| [`task3-ci-run1-no-cache.txt`](docs/evidence/task3-ci-run1-no-cache.txt) | Run 1 (no cache): run metadata, job/step timings, Docker Hub tags, BuildKit timing lines |
| [`task3-ci-run2-cache-populate.txt`](docs/evidence/task3-ci-run2-cache-populate.txt) | Run 2 (cache enabled, cold): timings + cache export evidence |
| [`task3-ci-run3-cache-hit.txt`](docs/evidence/task3-ci-run3-cache-hit.txt) | Run 3 (cache enabled, warm, source-only change): timings + `CACHED` layers |
| [`task3-dockerhub-sha-tags.txt`](docs/evidence/task3-dockerhub-sha-tags.txt) | Docker Hub tag listing for both repositories |
| [`task4-failure-drill.txt`](docs/evidence/task4-failure-drill.txt) | Q4.1 broken commit, failed run steps/log excerpt, EC2 state while broken, live endpoint responses, Docker Hub tags after the broken CI run |
| [`task4-rollback-and-restore.txt`](docs/evidence/task4-rollback-and-restore.txt) | Rollback dispatch run (deploys previous SHA tag `sha-dde2669`, no rebuild), post-rollback `release.json`, `docker compose ps`, public endpoint checks |
| [`task4-run6-restore-green.txt`](docs/evidence/task4-run6-restore-green.txt) | Revert commit `35dc03e` pushed to `main` → green Run 6 (validate, build-and-push with warm cache, deploy, smoke test) |
| [`screenshots/`](docs/evidence/screenshots) | Visual evidence: 12 PNG screenshots (CI/CD green, failed drill, rollback, Docker Hub tags, live app + health, EC2 `docker ps` / `docker images`, GitHub repo + rendered Mermaid diagrams) — embedded in section 9.2 |
| [`task5-ec2-runtime-measurements.txt`](docs/evidence/task5-ec2-runtime-measurements.txt) | `free -h`, `df -h`, `docker stats --no-stream`, `docker ps`, `docker images`, `docker compose ps`, `docker system df`, `ss -tln`, `release.json`, public checks, Q3.1 identification timing |
| [`task5-module4-manual-runbook-baseline.txt`](docs/evidence/task5-module4-manual-runbook-baseline.txt) | Objective facts about the old Module 4 manual runbook (no recorded deployment timing) |
| [`secrets-audit.txt`](docs/evidence/secrets-audit.txt) | Step 9 audit: secret-value and pattern scan over working files + full Git history, `.env` ignore check, immutable tag check, secret names, commit list |
| [`aws-teardown.txt`](docs/evidence/aws-teardown.txt) | Post-submission AWS teardown in `ap-southeast-2`: pre-teardown inventory, termination of the EC2 instance, deletion of the root EBS volume, release of the Elastic IP, deletion of the Security Group and key pair, and post-teardown verification showing zero billable Module 10 resources remain |

### 9.2 Visual evidence — captured screenshots (`docs/evidence/screenshots/`)

All screenshots below were captured on 2026-12-19 from the real public pages and the real EC2 production host: browser screenshots were taken with headless Chromium against the live URLs, and the terminal images render verbatim `docker` / `curl` output captured over SSH from `13.236.223.72` at the time of capture. Every file is a PNG larger than 50 KB, was inspected visually, and contains **no credentials, tokens or private keys** (the public application login page is shown empty; no secrets are ever printed by the deploy scripts).

| # | Screenshot file | Source / what it proves |
|---|---|---|
| 1 | [`01-ci-cd-success.png`](docs/evidence/screenshots/01-ci-cd-success.png) | **Run 6** (`50514896977`) — full green pipeline: `validate` 25 s, `build-and-push` 1 m 24 s, `deploy` 51 s, total 3 m 1 s |
| 2 | [`02-q4-1-failed-pipeline.png`](docs/evidence/screenshots/02-q4-1-failed-pipeline.png) | **Run 4** (`50514184447`) — CI green, `deploy` red, annotation *"Process completed with exit code 1."* |
| 2b | [`02b-q4-1-failed-deploy-job.png`](docs/evidence/screenshots/02b-q4-1-failed-deploy-job.png) | Run 4 deploy job detail — step 8 *"Pull SHA-tagged images and recreate stack on EC2"* failed at the Compose health gate; steps 9–11 (health gate, smoke test, prune) skipped |
| 3 | [`03-q4-1-rollback-success.png`](docs/evidence/screenshots/03-q4-1-rollback-success.png) | **Run 5** (`50514730903`) — `workflow_dispatch` rollback: validate/build skipped, deploy green (44 s) |
| 4 | [`04-dockerhub-backend-tags.png`](docs/evidence/screenshots/04-dockerhub-backend-tags.png) | Docker Hub `hredoy404x/shipfast-backend` tags — immutable `sha-<7>` and `sha-<40>` tags for every commit |
| 5 | [`05-dockerhub-frontend-tags.png`](docs/evidence/screenshots/05-dockerhub-frontend-tags.png) | Docker Hub `hredoy404x/shipfast-frontend` tags — immutable `sha-*` tags (`latest` alongside SHA, plus the noted early `local-dev` tag) |
| 6 | [`06-live-app-ec2.png`](docs/evidence/screenshots/06-live-app-ec2.png) | Live application at `http://13.236.223.72/` — Nexora sign-in UI served by the EC2 stack (empty form, no credentials) |
| 6b | [`06b-live-health-endpoints.png`](docs/evidence/screenshots/06b-live-health-endpoints.png) | Live `curl -i` of `/healthz` → `200 healthy` and `/ready` → `200 {"status":"ready","service":"nexora-api"}` |
| 7 | [`07-ec2-docker-ps.png`](docs/evidence/screenshots/07-ec2-docker-ps.png) | Real SSH capture on EC2: `docker compose ps` and `docker ps` — all three containers `Up … (healthy)` on `sha-35dc03e`; only frontend publishes port 80 |
| 8 | [`08-ec2-docker-images.png`](docs/evidence/screenshots/08-ec2-docker-images.png) | Real SSH capture on EC2: `docker images` (backend **26.6 MB** disk / 7.71 MB content, frontend **82 MB** / 23.2 MB) and `docker system df` |
| 9 | [`09-github-repo-overview.png`](docs/evidence/screenshots/09-github-repo-overview.png) | GitHub repository page — Public badge, description, 9 topics, MIT license, README header/tables and both Mermaid diagrams rendered |
| 9b | [`09b-readme-mermaid-diagrams.png`](docs/evidence/screenshots/09b-readme-mermaid-diagrams.png) | Close-up of the rendered Mermaid runtime-topology and CI/CD pipeline diagrams on GitHub |

#### 9.2.1 Full green CI/CD run — Run #6 (`50514896977`, final code commit `35dc03e`)

This is the complete three-job pipeline for the final code state: `validate` (lint, 29 Vitest tests, `cargo fmt --check`), `build-and-push` (both images to Docker Hub with immutable SHA tags, warm GHA cache) and `deploy` (SSH pull of the exact SHA images, health gate, external smoke test, prune) — all green. ([Run URL](https://github.com/arifuzzaman-hredoy/DevOps-Module-10-Assignment/actions/runs/50514896977))

![Full green CI/CD Run #6 — validate, build-and-push and deploy all successful](docs/evidence/screenshots/01-ci-cd-success.png)

#### 9.2.2 Q4.1 — failed deploy run #4 (`50514184447`)

Run #4 shows CI passing while the `deploy` job fails on the deliberately broken commit `a200f59`. The deploy job detail (second image) shows step 8 (*Pull SHA-tagged images and recreate stack on EC2*) failed when Compose's health-gated `depends_on` refused to start the frontend because the backend container was unhealthy; the post-deploy health gate, smoke test and prune steps were skipped. The full Compose error and the production state while broken are in [`task4-failure-drill.txt`](docs/evidence/task4-failure-drill.txt). ([Run URL](https://github.com/arifuzzaman-hredoy/DevOps-Module-10-Assignment/actions/runs/50514184447))

![Failed Q4.1 run #4 — validate and build-and-push succeeded, deploy failed](docs/evidence/screenshots/02-q4-1-failed-pipeline.png)

![Failed deploy job detail — step 8 failed at the Compose health gate](docs/evidence/screenshots/02b-q4-1-failed-deploy-job.png)

#### 9.2.3 Q4.1 — rollback run #5 (`50514730903`)

Pipeline-only rollback via `gh workflow run ci-cd.yml -f rollback_tag=sha-dde2669`: `validate` and `build-and-push` are skipped, only the `deploy` job runs (44 s) and redeploys the previously built `sha-dde2669` images from Docker Hub — all three containers healthy and HTTP 200 again. ([Run URL](https://github.com/arifuzzaman-hredoy/DevOps-Module-10-Assignment/actions/runs/50514730903))

![Rollback Run #5 — validate and build skipped, deploy successful](docs/evidence/screenshots/03-q4-1-rollback-success.png)

#### 9.2.4 Docker Hub — immutable SHA tags

Both repositories show the per-commit immutable tags: `sha-2cef980`, `sha-bdfdc9c`, `sha-dde2669`, `sha-a200f59` (the drill commit, kept for audit) and `sha-35dc03e` (final), each in short `sha-<7>` form for deployment and full 40-character form for traceability, plus the convenience `latest` tag that the deployment pipeline never uses. The frontend repository also shows the early manual `local-dev` tag explained in section 7.3. ([Backend tags](https://hub.docker.com/r/hredoy404x/shipfast-backend/tags) · [Frontend tags](https://hub.docker.com/r/hredoy404x/shipfast-frontend/tags))

![Docker Hub backend tags page showing immutable sha-* tags](docs/evidence/screenshots/04-dockerhub-backend-tags.png)

![Docker Hub frontend tags page showing immutable sha-* tags](docs/evidence/screenshots/05-dockerhub-frontend-tags.png)

#### 9.2.5 Live application and health endpoints on EC2 (`http://13.236.223.72/`)

The live stack served by the frontend container (Nginx on port 80 → backend → PostgreSQL). The sign-in page is the public entry point of the Nexora task manager; the health images show the real HTTP responses from `/healthz` and `/ready` through the same public endpoint. These captures were taken while the host was running; the instance and Elastic IP were torn down afterwards (section 9.4).

![Live ShipFast/Nexora application served from the EC2 public IP](docs/evidence/screenshots/06-live-app-ec2.png)

![Live HTTP health checks — /healthz 200 healthy and /ready 200 ready](docs/evidence/screenshots/06b-live-health-endpoints.png)

#### 9.2.6 EC2 production host — `docker compose ps` and `docker ps`

Verbatim output captured over SSH from the production EC2 host (`ubuntu@ip-172-31-33-16`, `ap-southeast-2`, `t3.micro`): all three containers are `Up … (healthy)` on the final immutable tag `sha-35dc03e`; only the frontend publishes a host port (`0.0.0.0:80->8080/tcp`), while the backend and database show only their internal ports.

![EC2 docker compose ps and docker ps output showing three healthy containers on sha-35dc03e](docs/evidence/screenshots/07-ec2-docker-ps.png)

#### 9.2.7 EC2 production host — `docker images` and `docker system df`

Verbatim `docker images` output on the production EC2 host showing the small multi-stage images (backend **26.6 MB** disk / 7.71 MB compressed content; frontend **82 MB** disk / 23.2 MB content; PostgreSQL 418 MB) next to the single-stage baselines measured in Task 1 (backend 3.45 GB, frontend 1.84 GB). `docker system df` confirms 11 images, 554.1 MB total, and only 40.1 MB reclaimable.

![EC2 docker images and docker system df output showing the small production image sizes](docs/evidence/screenshots/08-ec2-docker-images.png)

#### 9.2.8 GitHub repository overview and rendered Mermaid diagrams

The public repository page shows the **Public** badge, the required description, all 9 topics, the **MIT license**, the README header/deliverables table, and both Mermaid diagrams rendered natively by GitHub (runtime topology and CI/CD pipeline). The close-up shows the two rendered diagrams clearly.

![GitHub repository overview — public, description, topics, MIT license, README header and rendered Mermaid diagrams](docs/evidence/screenshots/09-github-repo-overview.png)

![Rendered Mermaid architecture and CI/CD diagrams in the GitHub README](docs/evidence/screenshots/09b-readme-mermaid-diagrams.png)

---

### 9.3 Step 9 audit summary (full output in [`docs/evidence/secrets-audit.txt`](docs/evidence/secrets-audit.txt))

| Check | Result |
|---|---|
| Secrets in working files or full Git history (`git log -p --all`) | **Clean** — 0 matches for the real Docker Hub PAT, EC2 database password, local `.env` password or EC2 private-key body; 0 pattern hits for `dckr_pat_`, `AKIA…`, `-----BEGIN … PRIVATE KEY-----`, GitHub tokens |
| `.env`, PEM keys, `node_modules`, build output, keystores in the repository | **None** — `.env` and `frontend/node_modules/` are ignored (`.gitignore`); `.env.example` contains placeholders only |
| `latest`-only or mutable image references | **None** — Compose uses `${BACKEND_IMAGE}:${IMAGE_TAG}` / `${FRONTEND_IMAGE}:${IMAGE_TAG}` with required (`:?`) variables; the deploy job accepts only `^sha-[0-9a-f]{7}([0-9a-f]{33})?$`; `deploy-remote.sh` independently refuses `latest`/empty; CI pushes `sha-<7>`, `sha-<40>` and (non-PR only) `latest` |
| GitHub repository metadata | **Public**, description *"Operation Container Shift — Production-ready multi-stage Dockerization and automated GitHub Actions CI/CD pipeline for the ShipFast Ltd. three-tier app on AWS EC2."*, 9 topics (`aws-ec2`, `cicd`, `containerization`, `devops`, `docker`, `docker-compose`, `docker-hub`, `github-actions`, `three-tier-architecture`), license **MIT** (`LICENSE`, detected by GitHub) |
| Branch / pipeline state | Everything pushed to `main`; final code commit `35dc03e` → Run 6 **success** (validate, build-and-push, deploy, health gate, smoke test); rollback = Run 5 (`50514730903`), failed drill = Run 4 (`50514184447`) whose broken commit `a200f59` remains in history (reverted, never force-pushed) |
| GitHub Actions secrets | Exactly the 8 names in section 4.3 — names only, values never printed or committed |
| Live host state (at capture) | `IMAGE_TAG=sha-35dc03e`, all three containers healthy, `/opt/shipfast/.env` mode `600`, public endpoints `/healthz`, `/ready`, `/` → HTTP 200; the host was terminated after evidence capture (section 9.4) |

The README/evidence documentation commits that published this section are docs-only and were pushed with `[skip ci]` so that they do not trigger a redundant rebuild-and-deploy; the latest pipeline run for the application code is Run 6 (`50514896977`, success).

---

### 9.4 Post-submission AWS teardown — zero billable resources remain (`ap-southeast-2`)

Only after all screenshots were captured, inspected, embedded in this README and pushed to `origin/main` (`dfdca51`), the Module 10 AWS resources were removed. Full before/after CLI output is in [`docs/evidence/aws-teardown.txt`](docs/evidence/aws-teardown.txt); teardown ran 2026-12-19 17:49–17:51 UTC in account `210041263845`, region `ap-southeast-2`.

| Resource | Identifier | Action | Verified result |
|---|---|---|---|
| EC2 instance (t3.micro, Ubuntu 24.04, `Project=DevOps-Module-10-Assignment`) | `i-0a8559bcbd455571d` | `terminate-instances` + `wait instance-terminated` (33 s) | State `terminated` (*User initiated 2026-12-19 17:49:50 GMT*) |
| Root EBS volume (20 GB gp3, `DeleteOnTermination=true`) | `vol-02b7154d4eb815606` | Deleted automatically on termination | `describe-volumes` → NotFound; all volumes in region `[]` |
| Elastic IP | `eipalloc-0eaaf68b99e7cd30c` (`13.236.223.72`, `ShipFast-Module10-EIP`) | `release-address` | All addresses in region `[]` |
| Security group | `sg-0c5063302e83dcabc` (`shipfast-module10-sg`) | Verified no ENIs attached, then `delete-security-group` | `{"Return": true}`; only the pre-existing default SG remains |
| EC2 key pair | `shipfast-module10-key` (`key-043b3a32338291fb6`) | `delete-key-pair` | `{"Return": true}`; key pairs in region `[]` |
| Load balancers (ELBv2/classic), NAT gateways, EBS snapshots | — | None existed (inventory) | `[]` before and after |

**Post-teardown verification (all queried after deletion):** non-terminated EC2 instances `[]`; Elastic IPs `[]`; EBS volumes `[]`; ELBv2 / classic load balancers `[]`; NAT gateways `[]`; owned snapshots `[]`; key pairs `[]`; security groups only the default `sg-0e9b354e18267359d`. The pre-existing default VPC (`vpc-0e7790a9ce56b842b`) and its default security group were not touched. **Zero billable Module 10 resources remain running.** The local private key, database password file and temporary Docker Hub credential file were deleted from the workstation afterwards; the temporary Docker Hub PAT (`module10`) can be revoked/rotated independently once grading is complete.

---

## 10. License

[MIT](LICENSE) © 2026 Arifuzzaman Hredoy. Application source originates from the author's Module 4 repository.
