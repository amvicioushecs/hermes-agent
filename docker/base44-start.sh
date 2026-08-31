#!/usr/bin/env bash
# Base44 dev entrypoint for Hermes Agent.
# Installs deps (idempotent, persisted in the bind-mounted repo), builds the
# web bundle once (so the backend can inject the session token the Vite dev
# server scrapes), then runs the backend on loopback + Vite dev server on
# 0.0.0.0:5173 (host port 3000).
set -e
cd /app

# ── Python dependencies ──────────────────────────────────────────────────────
if [ ! -f .venv/.base44-installed ]; then
  echo "→ Installing Python dependencies (uv sync --extra web)…"
  uv sync --frozen --extra web --no-install-project
  touch .venv/.base44-installed
else
  echo "✓ Python dependencies already installed."
fi

# ── Node dependencies (web workspace only) ───────────────────────────────────
if [ ! -f node_modules/.base44-installed ]; then
  echo "→ Installing web workspace dependencies (npm install)…"
  npm install --workspace web --include-workspace-root \
      --no-audit --no-fund --no-package-lock --legacy-peer-deps
  touch node_modules/.base44-installed
else
  echo "✓ Node dependencies already installed."
fi

# ── Build the web bundle once ────────────────────────────────────────────────
# The backend injects the session token into hermes_cli/web_dist/index.html;
# the Vite dev server scrapes it so /api calls authenticate in dev mode.
if [ ! -f hermes_cli/web_dist/index.html ]; then
  echo "→ Building web UI bundle…"
  npm run build --workspace web
else
  echo "✓ Web UI bundle already built."
fi

# ── Backend (loopback → dashboard auth disabled, token injected) ──────────────
echo "→ Starting Hermes dashboard backend on 127.0.0.1:9119…"
.venv/bin/python -m hermes_cli.main dashboard \
    --host 127.0.0.1 --port 9119 --no-open --skip-build &
BACKEND_PID=$!

# Wait for the backend to serve index.html (token source for Vite).
echo "→ Waiting for backend to become ready…"
ready=0
for i in $(seq 1 120); do
  if curl -sf http://127.0.0.1:9119/ -o /dev/null; then
    echo "✓ Backend ready."
    ready=1
    break
  fi
  if ! kill -0 "$BACKEND_PID" 2>/dev/null; then
    echo "✗ Backend process exited before becoming ready."
    exit 1
  fi
  sleep 1
done
if [ "$ready" -ne 1 ]; then
  echo "✗ Backend did not become ready within 120s."
  exit 1
fi

# ── Vite dev server (foreground, live reload) on 0.0.0.0:5173 ───────────────
echo "→ Starting Vite dev server on 0.0.0.0:5173…"
exec npm run dev --workspace web -- --host 0.0.0.0 --port 5173
