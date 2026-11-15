#!/bin/zsh
# Builds the Flutter web app (release) and serves it on http://localhost:5174 with /api forwarded to the backend.
# usage: tool/run_web.sh [backend-url]      default backend: http://localhost:8000
# Why release + proxy: a debug `flutter run -d web-server` page stays blank until a Flutter-attached Chrome connects,
# and calling the backend from another origin needs CORS. Here the page and the API share http://localhost:5174.
set -e
cd "$(dirname "$0")/.."
BACKEND=${1:-http://localhost:8000}
if lsof -nP -iTCP:5174 -sTCP:LISTEN >/dev/null 2>&1; then
  echo "Port 5174 is in use by:"; lsof -nP -iTCP:5174 -sTCP:LISTEN | awk 'NR>1{print "  PID",$2,$1}'
  echo "Stop that process first (kill <PID>) so there is only one server on 5174."; exit 1
fi
flutter build web --release --no-wasm-dry-run --pwa-strategy=none --dart-define=API_BASE=http://localhost:5174
BACKEND=$BACKEND PORT=5174 exec node tool/serve_web.mjs
