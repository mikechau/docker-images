# docling-serve RQ — docker-compose deployment

**Date:** 2026-05-13
**Status:** Approved (design)
**Target:** `compose/docling-serve/`

## Goal

Stand up a local-Mac docker-compose deployment of [docling-serve](https://github.com/docling-project/docling-serve) running its **RQ engine** (Redis Queue), so the API can offload document-conversion work to one or more pull-mode workers. The shape mirrors the upstream Kubernetes RQ example (`docs/deploy-examples/docling-serve-rq-workers.yaml`) so this dev stack doubles as a faithful preview of a production-ish deployment.

## Non-goals

- GPU / CUDA support. CPU-only image (`docling-serve-cpu`) is sufficient for a Mac dev box.
- OpenTelemetry / Prometheus wiring. Can be layered on later.
- Kubernetes manifests, Helm charts, or any non-compose deployment artifact.
- A README inside `compose/docling-serve/`. The `.env.example` and `compose.yaml` are the source of truth.

## File layout

```
compose/docling-serve/
  compose.yaml          # the stack
  .env.example          # checked-in template; copy to .env
  .gitignore            # ignores .env
```

## Services

All three services share the default compose-created bridge network. Service-name DNS (`redis`, `api`, `worker`) is automatic.

### `redis` — `redis:8-alpine`

- Command: `redis-server --requirepass "$$REDIS_PASSWORD" --appendonly yes`
  - The `$$` defers expansion to the container's shell, where `REDIS_PASSWORD` is set from compose env.
- Env: `REDIS_PASSWORD=${REDIS_PASSWORD}`
- Volume: `redis-data:/data` (appendonly persistence so queued/in-flight RQ jobs survive a Redis restart)
- Healthcheck: `redis-cli -a "$$REDIS_PASSWORD" ping` returns `PONG`
- No host port published — internal only.
- `restart: unless-stopped`

### `api` — `ghcr.io/docling-project/docling-serve-cpu:latest`

- Default entrypoint (uvicorn).
- Ports: `${HOST_PORT:-5001}:5001`
- Volume: `models:/models` (shared with `worker`)
- `depends_on: { redis: { condition: service_healthy } }`
- Healthcheck: `curl -fsS http://localhost:5001/health`
  - `/health` (not `/ready`) so the container reports healthy before model download finishes; `/ready` would block forever on cold start until a request triggers the first download.
- Env (see [Environment variables](#environment-variables)).
- `restart: unless-stopped`

### `worker` — same image as `api`

- `entrypoint: ["docling-serve"]`
- `command: ["rq-worker"]`
  - Mirrors the upstream k8s example (`command: ["docling-serve"]`, `args: ["rq-worker"]`). Splitting like this avoids any double-invocation if the image's `ENTRYPOINT` is already `docling-serve`.
- Volume: `models:/models` (shared with `api`)
- `depends_on: { redis: { condition: service_healthy } }`
- No ports, no healthcheck (long-running pull-loop process; Redis liveness is the real signal).
- Env: same as `api` **minus** `UVICORN_*`, `DOCLING_SERVE_ENABLE_UI`, `DOCLING_SERVE_API_KEY` (worker doesn't serve HTTP).
- `restart: unless-stopped`
- Default replica count: 1. Scale with `docker compose up --scale worker=N`.

## Volumes (top-level, named)

| Name | Mounted at | Purpose |
|---|---|---|
| `models` | `/models` on `api` and `worker` | Docling model artifacts. First request triggers download into this volume; both containers share it. Survives `compose down`; wiped only by `compose down -v`. |
| `redis-data` | `/data` on `redis` | Redis appendonly file. Holds RQ job state across restarts. |

## Environment variables

### `.env` (gitignored, copied from `.env.example`)

| Var | Required | Default | Notes |
|---|---|---|---|
| `REDIS_PASSWORD` | yes | — | Generate with `openssl rand -hex 16`. |
| `DOCLING_SERVE_API_KEY` | yes | — | Sent as `X-Api-Key` header on every API request. |
| `HOST_PORT` | no | `5001` | Host port for the API. |
| `DOCLING_SERVE_LOG_LEVEL` | no | `INFO` | `DEBUG` when poking. |

### Per-service env (set in `compose.yaml`)

**`api`:**
- `UVICORN_HOST=0.0.0.0`
- `UVICORN_PORT=5001`
- `DOCLING_SERVE_ENABLE_UI=true`
- `DOCLING_SERVE_API_KEY=${DOCLING_SERVE_API_KEY}`
- `DOCLING_SERVE_ARTIFACTS_PATH=/models`
- `DOCLING_SERVE_ENG_KIND=rq`
- `DOCLING_SERVE_ENG_RQ_REDIS_URL=redis://:${REDIS_PASSWORD}@redis:6379/`
- `DOCLING_SERVE_LOG_LEVEL=${DOCLING_SERVE_LOG_LEVEL:-INFO}`

**`worker`:**
- `DOCLING_SERVE_ARTIFACTS_PATH=/models`
- `DOCLING_SERVE_ENG_KIND=rq`
- `DOCLING_SERVE_ENG_RQ_REDIS_URL=redis://:${REDIS_PASSWORD}@redis:6379/`
- `DOCLING_SERVE_LOG_LEVEL=${DOCLING_SERVE_LOG_LEVEL:-INFO}`

**`redis`:**
- `REDIS_PASSWORD=${REDIS_PASSWORD}`

### Why API key is on `api` but not `worker`

Auth is enforced at the HTTP layer. Workers only consume jobs that have already passed auth on their way into Redis, so they don't need the key.

## Data flow

1. Client `POST`s a conversion request to `api:5001` with `X-Api-Key`.
2. `api` enqueues the job onto Redis via the RQ engine.
3. A `worker` pops the job, loads/uses models from `/models` (shared volume), runs the conversion, writes the result back through RQ.
4. Client polls or retrieves the result via `api`.

## Operations

- **Start:** `cp .env.example .env && # edit .env && docker compose up -d`
- **Scale workers:** `docker compose up -d --scale worker=3`
- **Logs:** `docker compose logs -f api worker`
- **Stop, keep state:** `docker compose down`
- **Stop, wipe state (re-downloads models, drops queue):** `docker compose down -v`

## Open questions / future work

- Add an OTEL collector + Grafana/Prometheus stack as a sibling compose overlay if observability becomes a need.
- Consider a GPU variant (`docling-serve-cu128`) as an opt-in `compose.gpu.yaml` overlay if a Linux+NVIDIA target appears.
- API key is a shared secret in `.env`; if multiple consumers appear, swap for the OAuth-proxy pattern from upstream.
