#!/bin/bash
# Rehearses George's redeploy on this Mac (brief 178), with no Cloudflare or Apple account: the relay of a release
# before (0.9.19's, from git) runs under `wrangler dev --local` with its state kept on disk and is used as George uses
# it (captures by both routes, some acked, one held by a device, some waiting, devices with push tokens, the wake
# words changed, Stream connected); then this checkout's relay starts on the same state; then the older one again (the
# way back). A pretend Stream and a pretend Apple (test/fake-stream.mjs) stay up throughout, as Stream and Apple do.
# Each relay runs from a folder of its own under a temporary one, never this one. Exits non-zero on any failure.
#
# Brief 221's scenario comes first: the relay as it runs today (1.0.0's, the same file since 0.9.20), this one over it with
# HITList's connector in use, today's again, and this one once more. What this can't rehearse is Cloudflare itself: once
# it has the connector's class, it takes no version without it, so there the way back is only as far as this folder.
#
#   relay/stream-inbox/test/upgrade.sh                               # the relay on 8789, the pretend Stream on 8791
#   STREAM_INBOX_TEST_PORT=8889 relay/stream-inbox/test/upgrade.sh   # other ports
#   OLD_REF=v0.9.19 relay/stream-inbox/test/upgrade.sh               # the release to upgrade from (the default)
#   TODAY_REF=v1.0.0 relay/stream-inbox/test/upgrade.sh              # the one that runs today, for the first scenario
#   NEW_WORKER=/path/to/worker.js relay/stream-inbox/test/upgrade.sh # another relay to upgrade to (this one's, else);
#                                                                    # it runs beside this folder's connector.js
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
DIR="$(cd "$HERE/.." && pwd)"
OLD_REF="${OLD_REF:-v0.9.19}"
TODAY_REF="${TODAY_REF:-v1.0.0}"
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
device_pid=""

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
  [ -n "$device_pid" ] && kill "$device_pid" 2>/dev/null
  stop_relay
  [ -n "$fake_pid" ] && kill "$fake_pid" 2>/dev/null
  lsof -nP -t -iTCP:"$FAKE_PORT" -sTCP:LISTEN 2>/dev/null | xargs kill 2>/dev/null
  wait 2>/dev/null
  rm -rf "$WORK"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

# The relays, each in a folder of its own with the same test secrets.
mkdir -p "$WORK/old" "$WORK/new" "$WORK/today" "$WORK/state"
STATE="$WORK/state" # the relays' kept state; each scenario below has its own
if ! git -C "$DIR" show "$OLD_REF:relay/stream-inbox/worker.js" > "$WORK/old/worker.js" 2>/dev/null \
   || ! git -C "$DIR" show "$OLD_REF:relay/stream-inbox/wrangler.toml" > "$WORK/old/wrangler.toml" 2>/dev/null; then
  echo "upgrade.sh couldn't read the relay of $OLD_REF from git." >&2
  exit 2
fi
if ! git -C "$DIR" show "$TODAY_REF:relay/stream-inbox/worker.js" > "$WORK/today/worker.js" 2>/dev/null \
   || ! git -C "$DIR" show "$TODAY_REF:relay/stream-inbox/wrangler.toml" > "$WORK/today/wrangler.toml" 2>/dev/null; then
  echo "upgrade.sh couldn't read the relay of $TODAY_REF from git." >&2
  exit 2
fi
cp "$NEW_WORKER" "$WORK/new/worker.js"
cp "$DIR/connector.js" "$DIR/icon.js" "$DIR/wrangler.toml" "$WORK/new/"
SECRET="swh_test_$(openssl rand -hex 16)"
KEY="$(openssl rand -hex 32)"
openssl ecparam -name prime256v1 -genkey -noout -out "$WORK/ec.pem" 2>/dev/null
openssl pkcs8 -topk8 -nocrypt -in "$WORK/ec.pem" -out "$WORK/apns.p8"
openssl ec -in "$WORK/ec.pem" -pubout -out "$WORK/apns.pub" 2>/dev/null
for folder in old new today; do
  {
    echo "STREAM_SECRET=$SECRET"
    echo "INBOX_KEY=$KEY"
    echo "STREAM_MCP_URL=$FAKE/mcp"
    echo "APNS_KEY=\"$(awk 'BEGIN { ORS = "\\n" } { print }' "$WORK/apns.p8")\""
    echo "APNS_KEY_ID=TESTKEY123"
    echo "APNS_TEAM_ID=TESTTEAM01"
    echo "APNS_HOST=$FAKE/production"
    echo "APNS_SANDBOX_HOST=$FAKE/sandbox"
    echo "RELAY_TEST_MODE=1" # both relays: the clock and the alarm by hand (POST /__test/clock, /__test/alarm)
  } > "$WORK/$folder/.dev.vars"
