#!/usr/bin/env bash
# Builds the page, serves it, and lets Bombadil explore it.
#
#   ./run.sh [TIME_LIMIT] [more bombadil options]
#
# BOMBADIL is the bombadil binary (default: `bombadil` on the PATH), DART the
# dart executable. Traces go to ../build/traces.
set -euo pipefail
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$here/.."
limit="${1:-1m}"; shift || true
mkdir -p build/traces
"${DART:-dart}" compile js -O1 -o build/main.js web/main.dart >/dev/null
cp web/index.html build/
port="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1])')"
python3 -m http.server "$port" --bind 127.0.0.1 --directory build >/dev/null 2>&1 &
server=$!
trap 'kill $server' EXIT
sleep 1
"${BOMBADIL:-bombadil}" browser test --headless --time-limit "$limit" \
  --output-path "build/traces/$(date +%Y%m%d-%H%M%S)-$$" "$@" \
  "http://127.0.0.1:$port/index.html" "$here/hive.spec.ts"
