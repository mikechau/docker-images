# docling-serve (RQ mode) — docker-compose

A local docker-compose deployment of [docling-serve](https://github.com/docling-project/docling-serve) running in Redis Queue (RQ) mode: an HTTP API that offloads document conversion jobs to one or more workers via Redis.

For design rationale and detailed architecture, see the [design spec](../../docs/superpowers/specs/2026-05-13-docling-serve-rq-compose-design.md).

## Prerequisites

- Docker Desktop (macOS) or Docker Engine + Compose v2 (Linux)
- ~10 GB free disk for the docling image (it ships with baked-in models)
- macOS on Apple Silicon: Rosetta — `setup.sh` installs it for you

## Quick start

```bash
cd compose/docling-serve
./setup.sh              # installs Rosetta if needed; generates .env with fresh secrets
docker compose up -d
```

Wait ~30 seconds for the api to become healthy, then:

```bash
docker compose ps
curl http://localhost:5001/health      # {"status":"ok"}
```

The UI is at <http://localhost:5001/>. The API key is in `.env`; pass it as `X-Api-Key` on every request.

## Verify the RQ round-trip

Submit an async conversion of the docling paper:

```bash
API_KEY=$(grep ^DOCLING_SERVE_API_KEY .env | cut -d= -f2)

TASK=$(curl -fsS -X POST http://localhost:5001/v1/convert/source/async \
  -H "X-Api-Key: $API_KEY" \
  -H "Content-Type: application/json" \
  -d '{"sources":[{"kind":"http","url":"https://arxiv.org/pdf/2206.01062"}],"options":{"to_formats":["md"]}}')

TASK_ID=$(echo "$TASK" | python3 -c 'import sys,json; print(json.loads(sys.stdin.read())["task_id"])')

# Poll until success
curl -fsS -H "X-Api-Key: $API_KEY" "http://localhost:5001/v1/status/poll/$TASK_ID"
```

## Common operations

```bash
docker compose up -d --scale worker=3   # scale workers
docker compose logs -f api worker       # tail logs
docker compose down                     # stop, keep the queue
docker compose down -v                  # stop and wipe the Redis queue (models live in the image, never wiped)
```

## Configuration

All configuration lives in `.env` — see [.env.example](./.env.example) for the full list with comments. To rotate secrets, delete `.env` and re-run `./setup.sh`.

## Architecture (one paragraph)

Three services on the default compose bridge network. **api** serves HTTP on `:5001` with API-key auth and the docling UI enabled, enqueuing jobs onto Redis. **worker** runs the docling-serve RQ pull loop against the same Redis (scale with `--scale worker=N`). **redis** is password-protected with appendonly persistence in the `redis-data` named volume. Models are baked into the image (~6.7 GB), so there is no model-cache volume.