done

node "$DIR/test/fake-stream.mjs" "$FAKE_PORT" "$WORK/apns.pub" TESTKEY123 TESTTEAM01 > "$WORK/fake.log" 2>&1 &
fake_pid=$!

# start_relay old|new|today: that relay on the kept state.
start_relay() {
  (cd "$WORK/$1" && WRANGLER_SEND_METRICS=false exec wrangler dev --local --ip 127.0.0.1 --port "$PORT" \
    --inspector-port $((PORT + 1)) --persist-to "$STATE" --test-scheduled --show-interactive-dev-session=false) \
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
db() { sqlite3 -readonly "$(find "$STATE" -path '*StreamInbox*' -name '*.sqlite' | head -1)" "$1" 2>&1; }
# A device's state in status, without its clock fields: what a redeploy must keep.
devices_of() { printf '%s' "$1" | jq -c '[.push.byDevice[] | {device, platform, service, refused}] | sort_by(.device)'; }
# The relays' clock, moved on (test mode; it is kept in the state, so the next relay runs on it too), and their alarm.
OFFSET=0
setclock() { OFFSET=$1; keyed POST /__test/clock -d "{\"offsetMs\":$1}"; }
rnow() { echo $(($(date +%s) + OFFSET / 1000)); }
alarm() { keyed POST /__test/alarm; }
# connect_stream: Stream's sign-in, as a browser follows it.
connect_stream() {
  local link authorize callback
  keyed POST /stream/connect-link
  link=$(printf '%s' "$BODY" | jq -r .url)
  authorize=$(curl -sS -o /dev/null -w '%{redirect_url}' "$link")
  callback=$(curl -sS -o /dev/null -w '%{redirect_url}' "$authorize")
  req GET "${callback#"$BASE"}"
}

MAC="aa$(openssl rand -hex 31)"
PHONE="ff$(openssl rand -hex 31)"
mac_push="{\"token\":\"$MAC\",\"environment\":\"development\",\"platform\":\"macOS\"}"
phone_push="{\"token\":\"$PHONE\",\"environment\":\"development\",\"platform\":\"iOS\"}"

# MARK: brief 221

# ring_rows: every row the ring's inbox keeps, in the columns today's relay has.
ring_rows() {
  db "SELECT 'capture', id, source, text, body, text_hash, received_at, captured_at, claimed_by, claimed_at, done_at, alias_of FROM captures ORDER BY id"
  db "SELECT 'device', token, device, environment, proven_environment, platform, registered_at, last_claim_at, last_push_at, last_ok_at, last_error, refused_at FROM devices ORDER BY token"
  db "SELECT 'timer', id, due_at, kind, capture_id, device, claimed_at FROM timers ORDER BY id"
  db "SELECT 'meta', key, value FROM meta ORDER BY key"
  db "SELECT 'once', kind FROM once ORDER BY token"
}
# claude WORDS…: the pretend Claude's command, signed in once and for all of these.
claude() { node "$DIR/test/fake-claude.mjs" "$BASE/mcp" "$@" --tokens "$WORK/claude.json" 2>&1; }
# hitlist: a pretend HITList on the Mac, connected, until hitlist_gone.
hitlist() {
  : > "$WORK/device.log"
  INBOX_KEY="$KEY" node "$DIR/test/fake-device.mjs" "$BASE" mac-up macOS >> "$WORK/device.log" 2>&1 &
  device_pid=$!
  for _ in $(seq 1 100); do grep -q "^connected as" "$WORK/device.log" && return 0; /bin/sleep 0.2; done
  fail "the pretend HITList connects" "$(tail -3 "$WORK/device.log")"
}
hitlist_gone() {
  kill "$device_pid" 2>/dev/null
  wait "$device_pid" 2>/dev/null
  device_pid=""
  for _ in $(seq 1 100); do
    keyed GET /connector/status
    printf '%s' "$BODY" | jq -e '[.devices[] | select(.connected)] | length == 0' >/dev/null && return 0
    /bin/sleep 0.2
  done
}
claudes_pushes() { curl -sS "$FAKE/__fake/log" | jq "[.pushes[] | select(.token == \"$1\" and .claude)] | length"; }

echo "▸ brief 221: the relay as it runs today ($TODAY_REF), in use"
STATE="$WORK/state-today"
mkdir -p "$STATE"
start_relay today
fake interactions '[]'
connect_stream
expect "Stream connected" 200
/bin/sleep 1.2
poll
keyed POST /inbox/settings -d '{"onlyStartingWithTask":true,"wakeWords":["task","tars"]}'
expect "the rule on, Task and TARS chosen" 200 '.settings.wakeWords' '["task","tars"]'
claim mac-up "$mac_push"
claim iphone-up "$phone_push"
say t-acked "Task, said and acked today"
claim mac-up "$mac_push"
keyed POST /inbox/ack -d '{"ids":["t-acked"]}'
expect "a capture acked" 200 '.acked' '1'
say t-held "TARS, held by the iPhone"
claim iphone-up "$phone_push"
expect "one held by the iPhone, its ack not sent" 200 '[.items[].id]' '["t-held"]'
say t-wait "Task, waiting from the webhook"
t_said=$(date +%s)
t_polled=$(st "Task, waiting from the poll" "$t_said")
fake interactions "[$t_polled]"
poll
status
expect "three wait" 200 '.pending' '3'
settings_before=$(printf '%s' "$BODY" | jq -c .settings)
devices_before=$(devices_of "$BODY")
stream_before=$(printf '%s' "$BODY" | jq -c '.stream | {connected, approvedAt}')
req POST /mcp
expect "it knows no connector" 404
stop_relay
rows_before=$(ring_rows)
columns_before=$(db "SELECT group_concat(name) FROM pragma_table_info('devices')")

echo "▸ this relay over it"
start_relay new
req GET /
expect "it answers" 200 '.ok' 'true'
keyed GET /connector/status
expect "the connector is there, and empty" 200 '{apps, devices, copy, waiting}' '{"apps":[],"devices":[],"copy":null,"waiting":0}'
status # the ring's object starts only when it is asked something
stop_relay
if [ "$(ring_rows)" = "$rows_before" ]; then pass "its first start changes no row of the ring's ($(printf '%s\n' "$rows_before" | wc -l | tr -d ' ') of them)"
else fail "its first start changes no row of the ring's" "$(diff <(printf '%s\n' "$rows_before") <(ring_rows) | head -6)"; fi
check "the ring's database gains one column, for Claude's wake-ups" \
  "$(db "SELECT group_concat(name) FROM pragma_table_info('devices')" | jq -R .)" '.' "\"$columns_before,last_claude_push_at\""
start_relay new
status
expect "the same three wait" 200 '.pending' '3'
check "the rule and the wake words as they were" "$BODY" '.settings' "$settings_before"
check "the devices as they were" "$(devices_of "$BODY")" '.' "$devices_before"
check "Stream's sign-in as it was" "$BODY" '.stream | {connected, approvedAt}' "$stream_before"
hitlist
keyed POST /connector/code
code=$(printf '%s' "$BODY" | jq -r .code)
signed_in=$(claude sign-in "$code")
case "$signed_in" in "Signed in to HITList 1.0.1 (39)"*) pass "Claude signs in, HITList on the Mac connected" ;; *) fail "Claude signs in, HITList on the Mac connected" "$signed_in" ;; esac
answer=$(claude call find_tasks '{"filter":"today"}')
case "$answer" in *'"device":"mac-up","did":"find_tasks"'*) pass "and has an answer from it" ;; *) fail "and has an answer from it" "$answer" ;; esac
hitlist_gone
keyed POST /__test/connector -d '{"times":{"come":300,"comeAgain":300}}'
waits=$(claude call add_tasks '{"tasks":[{"title":"asked while nobody was there"}]}')
case "$waits" in *"It waits"*) pass "nobody there: a change waits" ;; *) fail "nobody there: a change waits" "$waits" ;; esac
for _ in $(seq 1 25); do [ "$(claudes_pushes "$MAC")" = 1 ] && [ "$(claudes_pushes "$PHONE")" = 1 ] && break; /bin/sleep 0.2; done
check "and both devices are woken, with the tokens they gave today's relay" "[$(claudes_pushes "$MAC"),$(claudes_pushes "$PHONE")]" '.' '[1,1]'
claim mac-up "$mac_push"
expect "the Mac takes what waited for it" 200 '[.items[].text] | sort' '["Task, waiting from the poll","Task, waiting from the webhook"]'
keyed POST /inbox/ack -d "{\"ids\":$(printf '%s' "$BODY" | jq -c '[.items[].id]')}"
expect "and acks it" 200 '.acked' '2'
macs_pushed=$(token_pushes "$MAC")
say t-new "Task, said after the deploy"
expect "the ring's next capture, seconds after a wake-up for Claude" 202 '.status' '"accepted"'
if wait_token "$MAC" $((macs_pushed + 1)); then pass "wakes the Mac at once, as ever"
else fail "wakes the Mac at once, as ever" "$(curl -sS "$FAKE/__fake/log" | jq -c '.pushes[-4:]')"; fi
claim mac-up "$mac_push"
expect "and is handed over" 200 '[.items[].id]' '["t-new"]'
keyed POST /inbox/ack -d '{"ids":["t-new"]}'
expect "and acked" 200 '.acked' '1'
say t-back "Task, waiting for the way back"
stop_relay

