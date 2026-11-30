#!/bin/bash
# Rehearses George's redeploy on this Mac (brief 178), with no Cloudflare or Apple account: the relay of a release
# before (0.9.19's, from git) runs under `wrangler dev --local` with its state kept on disk and is used as George uses
# it (captures by both routes, some acked, one held by a device, some waiting, devices with push tokens, the wake
# words changed, Stream connected); then this checkout's relay starts on the same state; then the older one again (the
# way back). A pretend Stream and a pretend Apple (test/fake-stream.mjs) stay up throughout, as Stream and Apple do.
# Each relay runs from a folder of its own under a temporary one, never this one. Exits non-zero on any failure.
#
#   relay/stream-inbox/test/upgrade.sh                               # the relay on 8789, the pretend Stream on 8791
#   STREAM_INBOX_TEST_PORT=8889 relay/stream-inbox/test/upgrade.sh   # other ports
#   OLD_REF=v0.9.19 relay/stream-inbox/test/upgrade.sh               # the release to upgrade from (the default)
#   NEW_WORKER=/path/to/worker.js relay/stream-inbox/test/upgrade.sh # another relay to upgrade to (this one's, else)
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
DIR="$(cd "$HERE/.." && pwd)"
OLD_REF="${OLD_REF:-v0.9.19}"
NEW_WORKER="${NEW_WORKER:-$DIR/worker.js}"
PORT="${STREAM_INBOX_TEST_PORT:-8789}"
FAKE_PORT=$((PORT + 2))
BASE="http://127.0.0.1:$PORT"
FAKE="http://127.0.0.1:$FAKE_PORT"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/stream-inbox-upgrade.XXXXXX")"
passes=0
failures=0
fake_pid=""
relay_pid=""

for tool in wrangler node openssl curl jq lsof git sqlite3; do
  command -v "$tool" >/dev/null || { echo "upgrade.sh needs $tool." >&2; exit 2; }
done
for port in "$PORT" $((PORT + 1)) "$FAKE_PORT"; do
  if lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1; then
    echo "Port $port is in use: set STREAM_INBOX_TEST_PORT to another." >&2
    exit 2
  fi
done

