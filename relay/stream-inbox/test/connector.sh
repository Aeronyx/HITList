#!/bin/bash
# Proves HITList's connector for a Claude account (brief 221) on this Mac, with no Cloudflare, Apple or Claude account:
# the relay runs under `wrangler dev --local` from a folder of its own with test secrets, a pretend Claude
# (test/fake-claude.mjs) signs in and speaks MCP, a pretend HITList (test/fake-device.mjs) holds the devices' sockets, and
# a pretend Apple (test/fake-stream.mjs) takes the wake-ups. test/connector-checks.mjs has the checks. The relay's clock is
# moved and its waits are shortened by a door that only opens under RELAY_TEST_MODE; nothing here sleeps for minutes.
#
#   relay/stream-inbox/test/connector.sh                       # ports 8820 to 8824
#   CONNECTOR_TEST_PORT=8920 relay/stream-inbox/test/connector.sh
#   ONLY="tokens|the copy" relay/stream-inbox/test/connector.sh   # the sections whose names match
#   KEEP_LOGS=/some/folder relay/stream-inbox/test/connector.sh   # what the two relays logged, kept there
#
# Two relays run side by side: the second is left alone for a while, to see that an open socket costs nothing, and is
# then started again with a new inbox key.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
DIR="$(cd "$HERE/.." && pwd)"
PORT="${CONNECTOR_TEST_PORT:-8820}"
APPLE_PORT=$((PORT + 2))
REST_PORT=$((PORT + 3))
PORTS="$PORT $((PORT + 1)) $APPLE_PORT $REST_PORT $((REST_PORT + 1))"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/connector-test.XXXXXX")"
pids=()

for tool in wrangler node openssl curl lsof; do
  command -v "$tool" >/dev/null || { echo "connector.sh needs $tool." >&2; exit 2; }
done
for port in $PORTS; do
  if lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1; then
    echo "Port $port is in use: set CONNECTOR_TEST_PORT to another." >&2
    exit 2
  fi
done

# stop PORT…: what listens there (all of it was started here: the ports were free). wrangler itself goes first: it would
# start its workerd again.
stop() {
  local port
  for port in "$@"; do [ -f "$WORK/$port.pid" ] && kill "$(cat "$WORK/$port.pid")" 2>/dev/null; done
  for port in "$@"; do lsof -nP -t -iTCP:"$port" -sTCP:LISTEN 2>/dev/null | xargs kill 2>/dev/null; done
  for port in "$@"; do
    for _ in $(seq 1 50); do lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1 || break; /bin/sleep 0.2; done
  done
}
cleanup() {
  for pid in ${pids[@]+"${pids[@]}"}; do kill "$pid" 2>/dev/null; done
  stop $PORTS
  wait 2>/dev/null
  case "$WORK" in */connector-test.*) rm -r "$WORK" ;; esac
}
trap cleanup EXIT
trap 'exit 130' INT TERM

KEY="$(openssl rand -hex 32)"
openssl ecparam -name prime256v1 -genkey -noout -out "$WORK/ec.pem" 2>/dev/null
openssl pkcs8 -topk8 -nocrypt -in "$WORK/ec.pem" -out "$WORK/apns.p8"
openssl ec -in "$WORK/ec.pem" -pubout -out "$WORK/apns.pub" 2>/dev/null

# relay_folder NAME KEY: the relay's code, with test secrets.
relay_folder() {
  mkdir -p "$WORK/$1"
  cp "$DIR/worker.js" "$DIR/connector.js" "$DIR/icon.js" "$DIR/wrangler.toml" "$WORK/$1/"
  {
    echo "INBOX_KEY=$2"
    echo "STREAM_MCP_URL=http://127.0.0.1:$APPLE_PORT/mcp"
    echo "APNS_KEY=\"$(awk 'BEGIN { ORS = "\\n" } { print }' "$WORK/apns.p8")\""
    echo "APNS_KEY_ID=TESTKEY123"
    echo "APNS_TEAM_ID=TESTTEAM01"
    echo "APNS_HOST=http://127.0.0.1:$APPLE_PORT/production"
    echo "APNS_SANDBOX_HOST=http://127.0.0.1:$APPLE_PORT/sandbox"
    echo "RELAY_TEST_MODE=1"
  } > "$WORK/$1/.dev.vars"
}
# start_relay NAME PORT: that folder's relay, its state kept beside it.
start_relay() {
  (cd "$WORK/$1" && WRANGLER_SEND_METRICS=false exec wrangler dev --local --ip 127.0.0.1 --port "$2" \
    --inspector-port $(($2 + 1)) --persist-to "$WORK/state-$1" --show-interactive-dev-session=false) >> "$WORK/$1.log" 2>&1 &
  echo $! > "$WORK/$2.pid"
}
wait_for() { # wait_for URL WHAT LOG
  for _ in $(seq 1 240); do curl -fsS "$1" >/dev/null 2>&1 && return 0; /bin/sleep 0.5; done
  echo "$2 didn't start. It said:" >&2
  tail -30 "$3" >&2
  exit 1
}