echo "▸ today's relay again"
start_relay today
req GET /
expect "it answers" 200 '.ok' 'true'
status
expect "two wait: the iPhone's, and one" 200 '.pending' '2'
check "the rule and the wake words as they were" "$BODY" '.settings' "$settings_before"
check "the devices as they were" "$(devices_of "$BODY")" '.' "$devices_before"
check "Stream's sign-in as it was" "$BODY" '.stream | {connected, approvedAt}' "$stream_before"
poll
claim mac-up "$mac_push"
expect "it hands over what waits, and nothing twice" 200 '[.items[].id]' '["t-back"]'
claim iphone-up "$phone_push"
expect "what the iPhone held is still its own" 200 '[.items[].id]' '["t-held"]'
keyed POST /inbox/ack -d '{"ids":["t-back","t-held"]}'
expect "it acks" 200 '.acked' '2'
say t-old "Task, said to today's relay again"
expect "and takes a new capture" 202 '.status' '"accepted"'
req POST /mcp
expect "Claude finds no connector there" 404
stop_relay

echo "▸ this relay once more"
start_relay new
listed=$(claude list)
case "$listed" in *"changes  add_tasks"*) pass "Claude is still signed in, and still has HITList's tools" ;; *) fail "Claude is still signed in, and still has HITList's tools" "$listed" ;; esac
keyed GET /connector/status
expect "the change still waits" 200 '.waiting' '1'
hitlist
for _ in $(seq 1 100); do grep -q "asked while nobody was there" "$WORK/device.log" && break; /bin/sleep 0.2; done
heard=$(claude call get_overview)
case "$heard" in *"add_tasks, asked at"*": done"*) pass "HITList back, it is done, and Claude hears so" ;; *) fail "HITList back, it is done, and Claude hears so" "$heard" ;; esac
hitlist_gone
claim mac-up "$mac_push"
expect "and the ring's capture is there, once" 200 '[.items[].id]' '["t-old"]'
keyed POST /inbox/ack -d '{"ids":["t-old"]}'
stop_relay

