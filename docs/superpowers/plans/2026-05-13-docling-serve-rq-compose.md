# docling-serve RQ docker-compose Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Stand up a docker-compose stack for docling-serve in RQ (Redis Queue) mode under `compose/docling-serve/`, mirroring the upstream Kubernetes RQ example but adapted for a local Mac dev box.

**Architecture:** Three services on the default compose bridge network — `redis` (password-protected, appendonly), `api` (HTTP server with API-key auth, UI on), `worker` (RQ pull-loop). The `docling-serve-cpu` image ships with baked-in model weights, so no model-cache volume is required; the only persistent volume is `redis-data` for the RQ queue. Auth is enforced at the HTTP layer; workers only see authenticated jobs.

**Tech Stack:** Docker Compose v2, `redis:8-alpine`, `ghcr.io/docling-project/docling-serve-cpu:v1.18.0`.

**Spec:** `docs/superpowers/specs/2026-05-13-docling-serve-rq-compose-design.md`

**Working directory for all commands:** `/Users/mikechau/workspace/docker-images`

**Note on testing style:** This is infrastructure config, not application code. The "tests" are integration smoke tests: validate compose syntax, bring the stack up, hit the health endpoints, confirm the worker connects to Redis. There is no unit-test layer.

---

## File Structure

| Path | Purpose |
|---|---|
| `compose/docling-serve/.gitignore` | Prevent `.env` from ever being committed. |
| `compose/docling-serve/.env.example` | Documents required + optional env vars; engineer copies to `.env`. |
| `compose/docling-serve/compose.yaml` | The stack: `redis`, `api`, `worker`, two named volumes. |

---

## Task 1: env contract (.gitignore + .env.example)

These two files define the contract for what the engineer (or anyone using this stack) must supply. Doing them first locks the variable names before they're referenced from `compose.yaml`.

**Files:**
- Create: `compose/docling-serve/.gitignore`
- Create: `compose/docling-serve/.env.example`

- [ ] **Step 1: Create `.gitignore`**

Write `compose/docling-serve/.gitignore` with this exact content:

```gitignore
.env
```

- [ ] **Step 2: Create `.env.example`**

Write `compose/docling-serve/.env.example` with this exact content:

```dotenv
# Required: Redis password. Generate one with:
#   openssl rand -hex 16
REDIS_PASSWORD=

# Required: docling-serve API key. Sent on every request as the
# X-Api-Key header. Generate with:
#   openssl rand -hex 32
DOCLING_SERVE_API_KEY=

# Optional: host port that maps to the API container's 5001.
# HOST_PORT=5001

# Optional: log level for both api and worker. Set DEBUG when poking.
# DOCLING_SERVE_LOG_LEVEL=INFO
```

- [ ] **Step 3: Verify the files exist and `.env` is ignored**

Run:
```bash
ls -la compose/docling-serve/
git check-ignore -v compose/docling-serve/.env || echo "NOT IGNORED"
```

Expected output: both `.gitignore` and `.env.example` listed by `ls`. `git check-ignore` should print a line referencing the `.gitignore` file (meaning `.env` IS ignored). The `NOT IGNORED` fallback should NOT appear.

- [ ] **Step 4: Commit**

```bash
git add compose/docling-serve/.gitignore compose/docling-serve/.env.example
git commit -m "Add docling-serve env contract (.gitignore + .env.example)"
```

---

## Task 2: compose.yaml

The full stack. Three services, two named volumes. After writing it, validate the syntax with `docker compose config` — this is the equivalent of "run the test, watch it fail/pass" for YAML.

**Files:**
- Create: `compose/docling-serve/compose.yaml`

- [ ] **Step 1: Write `compose.yaml`**

Write `compose/docling-serve/compose.yaml` with this exact content:

```yaml
services:
  redis:
    image: redis:8-alpine
    command:
      - sh
      - -c
      - 'redis-server --requirepass "$$REDIS_PASSWORD" --appendonly yes'
    environment:
      REDIS_PASSWORD: ${REDIS_PASSWORD:?REDIS_PASSWORD is required (see .env.example)}
    volumes:
      - redis-data:/data
    healthcheck:
      test:
        - CMD-SHELL
        - 'redis-cli -a "$$REDIS_PASSWORD" ping | grep -q PONG'
      interval: 5s
      timeout: 3s
      retries: 10
    restart: unless-stopped

  api:
    image: ghcr.io/docling-project/docling-serve-cpu:v1.18.0
    ports:
      - "${HOST_PORT:-5001}:5001"
    environment:
      UVICORN_HOST: 0.0.0.0
      UVICORN_PORT: "5001"
      DOCLING_SERVE_ENABLE_UI: "true"
      DOCLING_SERVE_API_KEY: ${DOCLING_SERVE_API_KEY:?DOCLING_SERVE_API_KEY is required (see .env.example)}
      DOCLING_SERVE_ENG_KIND: rq
      DOCLING_SERVE_ENG_RQ_REDIS_URL: redis://:${REDIS_PASSWORD}@redis:6379/
      DOCLING_SERVE_LOG_LEVEL: ${DOCLING_SERVE_LOG_LEVEL:-INFO}
    depends_on:
      redis:
        condition: service_healthy
    healthcheck:
      test:
        - CMD-SHELL
        - 'curl -fsS http://localhost:5001/health || exit 1'
      interval: 10s
      timeout: 5s
      retries: 6
      start_period: 30s
    restart: unless-stopped

  worker:
    image: ghcr.io/docling-project/docling-serve-cpu:v1.18.0
    entrypoint: ["docling-serve"]
    command: ["rq-worker"]
    environment:
      DOCLING_SERVE_ENG_KIND: rq
      DOCLING_SERVE_ENG_RQ_REDIS_URL: redis://:${REDIS_PASSWORD}@redis:6379/
      DOCLING_SERVE_LOG_LEVEL: ${DOCLING_SERVE_LOG_LEVEL:-INFO}
    depends_on:
      redis:
        condition: service_healthy
    restart: unless-stopped

volumes:
  redis-data:
```