relay_folder main "$KEY"
relay_folder rest "$KEY"
node "$HERE/fake-stream.mjs" "$APPLE_PORT" "$WORK/apns.pub" TESTKEY123 TESTTEAM01 > "$WORK/apple.log" 2>&1 &
pids+=($!)
start_relay main "$PORT"
start_relay rest "$REST_PORT"
wait_for "http://127.0.0.1:$APPLE_PORT/__fake/log" "The pretend Apple" "$WORK/apple.log"
wait_for "http://127.0.0.1:$PORT/" "The relay" "$WORK/main.log"
wait_for "http://127.0.0.1:$REST_PORT/" "The second relay" "$WORK/rest.log"

# checks PART PORT KEY: one part of the checks against one relay.
checks() {
  RELAY="http://127.0.0.1:$2" APPLE="http://127.0.0.1:$APPLE_PORT" INBOX_KEY="$3" WORK="$WORK" ONLY="${ONLY:-}" \
    node "$HERE/connector-checks.mjs" "$1"
}
{
  checks rest "$REST_PORT" "$KEY"
  stop "$REST_PORT" $((REST_PORT + 1))
  NEW_KEY="$(openssl rand -hex 32)"
  relay_folder rest "$NEW_KEY"
  start_relay rest "$REST_PORT"
  wait_for "http://127.0.0.1:$REST_PORT/" "The second relay" "$WORK/rest.log"
  checks new-key "$REST_PORT" "$NEW_KEY"
} > "$WORK/rest.out" 2>&1 &
rest=$!
checks main "$PORT" "$KEY" | tee "$WORK/main.out"
wait "$rest"
cat "$WORK/rest.out"

# Nothing of a task, a token or a code may be in a log line: every one the checks used is in secrets.txt.
echo "▸ the relay's own log"
{
  if [ ! -s "$WORK/secrets.txt" ]; then echo "  ✘ the checks left nothing to look for"
  elif cat "$WORK/main.log" "$WORK/rest.log" | grep -qF -f "$WORK/secrets.txt"; then
    echo "  ✘ a task's words, a token or a code is in a log line"
  else echo "  ✔ no task's words, no token and no code in any line ($(sort -u "$WORK/secrets.txt" | wc -l | tr -d ' ') looked for)"; fi
  # What the checks bring about themselves: the relay's object ended by the test door ("test"), the one call of Claude's that
  # was on its way then, and five sets of tools that can't be read.
  noted="$(cat "$WORK/main.log" "$WORK/rest.log" | grep -iE 'uncaught|unhandled|never generate a response|connector: ' | grep -vE 'Error: test')"
  expected=$'connector: /mcp: Error\n'"$(printf 'connector: tools that can.t be read: ignored\n%.0s' 1 2 3 4 5)"
  if [ -n "${ONLY:-}" ] || [ "$(printf '%s\n' "$noted" | grep -oE "connector: .*(Error|ignored)" | sed "s/can't/can.t/" | sort)" = "$(printf '%s\n' "$expected" | sort)" ]; then
    echo "  ✔ no error but the ones the checks bring about"
  else
    echo "  ✘ no error but the ones the checks bring about"
    printf '%s\n' "$noted" | head -20
  fi
} | tee "$WORK/log.out"

[ -n "${KEEP_LOGS:-}" ] && cp "$WORK/main.log" "$WORK/rest.log" "$KEEP_LOGS/"
passed=$(cat "$WORK"/*.out | grep -c '^  ✔')
failed=$(cat "$WORK"/*.out | grep -c '^  ✘')
echo
echo "$passed passed, $failed failed"
# Each part must have come to its end, too.
[ "$failed" = 0 ] && [ "$(cat "$WORK"/*.out | grep -c '^(end of ')" = 3 ]