# MARK: brief 178

echo "▸ $OLD_REF's relay, used as George uses it"
STATE="$WORK/state"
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
# Its time twice: as an epoch string 0.9.19 can't read, and as an update it can. Each relay makes its id from the time
# it reads, so this relay knows 0.9.19's row only by 0.9.19's own id (brief 178 r2, 6).
dual="{\"inputText\":\"Task, its time sent twice\",\"outputText\":\"\",\"noteId\":null,\"deleted\":false,\"created_at\":\"$s1\",\"updatedAt\":$((s1 + 5))}"
fake interactions "[$p_acked,$dual]"
poll
claim mac-up "$mac_push"
keyed POST /inbox/ack -d "{\"ids\":$(printf '%s' "$BODY" | jq -c '[.items[].id]')}"
expect "two poll captures acked" 200 '.acked' '2'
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
listing="[$both,$p_wait,$gone,$p_acked,$dual]"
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
fake interactions "[$during,$both,$p_wait,$gone,$p_acked,$dual]"
poll
status
check "the first poll adds only what was said in the deploy's seconds" "$BODY" '.pending' '5'
check "and Stream's sign-in still works" "$BODY" '.stream | {connected, lastError}' '{"connected":true,"lastError":null}'
claim mac-up "$mac_push"
expect "what was unclaimed is handed over, once each" 200 '[.items[] | .text] | sort' \
  '["Task, said by both routes","Task, said while the relay was redeployed","Task, waiting from the poll","Task, waiting from the webhook"]'