**Why the `$$` escapes:** Compose interpolates `${VAR}` itself before handing the YAML to Docker. To pass a literal `$VAR` string into the container so the *container's* shell expands it (e.g., for `redis-server --requirepass`), you double the dollar sign. Without `$$`, redis would receive the literal string `${REDIS_PASSWORD}` as its password.

**Why `:?` on required vars:** Compose will refuse to start with a clear error message if `REDIS_PASSWORD` or `DOCLING_SERVE_API_KEY` are unset, instead of silently using empty strings.

**Why `entrypoint` + `command` split on the worker:** The image's default `ENTRYPOINT` is `docling-serve`. Combining into `command: ["docling-serve", "rq-worker"]` would produce `docling-serve docling-serve rq-worker`. Splitting matches the upstream k8s `command: ["docling-serve"], args: ["rq-worker"]` pattern.

- [ ] **Step 2: Validate compose syntax (without `.env`, expect required-var errors)**

Run from the repo root:
```bash
cd /Users/mikechau/workspace/docker-images
docker compose --project-directory compose/docling-serve config 2>&1 | head -20
```

Expected: an error mentioning `REDIS_PASSWORD is required` (because no `.env` exists yet). This proves the `:?` guards are wired correctly.

- [ ] **Step 3: Validate compose syntax with a temporary `.env`**

```bash
cd /Users/mikechau/workspace/docker-images/compose/docling-serve
cp .env.example .env
# Fill placeholder values just for syntax validation
sed -i.bak 's/^REDIS_PASSWORD=$/REDIS_PASSWORD=placeholder_for_syntax_check/' .env
sed -i.bak 's/^DOCLING_SERVE_API_KEY=$/DOCLING_SERVE_API_KEY=placeholder_for_syntax_check/' .env
rm .env.bak
docker compose config > /dev/null && echo "OK: compose.yaml is valid"
```

Expected: `OK: compose.yaml is valid`. No errors.

- [ ] **Step 4: Confirm `.env` is still gitignored**

```bash
cd /Users/mikechau/workspace/docker-images
git status --porcelain compose/docling-serve/
```

Expected: only `compose/docling-serve/compose.yaml` shows as untracked (or modified). `.env` MUST NOT appear. If it does, stop — the `.gitignore` is broken.

- [ ] **Step 5: Commit**

```bash
cd /Users/mikechau/workspace/docker-images
git add compose/docling-serve/compose.yaml
git commit -m "Add docling-serve RQ docker-compose stack"
```

---

## Task 3: end-to-end smoke test

Bring the stack up against real generated secrets, confirm api becomes healthy, confirm worker connects to Redis, then tear down. This is the real "did it work?" check.

**Files:**
- No new files. Uses the `.env` created during Task 2 step 3 (still in place, still gitignored).

- [ ] **Step 1: Replace placeholder secrets with real ones**

```bash
cd /Users/mikechau/workspace/docker-images/compose/docling-serve
REDIS_PW="$(openssl rand -hex 16)"
API_KEY="$(openssl rand -hex 32)"
sed -i.bak "s|^REDIS_PASSWORD=.*|REDIS_PASSWORD=${REDIS_PW}|" .env
sed -i.bak "s|^DOCLING_SERVE_API_KEY=.*|DOCLING_SERVE_API_KEY=${API_KEY}|" .env
rm .env.bak
echo "API_KEY=${API_KEY}"  # echo so the next steps can use it
```

Expected: a line like `API_KEY=<64 hex chars>`. Save this value — you'll use it for the curl call.

- [ ] **Step 2: Bring the stack up**

```bash
cd /Users/mikechau/workspace/docker-images/compose/docling-serve
docker compose up -d
docker compose ps
```

Expected: `redis`, `api`, and `worker` all listed. `redis` should be `healthy` quickly. `api` may show `starting` or `healthy`.

- [ ] **Step 3: Wait for the api to become healthy (up to 90s)**

```bash
cd /Users/mikechau/workspace/docker-images/compose/docling-serve
for i in $(seq 1 18); do
  status=$(docker compose ps --format json api | python3 -c 'import sys,json; print(json.loads(sys.stdin.read()).get("Health",""))' 2>/dev/null || echo "")
  echo "attempt $i: api health = ${status:-unknown}"
  [ "$status" = "healthy" ] && break
  sleep 5
done
```

