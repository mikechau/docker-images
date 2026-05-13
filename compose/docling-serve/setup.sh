#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"

# 1. macOS on Apple Silicon: ensure Rosetta is installed.
#    The docling-serve-cpu image is amd64-only, so on arm64 Macs Docker Desktop
#    needs Rosetta for fast emulation (vs. the slower QEMU fallback).
if [ "$(uname -s)" = "Darwin" ] && [ "$(uname -m)" = "arm64" ]; then
  if [ ! -x /Library/Apple/usr/share/rosetta/rosetta ]; then
    echo "==> Rosetta not installed; installing (you may be prompted for sudo)"
    softwareupdate --install-rosetta --agree-to-license
  else
    echo "==> Rosetta already installed"
  fi
fi

# 2. Generate .env from .env.example if it doesn't already exist.
if [ -f .env ]; then
  echo "==> .env already exists; leaving it untouched (delete it to regenerate)"
  exit 0
fi

if [ ! -f .env.example ]; then
  echo "ERROR: .env.example missing — run this from compose/docling-serve/" >&2
  exit 1
fi

REDIS_PASSWORD="$(openssl rand -hex 16)"
DOCLING_SERVE_API_KEY="$(openssl rand -hex 32)"

cp .env.example .env
sed -i.bak "s|^REDIS_PASSWORD=$|REDIS_PASSWORD=${REDIS_PASSWORD}|" .env
sed -i.bak "s|^DOCLING_SERVE_API_KEY=$|DOCLING_SERVE_API_KEY=${DOCLING_SERVE_API_KEY}|" .env
rm .env.bak

echo "==> Generated .env with fresh secrets"
echo "    DOCLING_SERVE_API_KEY=${DOCLING_SERVE_API_KEY}"
echo
echo "Next: docker compose up -d"