check "not what the iPhone holds" "$BODY" '[.items[].id | select(. == "w-held")]' '[]'
check "nor what 0.9.19 knew by an id of its own (its time read another way): it counts" "$BODY" \
  '[.items[].text | select(test("sent twice"))]' '[]'
macs_took=$(printf '%s' "$BODY" | jq -c '[.items[].id]')
claim iphone-up "$phone_push"
expect "what the iPhone held is still its own, and only that" 200 '[.items[].id]' '["w-held"]'
poll
status
check "polled again: nothing new" "$BODY" '.pending' '5'
keyed POST /inbox/ack -d "{\"ids\":$macs_took}"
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

echo "▸ brief 178 r2, 7: a capture $OLD_REF left waiting unclaimed gets the iPhone's later wake-ups, as a new one does"
STATE="$WORK/state-waiting"
mkdir -p "$STATE"
OFFSET=0
start_relay old
claim iphone-up "$phone_push"
expect "an iPhone with a push token" 200 '.push.registered' 'true'
say u-1 "Task, waiting at the deploy"
phone_pushed=$(token_pushes "$PHONE")
setclock 60000 >/dev/null
alarm
wait_token "$PHONE" $((phone_pushed + 1))
check "a minute on, $OLD_REF wakes the iPhone, its one wake-up for it" "$(token_pushes "$PHONE")" '.' "$((phone_pushed + 1))"
stop_relay
start_relay new
poll
setclock $((60000 + 330000)) >/dev/null
alarm
wait_token "$PHONE" $((phone_pushed + 2))
check "redeployed, still unclaimed: the iPhone is woken again about 5 minutes after its first" \
  "$(token_pushes "$PHONE")" '.' "$((phone_pushed + 2))"
claim iphone-up "$phone_push"
keyed POST /inbox/ack -d '{"ids":["u-1"]}'
expect "and it takes it" 200 '.acked' '1'
stop_relay

echo "▸ brief 178 r2, 2: redeployed after Stream's MCP failed two hours, the first poll reaches back an hour at most"
STATE="$WORK/state-outage"
mkdir -p "$STATE"
OFFSET=0
fake mode '{"mcpStatus":0}'
fake interactions '[]'
start_relay old
connect_stream
expect "Stream connected to $OLD_REF's relay" 200
/bin/sleep 1.2
poll
t1=$(rnow)
say o-1 "Task, said as the outage began"
claim mac-up
keyed POST /inbox/ack -d '{"ids":["o-1"]}'
expect "a webhook capture, acked" 200 '.acked' '1'
fake mode '{"mcpStatus":503}'
poll
setclock 7200000 >/dev/null
poll
t2=$(rnow)
say o-2 "Task, said in the outage's last hour"
claim mac-up
keyed POST /inbox/ack -d '{"ids":["o-2"]}'
status
check "two hours on, the polls still fail" "$BODY" '.stream.lastError | test("503")' 'true'
stop_relay
check "$OLD_REF forgot the first one's words after an hour" "$(db "SELECT text_hash IS NULL FROM captures WHERE id = 'o-1'")" '.' '1'
start_relay new
fake mode '{"mcpStatus":0}'
o1=$(st "Task, said as the outage began" "$t1")
o2=$(st "Task, said in the outage's last hour" "$t2")
fake interactions "[$o2,$o1]"
poll
status
check "the first good poll adds nothing the webhook brought, two hours ago or just now" "$BODY" '.pending' '0'
check "status says what the line was: an hour back, as far as $OLD_REF remembered" "$BODY" \
  '.stream.notice | test("an hour before now") and (test("last poll that read well") | not)' 'true'
stop_relay

