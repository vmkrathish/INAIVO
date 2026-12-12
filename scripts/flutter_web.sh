#!/usr/bin/env bash
# INAIVO canonical Flutter Web launcher. The ONLY supported way to run Flutter Web during development:
#
#     scripts/flutter_web.sh            (from the repository root, any terminal)
#
# It always serves on http://localhost:5180 (the single development origin Render's CORS allows), always calls the production API on Render over
# HTTPS, starts no local backend or database, and stops with a clear message instead of silently picking another port.
# The VS Code launch configuration "Flutter (Chrome) -> production API on Render" uses the same port; apps/mobile/test/web_launch_config_test.dart
# fails if the two, the Render origin in apps/mobile/lib/data/api_client.dart or this script ever disagree.
set -euo pipefail
PORT=5180
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DEVICE="chrome"
PASS=()
while [ $# -gt 0 ]; do
  case "$1" in
    --web-port|--web-port=*)
      echo "INAIVO: the Flutter Web port is fixed at $PORT (Render allows only http://localhost:$PORT). Remove $1 and run again." >&2; exit 2 ;;
    --dart-define=API_BASE=*|--dart-define-from-file|--dart-define-from-file=*)
      echo "INAIVO: Flutter Web must call the production API on Render. Remove $1 (no API_BASE override, no local backend)." >&2; exit 2 ;;
    -d|--device-id)
      [ $# -ge 2 ] || { echo "INAIVO: $1 needs a device name (chrome or web-server)." >&2; exit 2; }
      DEVICE="$2"; shift 2 ;;
    -d=*|--device-id=*) DEVICE="${1#*=}"; shift ;;
    *) PASS+=("$1"); shift ;;
  esac
done
case "$DEVICE" in chrome|edge|web-server) ;; *) echo "INAIVO: this launcher runs Flutter Web only (chrome, edge or web-server), not '$DEVICE'." >&2; exit 2 ;; esac

command -v flutter >/dev/null 2>&1 || { echo "INAIVO: the flutter command was not found on PATH. Install Flutter or add it to PATH." >&2; exit 127; }

OWNER="$(lsof -nP -iTCP:$PORT -sTCP:LISTEN -t 2>/dev/null | head -1 || true)"
if [ -n "$OWNER" ]; then
  echo "INAIVO: port $PORT is already in use by process $OWNER:" >&2
  ps -p "$OWNER" -o pid=,command= 2>/dev/null | cut -c1-200 >&2 || true
  echo "Stop that process (press q in the terminal that runs it) and run this launcher again. Not starting a second session on another port." >&2
  exit 1
fi

cd "$ROOT/apps/mobile"
echo "INAIVO Flutter Web -> http://localhost:$PORT   API: https://inaivo.onrender.com (production, no local backend)"
# INAIVO_FLUTTER_WEB_LAUNCHER lets the scripts/bin/flutter shim recognise this call and not wrap it a second time.
exec env INAIVO_FLUTTER_WEB_LAUNCHER=1 flutter run -d "$DEVICE" --web-port "$PORT" --web-hostname localhost ${PASS[@]+"${PASS[@]}"}
