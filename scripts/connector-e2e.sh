#!/bin/bash
# HITList's connector for a Claude account, whole, on this Mac (round 42): the real relay (`wrangler dev --local`, from a folder
# of its own, with a key made here), HITList's real side (its socket and its tools, over a demo store in memory, in the hosted
# test ConnectorEndToEndTests), and a pretend Claude (relay/stream-inbox/test/fake-claude.mjs) that signs in with the code
# HITList shows and asks. Nothing leaves this Mac, and no account, no real task and no real relay is touched.
#
#   scripts/connector-e2e.sh                  # builds the tests, then scripts/connector-e2e.mjs has the checks
#   NO_BUILD=1 scripts/connector-e2e.sh       # the tests are built already
#   AWAY=1 scripts/connector-e2e.sh           # then HITList goes away and comes back (a minute more)
#   IDLE=75 scripts/connector-e2e.sh          # and a socket that is quiet for so many seconds
#   HOLD=600 scripts/connector-e2e.sh         # no checks: shows a code and stays open for ten minutes, to try things by hand
#   GROWN=1 …                                 # a store grown for years instead of the demo week
#   E2E_PORT=8840 …                           # another port than 8830 (it takes the next one too)
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RELAY="$ROOT/relay/stream-inbox"
PORT="${E2E_PORT:-8830}"
DERIVED="${DERIVED:-$ROOT/build.noindex/dd}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/connector-e2e.XXXXXX")"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
SECONDS_OPEN="${HOLD:-300}"
app=""

for tool in wrangler node openssl curl lsof; do
  command -v "$tool" >/dev/null || { echo "connector-e2e.sh needs $tool." >&2; exit 2; }
done
for port in "$PORT" $((PORT + 1)); do
  lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1 && { echo "Port $port is in use: set E2E_PORT to another." >&2; exit 2; }
done

cleanup() {
  [ -n "$app" ] && stop_app
  [ -f "$WORK/relay.pid" ] && kill "$(cat "$WORK/relay.pid")" 2>/dev/null
  # What listens there was started here: the ports were free.
  for port in "$PORT" $((PORT + 1)); do lsof -nP -t -iTCP:"$port" -sTCP:LISTEN 2>/dev/null | xargs kill 2>/dev/null; done
  wait 2>/dev/null
  [ -n "${KEEP_LOGS:-}" ] && cp "$WORK"/*.log "$KEEP_LOGS/"
  case "$WORK" in */connector-e2e.*) rm -r "$WORK" ;; esac
}
trap cleanup EXIT
trap 'exit 130' INT TERM

xcode() { # xcode ACTION: the one hosted test
  xcodebuild "$1" -project "$ROOT/HITList.xcodeproj" -scheme HITList -destination 'platform=macOS' -derivedDataPath "$DERIVED" \
    -allowProvisioningUpdates -only-testing:HITListTests/ConnectorEndToEndTests
}
if [ -z "${NO_BUILD:-}" ]; then
  xcode build-for-testing > "$WORK/build.log" 2>&1 || { grep -E 'error:' "$WORK/build.log" | head -20 >&2; exit 1; }
fi

KEY="$(openssl rand -hex 32)"
mkdir -p "$WORK/relay"
cp "$RELAY/worker.js" "$RELAY/connector.js" "$RELAY/icon.js" "$RELAY/wrangler.toml" "$WORK/relay/"
echo "INBOX_KEY=$KEY" > "$WORK/relay/.dev.vars"
(cd "$WORK/relay" && WRANGLER_SEND_METRICS=false exec wrangler dev --local --ip 127.0.0.1 --port "$PORT" \
  --inspector-port $((PORT + 1)) --persist-to "$WORK/state" --show-interactive-dev-session=false) > "$WORK/relay.log" 2>&1 &
echo $! > "$WORK/relay.pid"
for _ in $(seq 1 120); do curl -fsS "http://127.0.0.1:$PORT/" >/dev/null 2>&1 && break; /bin/sleep 0.5; done
curl -fsS "http://127.0.0.1:$PORT/" >/dev/null 2>&1 || { echo "The relay didn't start:" >&2; tail -20 "$WORK/relay.log" >&2; exit 1; }

export TEST_RUNNER_HITLIST_STORE_SUFFIX=e2e TEST_RUNNER_HITLIST_RELAY_LINK="http://127.0.0.1:$PORT/#$KEY"
export TEST_RUNNER_HITLIST_RELAY_SECONDS="$SECONDS_OPEN"
[ -n "${GROWN:-}" ] && export TEST_RUNNER_HITLIST_RELAY_GROWN=1
[ -n "${MAY_NOT:-}" ] && export TEST_RUNNER_HITLIST_RELAY_MAY_NOT=1
[ -n "${COPY:-}${AWAY:-}" ] && export TEST_RUNNER_HITLIST_RELAY_COPY=1
start_app() { # until it shows a code
  : > "$WORK/app.log"
  xcode test-without-building >> "$WORK/app.log" 2>&1 &
  app=$!
  for _ in $(seq 1 240); do grep -q '^E2E CODE' "$WORK/app.log" && break; kill -0 "$app" 2>/dev/null || break; /bin/sleep 0.25; done
  CODE="$(sed -n 's/^E2E CODE //p' "$WORK/app.log" | head -1)"
  ADDRESS="$(sed -n 's/^E2E ADDRESS //p' "$WORK/app.log" | head -1)"
  if [ -z "$CODE" ] || [ "$CODE" = none ]; then
    echo "HITList never showed a code:" >&2
    grep -E '^E2E|error:' "$WORK/app.log" | head -20 >&2
    exit 1
  fi
}
stop_app() { # the app first, by the number it gave itself: it would outlive the test run that started it
  local host
  host="$(sed -n 's/^E2E PID //p' "$WORK/app.log" | head -1)"
  [ -n "$host" ] && kill -9 "$host" 2>/dev/null
  kill "$app" 2>/dev/null
  wait "$app" 2>/dev/null
  app=""
}
checks() {
  echo "▸ $1"
  ADDRESS="$ADDRESS" CODE="$CODE" LOG="$WORK/app.log" INBOX_KEY="$KEY" RELAY_LOG="$WORK/relay.log" TOKENS="$WORK/tokens.json" \
    node "$ROOT/scripts/connector-e2e.mjs" "$1" || failed=1
}

failed=0
start_app
if [ -n "${HOLD:-}" ]; then
  echo "address $ADDRESS"
  echo "code    $CODE (ten minutes, one use)"
  echo "log     $WORK/app.log"
  wait "$app"
  exit 0
fi
checks week
if [ -n "${AWAY:-}" ]; then
  # The copy follows fifteen seconds after the last change.
  for _ in $(seq 1 60); do
    curl -fsS -H "Authorization: Bearer $KEY" "http://127.0.0.1:$PORT/connector/status" | grep -q '"copy":{' && break
    /bin/sleep 0.5
  done
  stop_app
  checks away
  start_app
  checks back
fi
[ "$failed" = 0 ] && echo && echo "all passed"
exit "$failed"