echo "▸ brief 178 r3: $OLD_REF's seen copy of a webhook capture, filled in, is no capture the webhook's next can be"
STATE="$WORK/state-seen-copy"
mkdir -p "$STATE"
OFFSET=0
fake mode '{"mcpStatus":0}'
fake interactions '[]'
start_relay old
connect_stream
expect "Stream connected to $OLD_REF's relay" 200
/bin/sleep 1.2
poll
cat_t=$(rnow)
say fc-1 "Task, feed the cat"
claim mac-up
keyed POST /inbox/ack -d '{"ids":["fc-1"]}'
expect "the webhook brings it; acked" 200 '.acked' '1'
cat_seen=$(st "Task, feed the cat" "$cat_t")
fake interactions "[$cat_seen]"
poll
status
check "$OLD_REF's poll keeps its copy as seen" "$BODY" '.pending' '0'
stop_relay
start_relay new
poll
status
check "redeployed: the first poll knows it" "$BODY" '.pending' '0'
setclock 45000 >/dev/null
say fc-2 "Task, feed the cat"
expect "about a minute after the first, the same words under Stream's next id: a second capture" 202 '.status' '"accepted"'
poll
status
check "the copy is still known by its key" "$BODY" '.pending' '1'
claim mac-up
keyed POST /inbox/ack -d '{"ids":["fc-2"]}'
stop_relay
check "the copy, only ever seen, is kept as its own key (rule 3 skips it)" \
  "$(db "SELECT COUNT(*) FROM captures WHERE alias_of = id AND text_hash IS NOT NULL")" '.' '1'
start_relay new
setclock $((31 * 86400000)) >/dev/null
status
stop_relay
check "and it is swept at 30 days with everything else" "$(db "SELECT COUNT(*) FROM captures")" '.' '0'

echo "▸ brief 178 r2, 3: what $OLD_REF knew, this relay learns the first time it lists it again"
STATE="$WORK/state-reshape"
mkdir -p "$STATE"
OFFSET=0
fake interactions '[]'
start_relay old
pre=$(($(date +%s) - 86400))
before=""
for i in 1 2 3 4 5; do one=$(st "Task, from before the connection $i" $((pre + i * 60))); before="$before,$one"; done
fake interactions "[${before#,}]"
connect_stream
expect "Stream connected; its first poll keeps five as seen" 200
/bin/sleep 1.5
base=$(($(date +%s) - 60))
acked=""
for i in 1 2 3 4 5; do one=$(st "Task, polled and acked by the old relay $i" $((base + i))); acked="$acked,$one"; done
fake interactions "[${before#,}$acked]"
poll
claim mac-up
check "$OLD_REF hands over five" "$BODY" '.items | length' '5'
keyed POST /inbox/ack -d "{\"ids\":$(printf '%s' "$BODY" | jq -c '[.items[].id]')}"
setclock 7200000 >/dev/null
status
check "two hours on, nothing waits" "$BODY" '.pending' '0'
stop_relay
check "$OLD_REF's ten rows keep no hash of their words" "$(db "SELECT COUNT(*) FROM captures WHERE text_hash IS NOT NULL")" '.' '0'
start_relay new
poll
status
check "redeployed: the first poll adds nothing" "$BODY" '.pending' '0'
nb=$(($(rnow) - 60))
newer=""
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do one=$(st "Task, taken by this relay $i" $((nb + i))); newer="$newer,$one"; done
fake interactions "[${newer#,}$acked$before]"
poll
claim mac-up
check "this relay takes twelve more" "$BODY" '.items | length' '12'
keyed POST /inbox/ack -d "{\"ids\":$(printf '%s' "$BODY" | jq -c '[.items[].id]')}"
# Stream now writes its time in ISO 8601 with milliseconds: every id changes; the ten 0.9.19 kept are known by their
# words and time only if this relay filled them in when it listed them again.
reshaped=""
for i in 1 2 3 4 5; do reshaped="$reshaped,{\"inputText\":\"Task, from before the connection $i\",\"outputText\":\"Noted.\",\"noteId\":null,\"deleted\":false,\"createdAt\":\"$(date -u -r $((pre + i * 60)) +%Y-%m-%dT%H:%M:%S).437Z\"}"; done
for i in 1 2 3 4 5; do reshaped="$reshaped,{\"inputText\":\"Task, polled and acked by the old relay $i\",\"outputText\":\"Noted.\",\"noteId\":null,\"deleted\":false,\"createdAt\":\"$(date -u -r $((base + i)) +%Y-%m-%dT%H:%M:%S).437Z\"}"; done
for i in 1 2 3 4 5 6 7 8 9 10 11 12; do reshaped="$reshaped,{\"inputText\":\"Task, taken by this relay $i\",\"outputText\":\"Noted.\",\"noteId\":null,\"deleted\":false,\"createdAt\":\"$(date -u -r $((nb + i)) +%Y-%m-%dT%H:%M:%S).437Z\"}"; done
fake interactions "[${reshaped#,}]"
poll
status
check "Stream re-shaped within the week: nothing comes back, 0.9.19's ten among it" "$BODY" '.pending' '0'
stop_relay

echo
echo "$passes passed, $failures failed"
[ "$failures" = 0 ]