stop_relay() {
  [ -n "$relay_pid" ] && kill "$relay_pid" 2>/dev/null
  # workerd, wrangler's child, on this run's relay ports only (they were free when it began).
  for port in "$PORT" $((PORT + 1)); do
    lsof -nP -t -iTCP:"$port" -sTCP:LISTEN 2>/dev/null | xargs kill 2>/dev/null
  done
  [ -n "$relay_pid" ] && wait "$relay_pid" 2>/dev/null
  relay_pid=""
  for _ in $(seq 1 50); do
    lsof -nP -iTCP:"$PORT" -sTCP:LISTEN >/dev/null 2>&1 || return 0
    /bin/sleep 0.2
  done
}
cleanup() {
  stop_relay
  [ -n "$fake_pid" ] && kill "$fake_pid" 2>/dev/null
  lsof -nP -t -iTCP:"$FAKE_PORT" -sTCP:LISTEN 2>/dev/null | xargs kill 2>/dev/null
  wait 2>/dev/null
  rm -rf "$WORK"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# The two relays, each in a folder of its own with the same test secrets.
mkdir -p "$WORK/old" "$WORK/new" "$WORK/state"
if ! git -C "$DIR" show "$OLD_REF:relay/stream-inbox/worker.js" > "$WORK/old/worker.js" 2>/dev/null \
   || ! git -C "$DIR" show "$OLD_REF:relay/stream-inbox/wrangler.toml" > "$WORK/old/wrangler.toml" 2>/dev/null; then
  echo "upgrade.sh couldn't read the relay of $OLD_REF from git." >&2
  exit 2
fi
cp "$NEW_WORKER" "$WORK/new/worker.js"
cp "$DIR/wrangler.toml" "$WORK/new/"
SECRET="swh_test_$(openssl rand -hex 16)"
KEY="$(openssl rand -hex 32)"
openssl ecparam -name prime256v1 -genkey -noout -out "$WORK/ec.pem" 2>/dev/null
openssl pkcs8 -topk8 -nocrypt -in "$WORK/ec.pem" -out "$WORK/apns.p8"
openssl ec -in "$WORK/ec.pem" -pubout -out "$WORK/apns.pub" 2>/dev/null
for folder in old new; do
  {
    echo "STREAM_SECRET=$SECRET"
    echo "INBOX_KEY=$KEY"
    echo "STREAM_MCP_URL=$FAKE/mcp"
    echo "APNS_KEY=\"$(awk 'BEGIN { ORS = "\\n" } { print }' "$WORK/apns.p8")\""
    echo "APNS_KEY_ID=TESTKEY123"
    echo "APNS_TEAM_ID=TESTTEAM01"
    echo "APNS_HOST=$FAKE/production"
    echo "APNS_SANDBOX_HOST=$FAKE/sandbox"
  } > "$WORK/$folder/.dev.vars"
done

node "$DIR/test/fake-stream.mjs" "$FAKE_PORT" "$WORK/apns.pub" TESTKEY123 TESTTEAM01 > "$WORK/fake.log" 2>&1 &
fake_pid=$!

# start_relay old|new: that relay on the kept state.
start_relay() {
  (cd "$WORK/$1" && WRANGLER_SEND_METRICS=false exec wrangler dev --local --ip 127.0.0.1 --port "$PORT" \
    --inspector-port $((PORT + 1)) --persist-to "$WORK/state" --test-scheduled --show-interactive-dev-session=false) \
    >> "$WORK/wrangler-$1.log" 2>&1 &
  relay_pid=$!
  for _ in $(seq 1 120); do
    if curl -fsS "$BASE/" >/dev/null 2>&1 && curl -fsS "$FAKE/__fake/log" >/dev/null 2>&1; then return 0; fi
    /bin/sleep 0.5
  done
  echo "The $1 relay didn't start. wrangler said:" >&2
  tail -30 "$WORK/wrangler-$1.log" >&2
  exit 1
}

pass() { passes=$((passes + 1)); echo "  ✔ $1"; }
fail() { failures=$((failures + 1)); echo "  ✘ $1"; [ -n "${2:-}" ] && echo "      $2"; }
req() {
  local method="$1" path="$2" out
  shift 2
  out=$(curl -sS -m 30 -o "$WORK/body" -w '%{http_code}' -X "$method" "$@" "$BASE$path" 2>/dev/null)
  STATUS="${out:-000}"
  BODY=$(cat "$WORK/body" 2>/dev/null)
}
keyed() {
  local method="$1" path="$2"
  shift 2
  req "$method" "$path" -H "Authorization: Bearer $KEY" "$@"
}
expect() {
  local name="$1" want="$2" got
  if [ "$STATUS" != "$want" ]; then fail "$name" "HTTP $STATUS, wanted $want: ${BODY:0:300}"; return; fi
  if [ $# -ge 4 ]; then
    got=$(printf '%s' "$BODY" | jq -c "$3" 2>/dev/null)
    if [ "$got" != "$4" ]; then fail "$name" "$3 is $got, wanted $4"; return; fi
  fi
  pass "$name"
}
check() {
  local got
  got=$(printf '%s' "$2" | jq -c "$3" 2>/dev/null)
  if [ "$got" = "$4" ]; then pass "$1"; else fail "$1" "$3 is $got, wanted $4"; fi
}
file() { printf '%s' "$2" > "$WORK/$1"; echo "$WORK/$1"; }
sign() {
  local t mac
  t=$(date +%s)
  mac=$({ printf '%s.' "$t"; cat "$1"; } | openssl dgst -sha256 -hmac "$SECRET" -hex | awk '{print $NF}')
  printf 't=%s,v1=%s' "$t" "$mac"
}
# say ID TEXT [MORE]: one capture through the webhook, MORE fields after its words.
say() {
  local body="{\"text\":\"$2\",\"interaction_id\":\"$1\"${3:+,$3}}" path
  path=$(file "say-$1.json" "$body")
  req POST /stream -H 'Content-Type: application/json' -H "X-Stream-Signature: $(sign "$path")" --data-binary "@$path"
}
fake() { curl -sS -X POST "$FAKE/__fake/$1" --data-binary "${2:-}" >/dev/null; }
poll() { curl -sS -m 30 "$BASE/__scheduled?cron=*+*+*+*+*" >/dev/null 2>&1; }
claim() { keyed POST /inbox/claim -d "{\"device\":\"$1\"${2:+,\"push\":$2}}"; }
status() { keyed GET /inbox/status; }
token_pushes() { curl -sS "$FAKE/__fake/log" | jq "[.pushes[] | select(.token == \"$1\")] | length"; }
wait_token() { for _ in $(seq 1 25); do [ "$(token_pushes "$1")" -ge "$2" ] && return 0; /bin/sleep 0.2; done; return 1; }
# st WORDS SECONDS [deleted]: one interaction as Stream lists it (2026-11-23: no id).
st() {
  printf '{"requestReceivedAtUnix":%s,"inputText":"%s","outputText":"Noted: %s","noteId":"n-%s","deleted":%s}' \
    "$2" "$1" "$1" "$2" "${3:-false}"
}
# The relay's database, read by sqlite3 with the relay stopped.
db() { sqlite3 -readonly "$(find "$WORK/state" -path '*StreamInbox*' -name '*.sqlite' | head -1)" "$1" 2>&1; }
# A device's state in status, without its clock fields: what a redeploy must keep.
devices_of() { printf '%s' "$1" | jq -c '[.push.byDevice[] | {device, platform, service, refused}] | sort_by(.device)'; }

MAC="aa$(openssl rand -hex 31)"
PHONE="ff$(openssl rand -hex 31)"
mac_push="{\"token\":\"$MAC\",\"environment\":\"development\",\"platform\":\"macOS\"}"
phone_push="{\"token\":\"$PHONE\",\"environment\":\"development\",\"platform\":\"iOS\"}"

echo "▸ $OLD_REF's relay, used as George uses it"
start_relay old
fake interactions "[$(st "A note from before the connection" $(($(date +%s) - 86400)))]"
keyed POST /stream/connect-link
link=$(printf '%s' "$BODY" | jq -r .url)
authorize=$(curl -sS -o /dev/null -w '%{redirect_url}' "$link")
callback=$(curl -sS -o /dev/null -w '%{redirect_url}' "$authorize")
req GET "${callback#"$BASE"}"
expect "Stream connected" 200
/bin/sleep 1
keyed POST /inbox/settings -d '{"onlyStartingWithTask":true,"wakeWords":["task","jarvis"]}'
expect "the rule on, Task and Jarvis chosen" 200 '.settings' '{"onlyStartingWithTask":true,"wakeWords":["task","jarvis"]}'
claim mac-up "$mac_push"
claim iphone-up "$phone_push"
expect "two devices with push tokens" 200 '.push.registered' 'true'
say w-acked "Task, said and acked before the deploy"
claim mac-up "$mac_push"
keyed POST /inbox/ack -d '{"ids":["w-acked"]}'
expect "a webhook capture acked" 200 '.acked' '1'
s1=$(date +%s)
p_acked=$(st "Task, polled and acked before the deploy" "$s1")
fake interactions "[$p_acked]"
poll
claim mac-up "$mac_push"
p_acked_id=$(printf '%s' "$BODY" | jq -r '.items[0].id // ""')
keyed POST /inbox/ack -d "{\"ids\":[\"$p_acked_id\"]}"
expect "a poll's capture acked" 200 '.acked' '1'
say w-held "Jarvis, held by the iPhone"
claim iphone-up "$phone_push"
expect "a capture held by the iPhone, its ack not sent" 200 '[.items[].id]' '["w-held"]'
s2=$(date +%s)
say w-both "Task, said by both routes"
say w-wait "Task, waiting from the webhook" '"reply":"Sure, noted."'
say w-skip "Remember the parking level"
expect "one the rule leaves out" 200 '.status' '"skipped"'
both=$(st "Task, said by both routes" "$s2")
p_wait=$(st "Task, waiting from the poll" "$s2")
gone=$(st "Task, deleted in Stream" "$s2" true)
listing="[$both,$p_wait,$gone,$p_acked]"
fake interactions "$listing"
poll
status
expect "four wait: held, both routes once, the poll's, the webhook's" 200 '.pending' '4'
settings_before=$(printf '%s' "$BODY" | jq -c .settings)
devices_before=$(devices_of "$BODY")
stream_before=$(printf '%s' "$BODY" | jq -c '.stream | {connected, approvedAt}')
check "Stream connected, by the old reader" "$BODY" '.stream.connected' 'true'
stop_relay
bodies_before=$(db "SELECT COUNT(*) FROM captures WHERE body IS NOT NULL")
if [ "${bodies_before:-0}" -gt 0 ] 2>/dev/null; then pass "$OLD_REF kept Stream's bodies ($bodies_before)"
else fail "$OLD_REF kept Stream's bodies" "$bodies_before"; fi

echo "▸ the seconds of the deploy: no relay answers"
req GET /
[ "$STATUS" = 000 ] && pass "the relay is down" || fail "the relay is down" "HTTP $STATUS"
say w-lost "Task, said while the relay was redeployed"
[ "$STATUS" = 000 ] && pass "the webhook's copy can't be delivered (Stream never sends one again)" \
  || fail "the webhook's copy can't be delivered" "HTTP $STATUS"
during=$(st "Task, said while the relay was redeployed" "$(date +%s)")

echo "▸ this relay on the same state"
start_relay new
req GET /
expect "it answers" 200 '.ok' 'true'
status
expect "nothing acked comes back: the same four wait" 200 '.pending' '4'
check "the rule and the wake words as they were" "$BODY" '.settings' "$settings_before"
check "the devices as they were" "$(devices_of "$BODY")" '.' "$devices_before"
check "Stream's sign-in as it was" "$BODY" '.stream | {connected, approvedAt}' "$stream_before"
claim mac-up "$mac_push"
expect "what was unclaimed is handed over, once each" 200 \
  '[.items[] | .text] | sort' '["Task, said by both routes","Task, waiting from the poll","Task, waiting from the webhook"]'
check "not what the iPhone holds" "$BODY" '[.items[].id | select(. == "w-held")]' '[]'
claim iphone-up "$phone_push"
expect "what the iPhone held is still its own, and only that" 200 '[.items[].id]' '["w-held"]'
fake interactions "[$during,$both,$p_wait,$gone,$p_acked]"
poll
status
check "the first poll adds only what was said in the deploy's seconds" "$BODY" '.pending' '5'
check "and Stream's sign-in still works" "$BODY" '.stream | {connected, lastError}' '{"connected":true,"lastError":null}'
poll
status
check "polled again: nothing new" "$BODY" '.pending' '5'
claim mac-up "$mac_push"
check "the capture said in the deploy's seconds, once" "$BODY" '[.items[].text | select(test("redeployed"))]' '["Task, said while the relay was redeployed"]'
keyed POST /inbox/ack -d "{\"ids\":$(printf '%s' "$BODY" | jq -c '[.items[].id]')}"
expect "the Mac acks what it took" 200 '.acked' '4'
macs_pushed=$(token_pushes "$MAC")
say w-after "Task, said after the deploy"
expect "a capture after the deploy" 202 '.status' '"accepted"'
if wait_token "$MAC" $((macs_pushed + 1)); then pass "and the Mac is woken with the token it gave the old relay"
else fail "and the Mac is woken with the token it gave the old relay"; fi
claim mac-up "$mac_push"
keyed POST /inbox/ack -d '{"ids":["w-after"]}'
say w-back "Task, waiting for the way back"
status
check "left for the way back: the iPhone's, and one waiting" "$BODY" '.pending' '2'
stop_relay
check "Stream's bodies are gone" "$(db "SELECT COUNT(*) FROM captures WHERE body IS NOT NULL")" '.' '0'
check "the database only gained: a column for a capture's other keys, an index for the words' hash" \
  "$(db "SELECT (SELECT COUNT(*) FROM pragma_table_info('captures') WHERE name = 'alias_of') + (SELECT COUNT(*) FROM sqlite_master WHERE name = 'captures_words')")" '.' '2'
check "and every column 0.9.19 reads is there" \
  "$(db "SELECT COUNT(*) FROM pragma_table_info('captures') WHERE name IN ('id','source','text','body','text_hash','received_at','claimed_by','claimed_at','done_at','captured_at')")" '.' '10'

echo "▸ the way back: $OLD_REF's relay on the state this one left"
start_relay old
req GET /
expect "it answers" 200 '.ok' 'true'
status
expect "it reads the state: two wait" 200 '.pending' '2'
check "the rule and the wake words as they were" "$BODY" '.settings' "$settings_before"
check "the devices as they were" "$(devices_of "$BODY")" '.' "$devices_before"
check "Stream's sign-in as it was" "$BODY" '.stream | {connected, approvedAt}' "$stream_before"
claim mac-up "$mac_push"
expect "it serves a claim: what waits, not what the iPhone holds" 200 '[.items[].id]' '["w-back"]'
claim iphone-up "$phone_push"
expect "what the iPhone held is still its own" 200 '[.items[].id]' '["w-held"]'
poll
status
check "its first poll adds nothing" "$BODY" '.pending' '2'
keyed POST /inbox/ack -d '{"ids":["w-back","w-held"]}'
expect "it acks" 200 '.acked' '2'
say w-old "Task, said to the old relay again"
claim mac-up "$mac_push"
expect "and takes a new capture" 200 '[.items[].id]' '["w-old"]'
stop_relay

echo
echo "$passes passed, $failures failed"
[ "$failures" = 0 ]