Expected: within ~90 seconds, prints `api health = healthy`. If it never goes healthy, run `docker compose logs api` and stop — investigate before continuing.

- [ ] **Step 4: Hit `/health` directly**

```bash
curl -fsS http://localhost:5001/health
```

Expected: `{"status":"ok"}`

- [ ] **Step 5: Confirm worker connected to Redis (check logs)**

```bash
cd /Users/mikechau/workspace/docker-images/compose/docling-serve
docker compose logs worker | tail -30
```

Expected: log lines from `rq.worker` indicating it registered and is listening on a queue (look for `Worker rq:worker:...` or `Listening on default...`). Crucially: NO connection-refused or auth-failed errors against Redis.

- [ ] **Step 6: Submit an async conversion to verify the RQ round-trip**

Uses the `API_KEY` from step 1. The arxiv URL is the docling project's own paper — small, public, stable.

```bash
API_KEY="<paste the value echoed in step 1>"
TASK=$(curl -fsS -X POST http://localhost:5001/v1/convert/source/async \
  -H "X-Api-Key: ${API_KEY}" \
  -H "Content-Type: application/json" \
  -d '{"sources":[{"kind":"http","url":"https://arxiv.org/pdf/2206.01062"}],"options":{"to_formats":["md"]}}')
echo "submit response: ${TASK}"
TASK_ID=$(echo "${TASK}" | python3 -c 'import sys,json; print(json.loads(sys.stdin.read())["task_id"])')
echo "task_id=${TASK_ID}"
```

Expected: `submit response:` shows a JSON body containing `task_id` (and likely `task_status`). `task_id=<uuid-or-string>` printed below.

If you get a `401` or `403`, the API key isn't matching — verify `.env` was actually picked up (`docker compose exec api env | grep API_KEY`).

If you get a connection error, the api isn't listening yet — re-run step 3.

- [ ] **Step 7: Poll task status until success or timeout (up to 5 min)**

```bash
for i in $(seq 1 30); do
  STATUS=$(curl -fsS -H "X-Api-Key: ${API_KEY}" "http://localhost:5001/v1/status/poll/${TASK_ID}" | python3 -c 'import sys,json; print(json.loads(sys.stdin.read()).get("task_status","?"))')
  echo "attempt $i: ${STATUS}"
  [ "$STATUS" = "success" ] && break
  [ "$STATUS" = "failure" ] && { echo "JOB FAILED"; docker compose logs worker | tail -50; break; }
  sleep 10
done
```

Expected: eventually prints `success`. Models are baked into the image, so the first job completes in seconds (no download). Job time is dominated by the URL fetch + conversion.

If you see `failure`, the worker logs printed afterward should explain why.

- [ ] **Step 8: Tear down (keep volumes so the next run is fast)**

```bash
cd /Users/mikechau/workspace/docker-images/compose/docling-serve
docker compose down
docker volume ls | grep docling-serve
```

Expected: containers stopped and removed; the `docling-serve_redis-data` volume still present (it's the only one — models live in the image).

- [ ] **Step 9: Final guard — make sure no `.env` snuck into git**

```bash
cd /Users/mikechau/workspace/docker-images
git status --porcelain compose/docling-serve/
```

Expected: clean (no untracked or modified files in `compose/docling-serve/`). The `.env` you created lives only on disk and is ignored.

- [ ] **Step 10: Nothing to commit**

This task only verifies — no code changes. Do not commit.

---

## Smoke-test correction (applied to plan after Task 3)

The original plan and spec specified a named `models` volume mounted at `/models` on both api and worker, with `DOCLING_SERVE_ARTIFACTS_PATH=/models`. The smoke test surfaced this as a bug: the `docling-serve-cpu` image (6.7 GB) ships with baked-in model weights at its default `DOCLING_SERVE_ARTIFACTS_PATH`, and the docling library treats any *non-empty* `DOCLING_SERVE_ARTIFACTS_PATH` as "models are pre-populated here — skip download." Mounting an empty named volume produces a false positive: docling sees a directory, skips the download, then crashes with `FileNotFoundError` on the first conversion request.

**Fix (committed as `14573f5`):** remove `DOCLING_SERVE_ARTIFACTS_PATH` and the `models` volume/mount from both services. Use the image's baked-in defaults.

The plan and spec have been edited to match the as-built reality. Verified end-to-end during Task 3.

## Self-review notes

- **Spec coverage:** All four spec sections (file layout, services, volumes, env vars) are produced by Task 1 + Task 2. Operations section in the spec is exercised by Task 3.
- **Required-vs-optional vars:** Compose `:?` guards match `.env.example`'s "Required" comments.
- **Worker command split:** Task 2 step 1 uses `entrypoint` + `command` exactly as called out in the spec.
- **No placeholders:** every step has either complete file content or a concrete shell command with expected output.
- **No README:** the spec explicitly excluded one; this plan does not add it back.
