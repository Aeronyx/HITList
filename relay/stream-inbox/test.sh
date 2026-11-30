#!/bin/bash
# Proves the relay on this Mac with no Cloudflare or Apple account (brief 176): `wrangler dev --local` on a port of its
# own, test secrets in a temporary .dev.vars (deleted on exit), a pretend Stream and a pretend Apple push service
# (test/fake-stream.mjs, Node's built-ins only, with a throwaway P-256 key made here by openssl), and curl with
# signatures made by openssl. Each run starts from an empty inbox. Exits non-zero on any failure.
#
#   relay/stream-inbox/test.sh                               # the relay on 8799, the pretend Stream on 8801
#   STREAM_INBOX_TEST_PORT=8899 relay/stream-inbox/test.sh   # other ports
set -uo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
PORT="${STREAM_INBOX_TEST_PORT:-8799}"
FAKE_PORT=$((PORT + 2))
BASE="http://127.0.0.1:$PORT"
FAKE="http://127.0.0.1:$FAKE_PORT"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/stream-inbox-test.XXXXXX")"
MARK="# made by test.sh; deleted when it ends"
passes=0
failures=0
pids=()
made_wrangler_dir=0
[ -d "$DIR/.wrangler" ] || made_wrangler_dir=1

for tool in wrangler node openssl curl jq lsof; do
  command -v "$tool" >/dev/null || { echo "test.sh needs $tool." >&2; exit 2; }
done
if [ -f "$DIR/.dev.vars" ] && ! head -1 "$DIR/.dev.vars" | grep -qF "$MARK"; then
  echo "relay/stream-inbox/.dev.vars exists and isn't test.sh's: move it aside first." >&2
  exit 2
fi
for port in "$PORT" $((PORT + 1)) "$FAKE_PORT"; do
  if lsof -nP -iTCP:"$port" -sTCP:LISTEN >/dev/null 2>&1; then
    echo "Port $port is in use: set STREAM_INBOX_TEST_PORT to another." >&2
    exit 2
  fi
done

cleanup() {
  for pid in ${pids[@]+"${pids[@]}"}; do kill "$pid" 2>/dev/null; done
  # workerd, wrangler's child, on this run's ports only (they were free when it began).
  for port in "$PORT" $((PORT + 1)) "$FAKE_PORT"; do
    lsof -nP -t -iTCP:"$port" -sTCP:LISTEN 2>/dev/null | xargs kill 2>/dev/null
  done
  wait 2>/dev/null
  if [ -f "$DIR/.dev.vars" ] && head -1 "$DIR/.dev.vars" | grep -qF "$MARK"; then rm -f "$DIR/.dev.vars"; fi
  [ "$made_wrangler_dir" = 1 ] && rm -rf "$DIR/.wrangler"
  rm -rf "$WORK"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

SECRET="swh_test_$(openssl rand -hex 16)"
KEY="$(openssl rand -hex 32)"
APNS_KEY_ID="TESTKEY123"
APNS_TEAM_ID="TESTTEAM01"
# A throwaway push key, shaped like Apple's .p8 (PKCS#8, P-256), and its public half for the pretend Apple.
openssl ecparam -name prime256v1 -genkey -noout -out "$WORK/ec.pem" 2>/dev/null
openssl pkcs8 -topk8 -nocrypt -in "$WORK/ec.pem" -out "$WORK/apns.p8"
openssl ec -in "$WORK/ec.pem" -pubout -out "$WORK/apns.pub" 2>/dev/null
APNS_KEY_ONE_LINE="$(awk 'BEGIN { ORS = "\\n" } { print }' "$WORK/apns.p8")"
{
  echo "$MARK"
  echo "STREAM_SECRET=$SECRET"
  echo "INBOX_KEY=$KEY"
  echo "STREAM_MCP_URL=$FAKE/mcp"
  echo "APNS_KEY=\"$APNS_KEY_ONE_LINE\""
  echo "APNS_KEY_ID=$APNS_KEY_ID"
  echo "APNS_TEAM_ID=$APNS_TEAM_ID"
  echo "APNS_HOST=$FAKE/production"
  echo "APNS_SANDBOX_HOST=$FAKE/sandbox"
  echo "RELAY_TEST_MODE=1"
} > "$DIR/.dev.vars"

node "$DIR/test/fake-stream.mjs" "$FAKE_PORT" "$WORK/apns.pub" "$APNS_KEY_ID" "$APNS_TEAM_ID" > "$WORK/fake.log" 2>&1 &
pids+=($!)
(cd "$DIR" && WRANGLER_SEND_METRICS=false exec wrangler dev --local --ip 127.0.0.1 --port "$PORT" \
  --inspector-port $((PORT + 1)) --persist-to "$WORK/state" --test-scheduled --show-interactive-dev-session=false) \
  > "$WORK/wrangler.log" 2>&1 &
pids+=($!)

ready=0
for _ in $(seq 1 120); do
  if curl -fsS "$BASE/" >/dev/null 2>&1 && curl -fsS "$FAKE/__fake/log" >/dev/null 2>&1; then ready=1; break; fi
  /bin/sleep 0.5
done
if [ "$ready" != 1 ]; then
  echo "The relay didn't start. wrangler said:" >&2
  tail -30 "$WORK/wrangler.log" >&2
  exit 1
fi

# MARK: helpers

pass() { passes=$((passes + 1)); echo "  ✔ $1"; }
fail() { failures=$((failures + 1)); echo "  ✘ $1"; [ -n "${2:-}" ] && echo "      $2"; }

# req METHOD PATH [curl arguments…]: sets STATUS, BODY and SECONDS_TAKEN.
req() {
  local method="$1" path="$2" out
  shift 2
  out=$(curl -sS -m 30 -o "$WORK/body" -w '%{http_code} %{time_total}' -X "$method" "$@" "$BASE$path")
  STATUS="${out% *}"
  SECONDS_TAKEN="${out#* }"
  BODY=$(cat "$WORK/body")
}
keyed() {
  local method="$1" path="$2"
  shift 2
  req "$method" "$path" -H "Authorization: Bearer $KEY" "$@"
}
# expect NAME STATUS [JQ-FILTER EXPECTED]
expect() {
  local name="$1" want="$2" got
  if [ "$STATUS" != "$want" ]; then fail "$name" "HTTP $STATUS, wanted $want: ${BODY:0:300}"; return; fi
  if [ $# -ge 4 ]; then
    got=$(printf '%s' "$BODY" | jq -c "$3" 2>/dev/null)
    if [ "$got" != "$4" ]; then fail "$name" "$3 is $got, wanted $4"; return; fi
  fi
  pass "$name"
}
# check NAME JSON JQ-FILTER EXPECTED
check() {
  local got
  got=$(printf '%s' "$2" | jq -c "$3" 2>/dev/null)
  if [ "$got" = "$4" ]; then pass "$1"; else fail "$1" "$3 is $got, wanted $4"; fi
}
# file NAME CONTENT: writes a body exactly as given and prints its path.
file() { printf '%s' "$2" > "$WORK/$1"; echo "$WORK/$1"; }
# sign FILE [T]: the X-Stream-Signature header for FILE, as Stream makes it.
sign() {
  local t="${2:-$(date +%s)}" mac
  mac=$({ printf '%s.' "$t"; cat "$1"; } | openssl dgst -sha256 -hmac "$SECRET" -hex | awk '{print $NF}')
  printf 't=%s,v1=%s' "$t" "$mac"
}
# webhook FILE [HEADER | none]
webhook() {
  local header="${2:-$(sign "$1")}"
  if [ "$header" = none ]; then
    req POST /stream -H 'Content-Type: application/json' --data-binary "@$1"
  else
    req POST /stream -H 'Content-Type: application/json' -H "X-Stream-Signature: $header" --data-binary "@$1"
  fi
}
# say ID TEXT: one capture through the webhook. The body is built first: bash 3.2 splits a "{…,…}" written inside "$(…)".
say() {
  local body="{\"text\":\"$2\",\"interaction_id\":\"$1\"}"
  webhook "$(file "say-$1.json" "$body")"
}
fake() { curl -sS -X POST "$FAKE/__fake/$1" --data-binary "${2:-}" >/dev/null; }
mode() { fake mode "$1"; }
poll() { curl -sS -m "${1:-30}" "$BASE/__scheduled?cron=*+*+*+*+*" >/dev/null 2>&1; }
fakelog() { curl -sS "$FAKE/__fake/log"; }
iso() { date -u -v"$1" +%Y-%m-%dT%H:%M:%SZ; }
status() { keyed GET /inbox/status; }
# clock MS: the relay's clock moved on (RELAY_TEST_MODE only).
clock() { keyed POST /__test/clock -d "{\"offsetMs\":$1}"; }
claim() { keyed POST /inbox/claim -d "{\"device\":\"$1\"${2:+,\"push\":$2}}"; }
# connect: a one-time link, followed as a browser would, to the callback's page.
connect() {
  local link authorize callback
  keyed POST /stream/connect-link
  link=$(printf '%s' "$BODY" | jq -r .url)
  authorize=$(curl -sS -o /dev/null -w '%{redirect_url}' "$link")
  callback=$(curl -sS -o /dev/null -w '%{redirect_url}' "$authorize")
  req GET "${callback#"$BASE"}"
}
pushes() { fakelog | jq '.pushes | length'; }
wait_pushes() { # wait_pushes N: up to 5 s for the pretend Apple to have N pushes
  for _ in $(seq 1 25); do [ "$(pushes)" -ge "$1" ] && return 0; /bin/sleep 0.2; done
  return 1
}
token_pushes() { fakelog | jq "[.pushes[] | select(.token == \"$1\")] | length"; }
wait_token() { # wait_token TOKEN N [SECONDS]: up to 5 s (or SECONDS) for N pushes to that token
  for _ in $(seq 1 $((${3:-5} * 5))); do [ "$(token_pushes "$1")" -ge "$2" ] && return 0; /bin/sleep 0.2; done
  return 1
}
# alarm: the inbox's alarm, run now on the test clock (RELAY_TEST_MODE only).
alarm() { keyed POST /__test/alarm; }
ack_claimed() { keyed POST /inbox/ack -d "{\"ids\":$(printf '%s' "$BODY" | jq -c '[.items[].id]')}"; }

# MARK: the relay

echo "▸ the relay"
req GET /
expect "GET / answers" 200 '.ok' 'true'
req GET /nowhere
expect "anything else: 404" 404
req POST /inbox/claim -d '{"device":"mac-test"}'
expect "no key: 401" 401
req POST /inbox/claim -H "Authorization: Bearer $(openssl rand -hex 32)" -d '{"device":"mac-test"}'
expect "a wrong key: 401" 401

echo "▸ Stream's webhook"
one=$(file one.json '{"text":"Call the dentist tomorrow at 9am p2.","interaction_id":"int-1","kind":"capture"}')
two=$(file two.json '{"text":"Buy milk","interaction_id":"int-2"}')
webhook "$one"
expect "signed: 202 accepted" 202 '.status' '"accepted"'
webhook "$one"
expect "the same id again: 200 duplicate" 200 '.status' '"duplicate"'
webhook "$two" "t=$(date +%s),v1=$(openssl rand -hex 32)"
expect "a bad signature: 401" 401
webhook "$two" "$(sign "$two" $(($(date +%s) - 400)))"
expect "an old t: 401" 401
webhook "$two" "$(sign "$two" $(($(date +%s) + 400)))"
expect "a t from the future: 401" 401
webhook "$two" none
expect "no header: 401" 401
signature=$(sign "$two")
webhook "$two" "v1=${signature#*,v1=},${signature%%,v1=*}"
expect "t and v1 in either order: 202" 202 '.status' '"accepted"'
big="$WORK/big.json"
{ printf '{"interaction_id":"big","text":"'; head -c 17000 /dev/zero | tr '\0' 'a'; printf '"}'; } > "$big"
webhook "$big"
expect "over 16 KB: 413" 413
webhook "$(file bad.json 'not json')"
expect "signed but not JSON: 400" 400
webhook "$(file number.json '{"text":5,"interaction_id":"int-3"}')"
expect "text not a string: 400" 400
webhook "$(file noid.json '{"text":"Buy eggs"}')"
expect "no interaction_id: 400" 400
# Built in two steps: bash 3.2 mangles a quoted string with $(…) inside it inside "$(…)".
long_body="{\"text\":\"Buy eggs\",\"interaction_id\":\"$(head -c 257 /dev/zero | tr '\0' 'i')\"}"
webhook "$(file longid.json "$long_body")"
expect "an interaction_id over 256: 400" 400
webhook "$(file empty.json '{"text":"   ","interaction_id":"int-4"}')"
expect "empty text: 204, nothing kept" 204

echo "▸ the inbox"
status
expect "status: two waiting" 200 '.pending' '2'
check "status: the last capture's top-level keys" "$BODY" '.lastFields' '["text","interaction_id"]'
check "status: the webhook's last body" "$BODY" '.webhook.lastResult' '"empty"'
claim mac-test
expect "claim: the captures, oldest first" 200 '[.items[].id]' '["int-1","int-2"]'
check "claim: the words as Stream sent them" "$BODY" '.items[0].text' '"Call the dentist tomorrow at 9am p2."'
check "claim: a webhook capture's time is when it arrived" "$BODY" '.items[0] | .capturedAt == .receivedAt and .capturedAt != null' 'true'
claim iphone-test
expect "a second device's claim: nothing" 200 '.items | length' '0'
claim mac-test
expect "the same device again: its own claim once more" 200 '.items | length' '2'
keyed POST /inbox/ack -d '{"ids":["int-1","int-2","int-1","never-seen"]}'
expect "ack: the two handled" 200 '.acked' '2'
status
expect "acked: gone from status" 200 '.pending' '0'
webhook "$one"
expect "a redelivery after the ack: 200 duplicate" 200 '.status' '"duplicate"'
keyed POST /inbox/claim -d '{}'
expect "a claim names its device: 400" 400
keyed POST /inbox/test
expect "test: a capture as if Stream sent it" 202 '.status' '"accepted"'
test_id=$(printf '%s' "$BODY" | jq -r .id)
claim iphone-test
expect "the test capture is claimed" 200 '[.items[] | {id, text}]' "[{\"id\":\"$test_id\",\"text\":\"Test capture from your Stream ring\"}]"
keyed POST /inbox/ack -d "{\"ids\":[\"$test_id\"]}"
expect "the test capture acked" 200 '.acked' '1'

echo "▸ review 4, and round 3's: a claim holds an hour"
say hold-1 "Book the car service"
claim mac-test
expect "claimed by the Mac" 200 '[.items[].id]' '["hold-1"]'
clock $((11 * 60 * 1000))
expect "the relay's clock moves on (test mode)" 200
claim iphone-test
expect "11 minutes on, the iPhone still gets nothing" 200 '.items | length' '0'
claim mac-test
expect "the Mac re-takes its own claim at any time" 200 '[.items[].id]' '["hold-1"]'
clock $((42 * 60 * 1000))
claim iphone-test
expect "31 minutes after the Mac's last claim: still held" 200 '.items | length' '0'
clock $((72 * 60 * 1000))
claim iphone-test
expect "61 minutes after the Mac's last claim, the iPhone gets it" 200 '[.items[].id]' '["hold-1"]'
keyed POST /inbox/ack -d '{"ids":["hold-1"]}'
clock 0

echo "▸ minor: connect links and sign-ins are checked before the inbox"
req GET "/stream/connect?c=short"
if [ "$STATUS" = 400 ] && printf '%s' "$BODY" | grep -q "a link HITList made"; then pass "a malformed link is refused"
else fail "a malformed link is refused" "HTTP $STATUS: ${BODY:0:200}"; fi
req GET "/stream/callback?state=x&code=y"
if [ "$STATUS" = 400 ] && printf '%s' "$BODY" | grep -q "a sign-in HITList started"; then pass "a malformed sign-in is refused"
else fail "a malformed sign-in is refused" "HTTP $STATUS: ${BODY:0:200}"; fi

# MARK: the poller

echo "▸ Stream's MCP, asked every minute"
status
expect "not connected yet" 200 '.stream.connected' 'false'
fake interactions '[{"id":"old-2","text":"An old note"},{"id":"old-1","text":"An older note"}]'
keyed POST /stream/connect-link
expect "a one-time connect link" 200
link=$(printf '%s' "$BODY" | jq -r .url)
case "$link" in "$BASE/stream/connect?c="*) pass "the link is the relay's own" ;; *) fail "the link is the relay's own" "$link" ;; esac
case "$link" in *"$KEY"*) fail "the link carries no key" ;; *) pass "the link carries no key" ;; esac
to_sign_in=$(curl -sS -o /dev/null -w '%{http_code} %{redirect_url}' "$link")
authorize="${to_sign_in#302 }"
case "$to_sign_in" in "302 $FAKE/auth/authorize?"*) pass "opened: on to Stream's sign-in" ;; *) fail "opened: on to Stream's sign-in" "$to_sign_in" ;; esac
case "$authorize" in *code_challenge_method=S256*) pass "PKCE S256" ;; *) fail "PKCE S256" "$authorize" ;; esac
case "$authorize" in *"resource=http%3A%2F%2F127.0.0.1%3A$FAKE_PORT%2Fmcp"*) pass "the resource parameter" ;; *) fail "the resource parameter" "$authorize" ;; esac
req GET "${link#"$BASE"}"
expect "the link works once" 400
callback=$(curl -sS -o /dev/null -w '%{redirect_url}' "$authorize")
req GET "${callback#"$BASE"}"
if [ "$STATUS" = 200 ] && printf '%s' "$BODY" | grep -q "Stream is connected."; then pass "back from the sign-in: Stream is connected"
else fail "back from the sign-in: Stream is connected" "HTTP $STATUS: ${BODY:0:200}"; fi
req GET "${callback#"$BASE"}"
expect "the sign-in's answer works once" 400
/bin/sleep 1
log=$(fakelog)
check "registered as HITList inbox" "$log" '.registrations | map(.client_name)' '["HITList inbox"]'
check "registered: its callback" "$log" '.registrations[0].redirect_uris' "[\"$BASE/stream/callback\"]"
check "registered: a public client" "$log" '.registrations[0].token_endpoint_auth_method' '"none"'
check "registered: code and refresh grants" "$log" '.registrations[0].grant_types' '["authorization_code","refresh_token"]'
check "asked for read only" "$log" '.authorizations[0].scope' '"stream"'
check "the code exchanged with PKCE and the resource" "$log" '.grants[0] | [.grant_type, .resource]' "[\"authorization_code\",\"$FAKE/mcp\"]"
status
expect "connected" 200 '.stream.connected' 'true'
check "the first poll took nothing said before the approval" "$BODY" '.pending' '0'
check "the tool's arguments, from its schema" "$BODY" '.stream.toolArguments' '["limit","days"]'
check "the connection ends 90 days after the approval" "$BODY" \
  '((.stream.expiresAt | sub("\\.[0-9]+Z$"; "Z") | fromdate) - (.stream.approvedAt | sub("\\.[0-9]+Z$"; "Z") | fromdate))' '7776000'
check "the sign-in can be renewed" "$BODY" '.stream.refreshable' 'true'
log=$(fakelog)
check "the handshake, then the tool" "$log" '.methods[0:4]' '["initialize","notifications/initialized","tools/list","tools/call"]'
check "asked for 100" "$log" '.arguments[0]' '{"limit":100}'

fake interactions '[{"id":"new-1","text":"Task: water the plants friday"},{"id":"old-2","text":"An old note"},{"id":"old-1","text":"An older note"}]'
poll
status
expect "a poll adds what is new" 200 '.pending' '1'
check "from Stream's MCP" "$BODY" '.lastSource' '"stream"'
check "the interaction's fields" "$BODY" '.lastFields' '["id","text"]'
poll
status
expect "the same item again is not added" 200 '.pending' '1'
claim mac-test
expect "claimed from the poller" 200 '[.items[] | {id, text}]' '[{"id":"new-1","text":"Task: water the plants friday"}]'
keyed POST /inbox/ack -d '{"ids":["new-1"]}'
expect "acked" 200 '.acked' '1'

echo "▸ review 1 and 7: Stream's own time travels with a capture; after the first poll every new id is taken"
spoken=$(iso -9H)
fake interactions "[{\"id\":\"t-1\",\"text\":\"Call the dentist tomorrow at 9am\",\"created_at\":\"$spoken\"},{\"id\":\"t-2\",\"text\":\"Said yesterday, polled late\",\"created_at\":\"$(iso -1d)\"}]"
poll
claim mac-test
expect "both new ids taken, even one older than the approval" 200 '[.items[].id] | sort' '["t-1","t-2"]'
check "the capture's time is Stream's" "$BODY" "[.items[] | select(.id == \"t-1\") | .capturedAt | sub(\"\\\\.[0-9]+Z$\"; \"Z\")]" "[\"$spoken\"]"
keyed POST /inbox/ack -d '{"ids":["t-1","t-2"]}'

echo "▸ round 3, 6: a time that can't be the capture's is no time"
# say_with ID FIELDS: a webhook capture with more fields (built in a variable first, for bash 3.2).
say_with() {
  local body="{\"text\":\"Plausible or not\",\"interaction_id\":\"$1\",$2}"
  webhook "$(file "said-$1.json" "$body")"
}
say_with p-12 '"time":12'
say_with p-2019 '"created_at":"2019-06-01T10:00:00Z"'
say_with p-ahead "\"created_at\":\"$(iso +1H)\""
two_hours=$(iso -2H)
say_with p-ok "\"created_at\":\"$two_hours\""
fake interactions '[{"id":"q-12","text":"Polled with a tiny time","timestamp":12}]'
poll
claim mac-test
plain='sub("\\.[0-9]+Z$"; "Z")'
check "a small number isn't 1970: the arrival counts" "$BODY" '[.items[] | select(.id == "p-12") | .capturedAt == .receivedAt]' '[true]'
check "a time before 2020 counts as no time" "$BODY" '[.items[] | select(.id == "p-2019") | .capturedAt == .receivedAt]' '[true]'
check "a time an hour after the arrival counts as no time" "$BODY" '[.items[] | select(.id == "p-ahead") | .capturedAt == .receivedAt]' '[true]'
check "a plausible time is kept" "$BODY" "[.items[] | select(.id == \"p-ok\") | .capturedAt | $plain]" "[\"$two_hours\"]"
check "the poller's tiny time counts as no time too" "$BODY" '[.items[] | select(.id == "q-12") | .capturedAt == .receivedAt]' '[true]'
keyed POST /inbox/ack -d '{"ids":["p-12","p-2019","p-ahead","p-ok","q-12"]}'

echo "▸ review 3: an answer the relay can't read is said, with its shape"
mode '{"prose":true}'
poll
status
check "the trouble is said" "$BODY" '.stream.lastError | test("couldn.t be read")' 'true'
check "the answer's shape, never its words" "$BODY" '.stream.answerShape | {contentTypes, json}' '{"contentTypes":["text"],"json":[false]}'
check "still connected" "$BODY" '.stream.connected' 'true'
mode '{"prose":false}'
poll
status
check "readable again: the trouble goes" "$BODY" '.stream.lastError' 'null'

echo "▸ 2026-11-23: interactions with no words the relay knows are said, with their fields, and never taken late"
fake interactions '[{"id":"u-1","said_words":"Task: call the plumber"},{"id":"u-2","said_words":"Task: buy stamps"}]'
poll
status
check "the trouble is said, with Stream's count" "$BODY" '.stream.lastError | test("listed 2 interactions, but the relay found no words in them [(]their fields: id, said_words[)]")' 'true'
check "their fields, never their words" "$BODY" '.stream.interactionFields' '["id","said_words"]'
check "how many Stream listed" "$BODY" '.stream.lastListed' '2'
check "still connected" "$BODY" '.stream.connected' 'true'
waiting=$(printf '%s' "$BODY" | jq -c .pending)
fake interactions '[{"id":"u-1","transcription":"Task: call the plumber"},{"id":"u-2","message":{"text":"Task: buy stamps"}}]'
poll
status
check "readable now: the trouble goes" "$BODY" '.stream.lastError' 'null'
check "what couldn't be read before isn't taken late" "$BODY" '.pending' "$waiting"
fake interactions '[{"id":"u-3","transcription":"Task: call the plumber again"},{"id":"u-4","message":{"text":"Task: post the letter"}},{"id":"u-1","transcription":"Task: call the plumber"}]'
poll
claim mac-test
check "new ones are taken, their words under other names" "$BODY" '[.items[] | select(.id | startswith("u-")) | .text]' '["Task: call the plumber again","Task: post the letter"]'
ack_claimed

echo "▸ 2026-11-23: a relay that ran an older reader starts again from its next poll"
status
waiting=$(printf '%s' "$BODY" | jq -c .pending)
# The second the last poll that read well began in, as Stream writes a time: whole seconds, so at or before it.
last_read_second=$(printf '%s' "$BODY" | jq -r '(.stream.lastReadAt // .stream.lastPollAt) | sub("\\.[0-9]+Z$"; "Z")')
keyed POST /__test/forget-reader
expect "the connection as an older relay left it" 200 '.ok' 'true'
two_days=$(iso -2d)
# Brief 178, 5: said in the minute before a deploy, after the last poll that read well, and brought only by the poll;
# and one said in that poll's own second, which Stream's whole seconds put at or before it.
/bin/sleep 1.1
before_deploy=$(date -u +%Y-%m-%dT%H:%M:%SZ)
fake interactions "[{\"id\":\"o-0\",\"text\":\"Task: said just before the deploy\",\"created_at\":\"$before_deploy\"},{\"id\":\"o-s\",\"text\":\"Task: said in the second of the last poll\",\"created_at\":\"$last_read_second\"},{\"id\":\"o-1\",\"text\":\"Task: said two days ago\",\"created_at\":\"$two_days\"},{\"id\":\"o-2\",\"text\":\"Task: said with no time\"}]"
poll
status
check "nothing said before the last poll that read well is taken" "$BODY" '.pending' "$((waiting + 2))"
check "how many Stream listed" "$BODY" '.stream.lastListed' '4'
check "status says what the new reader kept as seen, and it isn't trouble" "$BODY" \
  '.stream | [(.notice | test("reader changed") and test("the 2 it didn.t know")), .lastError]' '[true,null]'
claim mac-test
check "brief 178, 5: what was said after it is taken, once, and in its second too (Stream's whole seconds)" "$BODY" \
  '[.items[] | select(.id | startswith("o-")) | .id] | sort' '["o-0","o-s"]'
ack_claimed
say o-w "Task: said with no time"
expect "brief 178, 1: a fresh webhook capture of the words of an interaction kept as seen with no time: kept" 202 '.status' '"accepted"'
keyed POST /inbox/ack -d '{"ids":["o-w"]}'
fake interactions "[{\"id\":\"o-3\",\"text\":\"Task: said after the new reader came\"},{\"id\":\"o-0\",\"text\":\"Task: said just before the deploy\",\"created_at\":\"$before_deploy\"},{\"id\":\"o-s\",\"text\":\"Task: said in the second of the last poll\",\"created_at\":\"$last_read_second\"},{\"id\":\"o-1\",\"text\":\"Task: said two days ago\",\"created_at\":\"$two_days\"},{\"id\":\"o-2\",\"text\":\"Task: said with no time\"}]"
poll
claim mac-test
check "after it, every new id is taken" "$BODY" '[.items[] | select(.id | startswith("o-")) | .id]' '["o-3"]'
ack_claimed

echo "▸ 2026-11-23: Stream's own shape (inputText, outputText, requestReceivedAtUnix, noteId, deleted; no id)"
said_s=$(date +%s)
say s-1 "Task, buy oat milk."
status
waiting=$(printf '%s' "$BODY" | jq -c .pending)
stream_shape="[{\"requestReceivedAtUnix\":$said_s,\"inputText\":\"Task buy oat milk\",\"outputText\":\"Added.\",\"noteId\":\"n-1\",\"deleted\":false},{\"requestReceivedAtUnix\":$said_s,\"inputText\":\"Task, water the ferns\",\"outputText\":\"Noted: water the ferns.\",\"noteId\":\"n-2\",\"deleted\":false},{\"requestReceivedAtUnix\":$said_s,\"inputText\":\"Task, a capture deleted in Stream\",\"outputText\":\"\",\"noteId\":null,\"deleted\":true}]"
fake interactions "$stream_shape"
poll
status
check "the webhook's capture isn't taken again, punctuation aside; the new one is; the deleted one isn't" "$BODY" '.pending' "$((waiting + 1))"
check "no trouble" "$BODY" '.stream.lastError' 'null'
check "Stream's fields" "$BODY" '.stream.interactionFields' '["requestReceivedAtUnix","inputText","outputText","noteId","deleted"]'
poll
status
check "polled again: the same ids, nothing new" "$BODY" '.pending' "$((waiting + 1))"
claim mac-test
check "his words, never Stream's reply" "$BODY" '[.items[] | select(.text | test("ferns")) | .text]' '["Task, water the ferns"]'
check "when he said it, from Stream" "$BODY" "[.items[] | select(.text | test(\"ferns\")) | .capturedAt | sub(\"\\\\.[0-9]+Z$\"; \"Z\")]" "[\"$(date -u -r "$said_s" +%Y-%m-%dT%H:%M:%SZ)\"]"
ack_claimed
say s-2 "Task, call the vet"
clock $((20 * 60 * 1000))
late="[{\"requestReceivedAtUnix\":$(date +%s),\"inputText\":\"Task call the vet\",\"outputText\":\"\",\"noteId\":\"n-3\",\"deleted\":false}]"
fake interactions "$late"
poll
claim mac-test
check "found by a poll twenty minutes late, still the webhook's capture" "$BODY" '[.items[] | select(.text | test("vet")) | .id]' '["s-2"]'
ack_claimed
clock 0

# MARK: brief 178 (before review 6, which shows the routes sharing ids: these need the match by words)

# st WORDS TIME [MORE]: one interaction as Stream lists it (2026-11-23: inputText, outputText, noteId, deleted; no id),
# TIME its time field(s), MORE fields after. gone: the same, deleted in Stream. Each JSON is built in a variable first
# (bash 3.2 mangles a quoted $(…) inside "$(…)").
st() { printf '{"inputText":"%s","outputText":"Noted.","noteId":null,"deleted":false,%s%s}' "$1" "$2" "${3:+,$3}"; }
gone() { printf '{"inputText":"%s","outputText":"","noteId":null,"deleted":true,%s}' "$1" "$2"; }
at_unix() { printf '"requestReceivedAtUnix":%s' "$1"; }
iso_ms() { printf '%s.%03dZ' "$(date -u -r "$1" +%Y-%m-%dT%H:%M:%S)" "$2"; }
pending() { keyed GET /inbox/status; printf '%s' "$BODY" | jq -c .pending; }

echo "▸ brief 178, 1: one capture, one task, whatever Stream's listing looks like"
hour_ago=$(($(date +%s) - 3600))
A="Task, renew the library card"
B="Task, order more coffee"
a_t=$(at_unix $hour_ago)
b_t=$(at_unix $((hour_ago + 30)))
a1=$(st "$A" "$a_t")
b1=$(st "$B" "$b_t")
fake interactions "[$a1,$b1]"
poll
claim iphone-test
check "two new interactions, two captures" "$BODY" '[.items[].text | select(test("library card|more coffee"))] | length' '2'
ack_claimed
waiting=$(pending)
# relist NAME A-JSON B-JSON: Stream lists the same two another way.
relist() {
  fake interactions "[$2,$3]"
  poll
  status
  check "$1: nothing new" "$BODY" '.pending' "$waiting"
}
# First every change at once against what was kept, then each alone (Stream's ids, once given, stay).
a6=$(st "task renew the Library Card" "\"timestampMs\":$((hour_ago * 1000 + 250))" '"interactionId":"sx-1"')
b6=$(st "Task: order more coffee!" "\"timestampMs\":$(((hour_ago + 30) * 1000 + 250))" '"interactionId":"sx-2"')
relist "an id added, the words re-cased, the time renamed and in milliseconds, all at once" "$a6" "$b6"
a2=$(st "$A" "$a_t" '"interactionId":"sx-1"')
b2=$(st "$B" "$b_t" '"interactionId":"sx-2"')
relist "Stream adds an id" "$a2" "$b2"
a3=$(st "  task, RENEW the library card " "$a_t")
b3=$(st "TASK order more coffee." "$b_t")
relist "the words trimmed and re-cased" "$a3" "$b3"
a4=$(st "$A" "\"receivedAtMs\":$((hour_ago * 1000 + 437))")
b4=$(st "$B" "\"receivedAtMs\":$(((hour_ago + 30) * 1000 + 437))")
relist "the time under another name, in milliseconds" "$a4" "$b4"
a_iso=$(iso_ms $hour_ago 437)
b_iso=$(iso_ms $((hour_ago + 30)) 437)
a5=$(st "$A" "\"createdAt\":\"$a_iso\"")
b5=$(st "$B" "\"createdAt\":\"$b_iso\"")
relist "the time in ISO 8601 with its milliseconds" "$a5" "$b5"
relist "and as at first" "$a1" "$b1"

echo "▸ brief 178, 1: a listing the relay can't read as before: the past is never new, and status says it"
/bin/sleep 1.1
garage_t=$(at_unix "$(date +%s)")
g_a=$(st "You said: $A" "$a_t")
g_b=$(st "You said: $B" "$b_t")
g_n=$(st "You said: Task, call the garage" "$garage_t")
fake interactions "[$g_n,$g_a,$g_b]"
poll
status
check "only what was said after the last poll that read well is taken" "$BODY" '.pending' "$((waiting + 1))"
check "the poll says why, in words" "$BODY" '.stream.lastError | test("listing changed")' 'true'
poll
status
check "the next poll knows the new listing: nothing new" "$BODY" '.pending' "$((waiting + 1))"
check "and no trouble now" "$BODY" '.stream.lastError' 'null'
check "status still says what happened" "$BODY" '.stream.notice | test("listing changed")' 'true'
claim iphone-test
check "the new capture, once" "$BODY" '[.items[].text | select(test("garage"))]' '["You said: Task, call the garage"]'
ack_claimed

echo "▸ brief 178, 1: the same words a minute apart by the webhook alone are two captures (Stream gave two ids)"
waiting=$(pending)
fish_s=$(date +%s)
say d-1 "Task, feed the fish"
expect "the first" 202 '.status' '"accepted"'
clock 60000
say d-2 "Task, feed the fish"
expect "a minute later, with Stream's next id: a second" 202 '.status' '"accepted"'
d1_t=$(at_unix $fish_s)
d2_t=$(at_unix $((fish_s + 60)))
d1=$(st "Task, feed the fish" "$d1_t")
d2=$(st "Task, feed the fish" "$d2_t")
fake interactions "[$d2,$d1]"
poll
status
check "the poll lists both: nothing more" "$BODY" '.pending' "$((waiting + 2))"
claim iphone-test
ack_claimed
clock 0

echo "▸ brief 178, 2: a poll after an hour, a day or a week of failed polls adds nothing the webhook brought"
offset=0
# gap NAME ID WORDS GAP-MS: a webhook capture, then Stream's MCP down for GAP-MS, then a poll that lists it.
gap() {
  local said item t
  waiting=$(pending)
  say "$2" "$3"
  said=$(($(date +%s) + offset / 1000))
  mode '{"mcpStatus":503}'
  poll
  offset=$((offset + $4))
  clock "$offset"
  poll
  status
  check "$1 on: the polls fail meanwhile" "$BODY" '.stream.lastError | test("503")' 'true'
  mode '{"mcpStatus":0}'
  t=$(at_unix "$said")
  item=$(st "$3" "$t")
  fake interactions "[$item]"
  poll
  status
  check "$1 of failed polls: the first good one adds nothing the webhook brought" "$BODY" '.pending' "$((waiting + 1))"
  claim iphone-test
  ack_claimed
}
gap "an hour" gap-1 "Task, call the plumber" $((61 * 60 * 1000))
gap "a day" gap-2 "Task, book the boiler service" $((24 * 60 * 60 * 1000))
gap "a week" gap-3 "Task, return the rental car" $((7 * 24 * 60 * 60 * 1000 - 60 * 60 * 1000))
clock 0

echo "▸ brief 178, 4: deleted in Stream before any device took it is never a task, whichever route brought it"
waiting=$(pending)
/bin/sleep 1.1
p_t=$(at_unix "$(date +%s)")
p_item=$(st "Task, a note deleted later" "$p_t")
fake interactions "[$p_item]"
poll
status
check "a poll's capture waits" "$BODY" '.pending' "$((waiting + 1))"
p_gone=$(gone "Task, a note deleted later" "$p_t")
fake interactions "[$p_gone]"
poll
status
check "deleted in Stream: the poll's capture waits no more" "$BODY" '.pending' "$waiting"
say del-w "Task, a webhook capture deleted later"
w_t=$(at_unix "$(date +%s)")
w_gone=$(gone "Task, a webhook capture deleted later" "$w_t")
fake interactions "[$w_gone,$p_gone]"
poll
status
check "deleted in Stream: the webhook's capture waits no more" "$BODY" '.pending' "$waiting"
x_t=$(at_unix "$(date +%s)")
x_gone=$(gone "Task, deleted before the webhook came" "$x_t")
fake interactions "[$x_gone,$w_gone,$p_gone]"
poll
say del-x "Task, deleted before the webhook came"
expect "listed as deleted, then the webhook's copy: not kept" 200 '.status' '"duplicate"'
say del-h "Task, taken by a device, then deleted"
claim iphone-test
check "a device holds it" "$BODY" '[.items[].id | select(. == "del-h")]' '["del-h"]'
h_t=$(at_unix "$(date +%s)")
h_gone=$(gone "Task, taken by a device, then deleted" "$h_t")
fake interactions "[$h_gone,$x_gone,$w_gone,$p_gone]"
poll
claim iphone-test
check "deleted while a device held it: never handed over again" "$BODY" '[.items[].id | select(. == "del-h")]' '[]'
status
check "nothing deleted waits" "$BODY" '.pending' "$waiting"

echo "▸ brief 178, 6: only his words and their time are kept"
keep_body='{"text":"Task, mail the forms","interaction_id":"keep-1","reply":"Sure, I will.","summary":"forms"}'
webhook "$(file keep-1.json "$keep_body")"
expect "a webhook capture with more than its words" 202 '.status' '"accepted"'
keyed POST /__test/row -d '{"id":"keep-1"}'
expect "kept: the words handed over and their time, nothing of Stream's body" 200 \
  '.row | {text, body, said: (.captured_at != null)}' '{"text":"Task, mail the forms","body":null,"said":true}'
lease_t=$(at_unix "$(date +%s)")
lease=$(st "Task, sign the lease" "$lease_t")
fake interactions "[$lease]"
poll
claim iphone-test
lease_id=$(printf '%s' "$BODY" | jq -r '[.items[] | select(.text == "Task, sign the lease") | .id][0]')
keyed POST /__test/row -d "{\"id\":\"$lease_id\"}"
expect "a poll's capture: nothing of Stream's reply" 200 '.row | {text, body}' '{"text":"Task, sign the lease","body":null}'
keyed POST /inbox/ack -d "{\"ids\":[\"keep-1\",\"$lease_id\"]}"
expect "both acked" 200 '.acked' '2'

# MARK: brief 178, round 2 (a reviewer's findings, REVIEW-1; still before review 6)

echo "▸ brief 178 r2, 1: a key made of the words alone is no key (the time under a name 0.9.19 didn't read)"
waiting=$(pending)
now_ms=$(($(date +%s) * 1000))
trash1=$(st "Task, take out the trash" "\"receivedAtMs\":$((now_ms - 86400000 + 250))")
fake interactions "[$trash1]"
poll
claim iphone-test
check "Monday's: a capture" "$BODY" '[.items[].text | select(test("trash"))] | length' '1'
ack_claimed
trash2=$(st "Task, take out the trash" "\"receivedAtMs\":$((now_ms + 250))")
fake interactions "[$trash2,$trash1]"
poll
status
check "Tuesday's, the same words a day later: a second capture" "$BODY" '.pending' "$((waiting + 1))"
claim iphone-test
ack_claimed
lawn1=$(st "Task, water the lawn" "\"receivedAtMs\":$((now_ms - 86400000 + 500))" '"interactionId":"lawn-1"')
fake interactions "[$lawn1]"
poll
claim iphone-test
ack_claimed
lawn2=$(st "Task, water the lawn" "\"receivedAtMs\":$((now_ms + 500))" '"interactionId":"lawn-2"')
fake interactions "[$lawn2,$lawn1]"
poll
status
check "two of Stream's ids, the same words a day apart: a second capture" "$BODY" '.pending' "$((waiting + 1))"
claim iphone-test
ack_claimed
same_t=$(at_unix $(($(date +%s) - 30)))
two1=$(st "Task, two at once" "$same_t" '"interactionId":"two-1"')
fake interactions "[$two1]"
poll
claim iphone-test
ack_claimed
two2=$(st "Task, two at once" "$same_t" '"interactionId":"two-2"')
fake interactions "[$two2,$two1]"
poll
status
check "two of Stream's ids, the same words in the same second: two captures (no rule joins two ids)" "$BODY" \
  '.pending' "$((waiting + 1))"
claim iphone-test
ack_claimed
string_s=$(($(date +%s) - 120))
as_string=$(st "Task, an epoch sent as a string" "\"requestReceivedAtUnix\":\"$string_s\"")
fake interactions "[$as_string]"
poll
claim iphone-test
check "an epoch sent as a string is a time" "$BODY" \
  "[.items[] | select(.text | test(\"as a string\")) | .capturedAt | sub(\"\\\\.[0-9]+Z$\"; \"Z\")]" \
  "[\"$(date -u -r "$string_s" +%Y-%m-%dT%H:%M:%SZ)\"]"
ack_claimed
not_a_time=$(st "Task, two numbers that aren't times" "\"durationMs\":$((now_ms - 3600000)),\"wordCount\":$((now_ms / 1000 - 7200))")
fake interactions "[$not_a_time]"
poll
claim iphone-test
check "r2, 6: a duration or a count is never read as the time, however like one it looks" "$BODY" \
  '[.items[] | select(.text | test("aren.t times")) | .capturedAt == .receivedAt]' '[true]'
ack_claimed

echo "▸ brief 178 r2, 4: the poll's copy of a capture is no capture to match against"
waiting=$(pending)
cat_s=$(date +%s)
say cat-1 "Task, feed the cat"
cat1=$(st "Task, feed the cat" "$(at_unix $cat_s)")
fake interactions "[$cat1]"
poll
status
check "the poll's copy is the webhook's capture" "$BODY" '.pending' "$((waiting + 1))"
clock 70000
say cat-2 "Task, feed the cat"
expect "said again 70 s later, Stream's next id: a second capture" 202 '.status' '"accepted"'
cat2=$(st "Task, feed the cat" "$(at_unix $((cat_s + 70)))")
fake interactions "[$cat2,$cat1]"
poll
status
check "two said, two wait" "$BODY" '.pending' "$((waiting + 2))"
claim iphone-test
ack_claimed
clock 0

echo "▸ brief 178 r2, 6: the other route's capture nearest in time is the one"
fern_s=$(date +%s)
say near-1 "Task, repot the fern"
clock 100000
say near-2 "Task, repot the fern"
near2_gone=$(gone "Task, repot the fern" "$(at_unix $((fern_s + 100)))")
near1=$(st "Task, repot the fern" "$(at_unix $fern_s)")
fake interactions "[$near2_gone,$near1]"
poll
claim iphone-test
check "the second deleted in Stream: the first still waits" "$BODY" '[.items[].id | select(startswith("near-"))]' '["near-1"]'
ack_claimed
clock 0

echo "▸ brief 178 r2, 6: the guard: exactly half the listing unknown doesn't fire, one more does"
guard_s=$(($(date +%s) - 7200))
# guard_items WORDS FROM COUNT: COUNT interactions "WORDS 1…", said a second apart from FROM, each after a comma.
guard_items() {
  local i t one out=""
  for i in $(seq 1 "$3"); do
    t=$(at_unix $(($2 + i)))
    one=$(st "$1 $i" "$t")
    out="$out,$one"
  done
  printf '%s' "$out"
}
g_k=$(guard_items "Task, guard known" "$guard_s" 3)
g_u=$(guard_items "Task, guard half" $((guard_s + 10)) 3)
g_v=$(guard_items "Task, guard more" $((guard_s + 20)) 4)
fake interactions "[${g_k#,}]"
poll
waiting=$(pending)
fake interactions "[${g_k#,}$g_u]"
poll
status
check "3 unknown of 6, said two hours ago: all taken (the guard doesn't fire)" "$BODY" '.pending' "$((waiting + 3))"
claim iphone-test
ack_claimed
fake interactions "[${g_k#,}$g_v]"
poll
status
check "4 unknown of 7: it fires, and nothing said two hours ago is taken" "$BODY" \
  '[.pending, (.stream.lastError | test("listing changed"))]' "[$waiting,true]"

echo "▸ brief 178 r2, 5: a capture Stream lists late is never lost when the guard fires"
fake interactions '[]'
poll
waiting=$(pending)
p1=$(date +%s)
/bin/sleep 2
poll
late=$(st "Task, call the bank about the card" "$(at_unix $((p1 - 6)))")
n1=$(st "Task, book the boiler check" "$(at_unix $((p1 + 20)))")
n2=$(st "Task, buy birthday stamps" "$(at_unix $((p1 + 40)))")
clock 60000
fake interactions "[$n2,$n1,$late]"
poll
status
check "three said, three wait: one said 8 s before the last poll and listed after it too" "$BODY" '.pending' "$((waiting + 3))"
claim iphone-test
ack_claimed
clock 0

echo "▸ review 6: the same words from both routes"
say w-a "Buy oat milk"
clock $((5 * 60 * 1000))
fake interactions '[{"id":"m-a","text":"buy  oat milk"}]'
poll
status
expect "said again five minutes later by the other route: both kept" 200 '.pending' '2'
say w-b "Pick up the parcel"
fake interactions '[{"id":"m-b","text":"Pick up the parcel"},{"id":"m-a","text":"buy  oat milk"}]'
poll
status
expect "within three minutes by the other route: one capture" 200 '.pending' '3'
say x-1 "Call Sam"
fake interactions '[{"id":"x-1","text":"Call Sam"},{"id":"m-b","text":"Pick up the parcel"},{"id":"m-a","text":"buy  oat milk"}]'
poll
say y-1 "Pay the rent"
fake interactions '[{"id":"y-2","text":"Pay the rent"},{"id":"x-1","text":"Call Sam"},{"id":"m-b","text":"Pick up the parcel"}]'
poll
status
check "once one id came by both routes, matching words with other ids are two captures" "$BODY" '.pending' '6'
check "the relay knows the routes share ids" "$BODY" '.idsMatch' 'true'
claim mac-test
keyed POST /inbox/ack -d "{\"ids\":$(printf '%s' "$BODY" | jq -c '[.items[].id]')}"
clock 0


echo "▸ review 8: one \"starts with Task\" rule, kept by the relay"
keyed POST /inbox/settings -d '{"onlyStartingWithTask":true}'
expect "the rule is set on the relay" 200 '.settings.onlyStartingWithTask' 'true'
status
check "status says the rule" "$BODY" '.settings.onlyStartingWithTask' 'true'
say r-1 "Remember where I parked"
expect "a capture the rule leaves out: kept nowhere" 200 '.status' '"skipped"'
say r-1 "Remember where I parked"
expect "and it is remembered as seen" 200 '.status' '"duplicate"'
say r-2 "Task, buy milk"
expect "a capture that starts with Task is kept" 202 '.status' '"accepted"'
fake interactions '[{"id":"r-3","text":"Pick up Sam"},{"id":"y-2","text":"Pay the rent"}]'
poll
status
check "the poller follows the rule too" "$BODY" '.pending' '1'
keyed POST /inbox/test
claim mac-test
check "the relay's own test capture counts whatever the rule says" "$BODY" '.items | length' '2'
keyed POST /inbox/ack -d "{\"ids\":$(printf '%s' "$BODY" | jq -c '[.items[].id]')}"
keyed POST /inbox/settings -d '{"onlyStartingWithTask":false}'
expect "the rule is turned off" 200 '.settings.onlyStartingWithTask' 'false'
keyed POST /inbox/settings -d '{"onlyStartingWithTask":"yes"}'
expect "a rule that isn't true or false: 400" 400

echo "▸ 2026-11-23: wake words (Task, Jarvis, TARS), chosen on the relay"
status
check "Task until others are chosen" "$BODY" '.settings.wakeWords' '["task"]'
keyed POST /inbox/settings -d '{"onlyStartingWithTask":true,"wakeWords":["tars","jarvis"]}'
expect "the rule and the words are set, in their own order" 200 '.settings' '{"onlyStartingWithTask":true,"wakeWords":["jarvis","tars"]}'
keyed POST /inbox/settings -d '{"onlyStartingWithTask":true}'
expect "the rule alone, as HITList 0.9.18 sends it, keeps the words" 200 '.settings.wakeWords' '["jarvis","tars"]'
say k-1 "Jarvis, buy milk tomorrow."
expect "Jarvis: kept" 202 '.status' '"accepted"'
say k-2 "Hey TARS call mom at 5"
expect "Hey TARS: kept" 202 '.status' '"accepted"'
say k-3 "T.A.R.S., feed the cat"
expect "T.A.R.S.: kept" 202 '.status' '"accepted"'
say k-4 "Task, water the plants"
expect "Task, not chosen now: left in Stream" 200 '.status' '"skipped"'
say k-5 "Jarvisville road trip"
expect "a longer word isn't Jarvis" 200 '.status' '"skipped"'
claim mac-test
check "handed over as Task: and the rest, which every HITList reads" "$BODY" '[.items[] | select(.id | startswith("k-")) | .text]' '["Task: buy milk tomorrow.","Task: call mom at 5","Task: feed the cat"]'
ack_claimed
keyed POST /inbox/settings -d '{"onlyStartingWithTask":false}'
say k-6 "Jarvis, call Sam"
say k-7 "Remember where I parked the car"
claim mac-test
check "rule off: every capture, and a chosen word still goes" "$BODY" '[.items[] | select(.id | startswith("k-")) | .text]' '["Task: call Sam","Remember where I parked the car"]'
ack_claimed
keyed POST /inbox/settings -d '{"wakeWords":[]}'
expect "no word: 400" 400
keyed POST /inbox/settings -d '{"wakeWords":["siri"]}'
expect "a word the relay doesn't know: 400" 400
keyed POST /inbox/settings -d '{}'
expect "nothing to set: 400" 400
keyed POST /inbox/settings -d '{"wakeWords":["task"]}'
expect "back to Task" 200 '.settings' '{"onlyStartingWithTask":false,"wakeWords":["task"]}'

echo "▸ review 11: a server that differs"
mode '{"clientSecret":true,"noRefreshToken":true}'
connect
if [ "$STATUS" = 200 ]; then pass "a registration with a client secret signs in"; else fail "a registration with a client secret signs in" "HTTP $STATUS: ${BODY:0:200}"; fi
log=$(fakelog)
check "registered again on this connect" "$log" '.registrations | length' '2'
check "the secret went with the code" "$log" '[.grants[] | select(.grant_type == "authorization_code")] | last | .secret' 'true'
status
check "a sign-in with no refresh token is flagged" "$BODY" '.stream.refreshable' 'false'
mode '{"clientSecret":false,"noRefreshToken":false,"mcpDelayMs":4000}'
keyed POST /stream/connect-link
link=$(printf '%s' "$BODY" | jq -r .url)
authorize=$(curl -sS -o /dev/null -w '%{redirect_url}' "$link")
callback=$(curl -sS -o /dev/null -w '%{redirect_url}' "$authorize")
req GET "${callback#"$BASE"}"
if [ "$STATUS" = 200 ] && [ "$(echo "$SECONDS_TAKEN < 2" | bc)" = 1 ]; then pass "the callback page answers at once (${SECONDS_TAKEN}s), the first poll goes on behind it"
else fail "the callback page answers at once" "HTTP $STATUS in ${SECONDS_TAKEN}s"; fi
mode '{"mcpDelayMs":0}'
/bin/sleep 9
mode '{"sse":true}'
fake interactions '[{"id":"sse-1","text":"Read over an event stream"}]'
start=$(date +%s)
poll 25
took=$(($(date +%s) - start))
status
if [ "$took" -lt 5 ]; then pass "an event stream that stays open: read to its answer and no further (${took}s)"; else fail "an event stream that stays open" "the poll took ${took}s"; fi
check "the event's interaction was taken" "$BODY" '.pending' '1'
mode '{"sse":false}'
claim mac-test
keyed POST /inbox/ack -d '{"ids":["sse-1"]}'

echo "▸ review 10: a poll still out when Stream is reconnected"
grant_before=$(fakelog | jq '.grantCount')
fake expire
mode "{\"refreshDelayMs\":3000,\"refuseRefreshGrant\":$grant_before}"
poll 20 &
slow=$!
/bin/sleep 0.5
connect
expect "reconnected while the old poll waits" 200
wait "$slow"
mode '{"refreshDelayMs":0,"refuseRefreshGrant":null}'
fake interactions '[{"id":"after-race","text":"Said after the reconnect"}]'
poll
status
check "the new sign-in survived the old poll" "$BODY" '.stream | {connected, lastError}' '{"connected":true,"lastError":null}'
check "the newest grant is the one in use" "$(fakelog)" '(.accessGrants | last) == .grantCount' 'true'
claim mac-test
keyed POST /inbox/ack -d '{"ids":["after-race"]}'

# MARK: wake-ups

echo "▸ wake-ups: an Apple background push when a capture arrives (a Mac's token: woken at once)"
MAC="aa$(openssl rand -hex 31)"
STALE="bb$(openssl rand -hex 31)"
WRONG="cc$(openssl rand -hex 31)"
mac_push="{\"token\":\"$MAC\",\"environment\":\"development\",\"platform\":\"macOS\"}"
status
check "status: pushes configured" "$BODY" '.push.configured' 'true'
claim mac-test "$mac_push"
expect "a claim registers the device's push token" 200 '.push | {configured, registered}' '{"configured":true,"registered":true}'
say push-1 "Water the plants"
if wait_token "$MAC" 1; then pass "a capture wakes the device"; else fail "a capture wakes the device" "$(fakelog | jq -c .pushes)"; fi
check "headers, payload and the provider token verify" "$(fakelog)" "[.pushes[] | select(.token == \"$MAC\")][0] | {token, problems}" "{\"token\":\"$MAC\",\"problems\":[]}"
say push-2 "Call the bank"
/bin/sleep 1
check "a second capture within 30 s before the device claims: no second push" "$(token_pushes "$MAC")" '.' '1'
claim mac-test "$mac_push"
say push-3 "Book a table"
if wait_token "$MAC" 2; then pass "after the device claimed, the next capture wakes it again"; else fail "after the device claimed, the next capture wakes it again"; fi
claim mac-test "$mac_push"
mode '{"apnsDelayMs":3000}'
say push-5 "A webhook while Apple is slow"
if [ "$(echo "$SECONDS_TAKEN < 1" | bc)" = 1 ]; then pass "the webhook still answers at once while Apple is slow (${SECONDS_TAKEN}s)"
else fail "the webhook still answers at once while Apple is slow" "${SECONDS_TAKEN}s"; fi
mode '{"apnsDelayMs":0}'
/bin/sleep 4
claim stale-device "{\"token\":\"$STALE\",\"environment\":\"production\",\"platform\":\"macOS\"}"
claim wrong-device "{\"token\":\"$WRONG\",\"environment\":\"production\",\"platform\":\"macOS\"}"
status
check "three devices registered" "$BODY" '.push.devices' '3'
mode "{\"apns\":{\"$STALE\":[410,\"Unregistered\"],\"$WRONG\":[400,\"BadDeviceToken\"]}}"
claim mac-test "$mac_push"
say push-6 "Pay the gas bill"
wait_token "$WRONG" 2
/bin/sleep 1
status
check "410, and BadDeviceToken at both services: those tokens aren't woken again" "$BODY" '.push.devices' '1'
check "the last push was sent" "$BODY" '.push.lastSentAt != null' 'true'
mode '{"apnsExpireOnce":true}'
claim mac-test "$mac_push"
before=$(token_pushes "$MAC")
say push-7 "Buy stamps"
if wait_token "$MAC" $((before + 2)); then pass "an expired provider token is made again and the push sent"; else fail "an expired provider token is made again and the push sent" "$(fakelog | jq -c '.pushes[-2:]')"; fi
check "the retry verified" "$(fakelog)" "[.pushes[] | select(.token == \"$MAC\")] | last | .problems" '[]'
before=$(token_pushes "$MAC")
clock 31000
say push-8 "Renew the passport"
if wait_token "$MAC" $((before + 1)); then pass "31 s on, a device that hasn't claimed is woken again"; else fail "31 s on, a device that hasn't claimed is woken again"; fi
claim mac-test "$mac_push"
ack_claimed
clock 0

echo "▸ round 3, 3: a wake-up counts once Apple has taken it, and its trouble is said"
SANDBOXED="dd$(openssl rand -hex 31)"
NOWHERE="ee$(openssl rand -hex 31)"
mode "{\"apnsTokens\":{\"$SANDBOXED\":\"sandbox\",\"$NOWHERE\":\"nowhere\"}}"
# mac_claim DEVICE TOKEN: a Mac that says "production" (a Release build signed for development says so too).
mac_claim() { claim "$1" "{\"token\":\"$2\",\"environment\":\"production\",\"platform\":\"macOS\"}"; }
mac_claim mac-dev "$SANDBOXED"
check "a new token is registered, not yet proved" "$BODY" '.push | {registered, lastOkAt, lastError}' '{"registered":true,"lastOkAt":null,"lastError":null}'
say r3w-1 "Water the ferns"
wait_token "$SANDBOXED" 2
check "refused as BadDeviceToken at one push service, it is tried at the other" "$(fakelog)" "[.pushes[] | select(.token == \"$SANDBOXED\") | .host]" '["production","sandbox"]'
mac_claim mac-dev "$SANDBOXED"
check "the device's claim says it was woken" "$BODY" '.push | (.lastOkAt != null) and .registered and (.lastError == null)' 'true'
ack_claimed
say r3w-2 "Water the palms"
wait_token "$SANDBOXED" 3
/bin/sleep 0.5
check "the service that took it is remembered" "$(fakelog)" "[.pushes[] | select(.token == \"$SANDBOXED\") | .host] | .[2:]" '["sandbox"]'
status
check "status: each device's own state" "$BODY" '[.push.byDevice[] | select(.device == "mac-dev") | (.lastOkAt != null) and (.lastError == null) and (.refused | not)]' '[true]'
mac_claim mac-dead "$NOWHERE"
say r3w-3 "Feed the cat"
wait_token "$NOWHERE" 2
/bin/sleep 0.5
status
check "a token refused at both services is said, with its device" "$BODY" '.push.lastError | test("mac-dead") and test("BadDeviceToken")' 'true'
check "and in that device's own state" "$BODY" '[.push.byDevice[] | select(.device == "mac-dead") | .refused]' '[true]'
mac_claim mac-dead "$NOWHERE"
check "its claim says it can't be woken, and why" "$BODY" '.push | {registered, why: (.lastError != null)}' '{"registered":false,"why":true}'
ack_claimed
dead_before=$(token_pushes "$NOWHERE")
say r3w-4 "Feed the dog"
/bin/sleep 1
check "a refused token isn't pushed again" "$(token_pushes "$NOWHERE")" '.' "$dead_before"
keyed POST /__test/push-key -d '{"key":"not a key"}'
expect "test mode: a push key that can't be used" 200
mac_claim mac-dev "$SANDBOXED"
say r3w-5 "Call the vet"
/bin/sleep 1
status
check "a push key that can't be used is said" "$BODY" '.push.lastError | test("push key")' 'true'
check "with the device it was waking" "$BODY" '.push.lastError | test("mac-dev")' 'true'
check "and in that device's own state" "$BODY" '[.push.byDevice[] | select(.device == "mac-dev") | .lastError | test("push key")]' '[true]'
mac_claim mac-dev "$SANDBOXED"
check "and in its claim" "$BODY" '.push.lastError | test("push key")' 'true'
keyed POST /__test/push-key -d '{"key":null}'
sent=$(token_pushes "$SANDBOXED")
say r3w-6 "Book the vet"
wait_token "$SANDBOXED" $((sent + 1))
/bin/sleep 0.5
status
check "a usable key again: its trouble goes" "$BODY" '(.push.lastError // "") | test("push key") | not' 'true'
mac_claim mac-dev "$SANDBOXED"
check "and the device is woken again" "$BODY" '.push.lastError' 'null'
ack_claimed
claim iphone-test
ack_claimed
claim stale-device
ack_claimed

echo "▸ round 3, 7: a Mac is woken at once; an iPhone only for what no device has taken"
PHONE="ff$(openssl rand -hex 31)"
phone_push="{\"token\":\"$PHONE\",\"environment\":\"development\",\"platform\":\"iOS\"}"
mine='[.items[] | select(.id | startswith("s7-")) | .id] | sort'
B=$((10 * 60 * 1000)) # ten minutes on: every Mac claim above is more than two minutes old
clock $B
claim iphone-7 "$phone_push"
ack_claimed
macs=$(token_pushes "$MAC")
say s7-1 "Pick up the dry cleaning"
wait_token "$MAC" $((macs + 1))
check "a Mac is woken at once" "$(token_pushes "$MAC")" '.' "$((macs + 1))"
check "an iPhone isn't, yet" "$(token_pushes "$PHONE")" '.' '0'
# 20 s, not 29: the inbox's real alarm runs on the real clock, so a check 1 s before the wake-up raced the time this
# Mac took between the capture and here (it failed under load, 2026-11-30).
clock $((B + 20000)); alarm
/bin/sleep 0.5
check "20 s on: still not" "$(token_pushes "$PHONE")" '.' '0'
clock $((B + 31000)); alarm
wait_token "$PHONE" 1
check "30 s on and no device took it: the iPhone is woken" "$(token_pushes "$PHONE")" '.' '1'
claim iphone-7 "$phone_push"
ack_claimed
say s7-2 "Return the library books"
claim mac-test "$mac_push"
expect "the Mac takes the next one within 30 s" 200 "$mine" '["s7-2"]'
ack_claimed
clock $((B + 62000)); alarm
/bin/sleep 0.5
check "taken by the Mac: the iPhone isn't woken" "$(token_pushes "$PHONE")" '.' '1'
say s7-3 "Buy batteries"
clock $((B + 93000)); alarm
/bin/sleep 0.5
check "a Mac claimed in the last two minutes: 30 s on, the iPhone still waits" "$(token_pushes "$PHONE")" '.' '1'
clock $((B + 138000)); alarm
wait_token "$PHONE" 2
check "75 s on and still no device's: the iPhone is woken" "$(token_pushes "$PHONE")" '.' '2'
claim iphone-7 "$phone_push"
ack_claimed
C=$((B + 400000)) # the Mac's last claim is over two minutes old again
clock $C
say s7-4 "Charge the camera"
clock $((C + 10000))
say s7-5 "Pack the tripod"
clock $((C + 31000)); alarm
wait_token "$PHONE" 3
clock $((C + 41000)); alarm
/bin/sleep 0.5
check "two captures 10 s apart: one wake-up (a device at most every 30 s)" "$(token_pushes "$PHONE")" '.' '3'
claim iphone-7 "$phone_push"
expect "and the iPhone takes both" 200 "$mine" '["s7-4","s7-5"]'
ack_claimed
clock $((C + 300000))
claim iphone-7 "$phone_push"
say s7-6 "Water the window boxes"
start=$(date +%s)
if wait_token "$PHONE" 4 40; then pass "the inbox's own alarm wakes the iPhone ($(($(date +%s) - start)) s on, nothing run by hand)"
else fail "the inbox's own alarm wakes the iPhone" "no push in 40 s"; fi
claim iphone-7 "$phone_push"
ack_claimed
clock 0

echo "▸ round 3, 4: a claim left unacked: its device is woken again at 10 and 40 minutes, and it holds an hour"
mine4='[.items[] | select(.id | startswith("h4-")) | .id]'
D=$((30 * 60 * 1000))
clock $D
claim iphone-7 "$phone_push"
ack_claimed
say h4-1 "Renew the car insurance"
claim iphone-7 "$phone_push"
expect "the iPhone takes it, and its ack is lost" 200 "$mine4" '["h4-1"]'
held=$(token_pushes "$PHONE")
clock $((D + 9 * 60 * 1000)); alarm
/bin/sleep 0.5
check "9 minutes on: not woken" "$(token_pushes "$PHONE")" '.' "$held"
clock $((D + 10 * 60 * 1000 + 1000)); alarm
wait_token "$PHONE" $((held + 1))
check "10 minutes on, still unacked: the iPhone is woken again (its check sends the ack first)" "$(token_pushes "$PHONE")" '.' "$((held + 1))"
clock $((D + 31 * 60 * 1000))
claim mac-test "$mac_push"
check "31 minutes on, the Mac gets nothing: the claim holds an hour" "$BODY" "$mine4" '[]'
clock $((D + 40 * 60 * 1000 + 1000)); alarm
wait_token "$PHONE" $((held + 2))
check "40 minutes on, still unacked: woken again" "$(token_pushes "$PHONE")" '.' "$((held + 2))"
clock $((D + 61 * 60 * 1000))
claim mac-test "$mac_push"
check "an hour on, another device may take it" "$BODY" "$mine4" '["h4-1"]'
ack_claimed
say h4-2 "Book the dentist"
claim iphone-7 "$phone_push"
ack_claimed
acked=$(token_pushes "$PHONE")
clock $((D + 72 * 60 * 1000)); alarm
/bin/sleep 0.5
check "acked at once: no wake-up 10 minutes on" "$(token_pushes "$PHONE")" '.' "$acked"
clock 0

echo "▸ brief 178, 3: while no device has taken a capture, the iPhone is woken again, a bounded number of times"
E=$((3 * 60 * 60 * 1000)) # three hours on: every Mac claim above is over two minutes old
clock $E
claim iphone-7 "$phone_push"
ack_claimed
first=$(token_pushes "$PHONE")
say w3-1 "Renew the parking permit"
clock $((E + 31000)); alarm
wait_token "$PHONE" $((first + 1))
check "30 s on, unclaimed: woken" "$(token_pushes "$PHONE")" '.' "$((first + 1))"
clock $((E + 4 * 60000)); alarm
/bin/sleep 0.5
check "4 minutes on: not yet again" "$(token_pushes "$PHONE")" '.' "$((first + 1))"
clock $((E + 31000 + 5 * 60000 + 2000)); alarm
wait_token "$PHONE" $((first + 2))
check "about 5 minutes after the first, still unclaimed: woken again" "$(token_pushes "$PHONE")" '.' "$((first + 2))"
clock $((E + 31000 + 20 * 60000 + 2000)); alarm
wait_token "$PHONE" $((first + 3))
check "about 20 minutes after the first: woken a third time" "$(token_pushes "$PHONE")" '.' "$((first + 3))"
clock $((E + 59 * 60000)); alarm
/bin/sleep 0.5
check "and no more after that" "$(token_pushes "$PHONE")" '.' "$((first + 3))"
claim iphone-7 "$phone_push"
expect "it still waits for a device" 200 '[.items[] | select(.id | startswith("w3-")) | .id]' '["w3-1"]'
ack_claimed
F=$((E + 2 * 60 * 60 * 1000))
clock $F
mode "{\"apns\":{\"$PHONE\":[503,\"ServiceUnavailable\"]}}"
first=$(token_pushes "$PHONE")
say w3-2 "Collect the dry cleaning"
clock $((F + 31000)); alarm
wait_token "$PHONE" $((first + 1))
mode '{"apns":{}}'
clock $((F + 31000 + 62000)); alarm
wait_token "$PHONE" $((first + 2))
check "Apple didn't take it (503): tried again a minute on, before the 5-minute wake-up" "$(token_pushes "$PHONE")" '.' "$((first + 2))"
claim iphone-7 "$phone_push"
ack_claimed
clock $((F + 31000 + 6 * 60000)); alarm
/bin/sleep 0.5
check "taken: no more wake-ups" "$(token_pushes "$PHONE")" '.' "$((first + 2))"
G=$((F + 2 * 60 * 60 * 1000))
clock $G
first=$(token_pushes "$PHONE")
say w3-3 "Water the herbs"
clock $((G + 31000)); alarm
wait_token "$PHONE" $((first + 1))
claim mac-test "$mac_push"
expect "the Mac takes it" 200 '[.items[] | select(.id | startswith("w3-")) | .id]' '["w3-3"]'
clock $((G + 31000 + 5 * 60000 + 2000)); alarm
/bin/sleep 0.5
check "held by the Mac: the iPhone isn't woken again" "$(token_pushes "$PHONE")" '.' "$((first + 1))"
claim mac-test "$mac_push"
ack_claimed
clock 0

echo "▸ brief 178, 8: two sendings that both find the provider token due sign it once"
H=$((12 * 60 * 60 * 1000)) # past every clock above, so a device pushed then is due now
clock $H
keyed POST /__test/push-key -d '{"key":null}'
keyed POST /__test/sign-delay -d '{"ms":1500}'
expect "test mode: signing waits 1.5 s" 200 '.ok' 'true'
MAC2="ab$(openssl rand -hex 31)"
claim mac-test "$mac_push"
ack_claimed
sent=$(pushes)
mac_sent=$(token_pushes "$MAC")
say j8-1 "Book the plumber" # wakes mac-test: its sending waits to sign
claim mac-two "{\"token\":\"$MAC2\",\"environment\":\"development\",\"platform\":\"macOS\"}"
say j8-2 "Call the plumber back" # mac-test was pushed a moment ago: only mac-two, a second sending, meanwhile
wait_token "$MAC2" 1
wait_token "$MAC" $((mac_sent + 1))
/bin/sleep 0.5
check "two sendings at once (the first one's Mac, then mac-two)" "$(fakelog)" \
  "[.pushes[$sent:][] | .token] | (any(. == \"$MAC\") and any(. == \"$MAC2\"))" 'true'
check "one provider token" "$(fakelog)" "[.pushes[$sent:][] | .jwt] | unique | length" '1'
keyed POST /__test/sign-delay -d '{"ms":0}'
claim mac-test "$mac_push"
ack_claimed
claim mac-two
ack_claimed
clock 0

echo "▸ brief 178 r2, 6: a Mac's wake-up Apple didn't take is tried once more, a minute on, and only once"
M=$((14 * 60 * 60 * 1000)) # past every clock above
clock $M
MAC3="ac$(openssl rand -hex 31)"
mac3_push="{\"token\":\"$MAC3\",\"environment\":\"development\",\"platform\":\"macOS\"}"
claim mac-retry "$mac3_push"
ack_claimed
mode "{\"apns\":{\"$MAC3\":[503,\"ServiceUnavailable\"]}}"
first=$(token_pushes "$MAC3")
say mr-1 "Ring the dentist"
wait_token "$MAC3" $((first + 1))
check "woken at once; Apple answered 503" "$(token_pushes "$MAC3")" '.' "$((first + 1))"
/bin/sleep 1
mode '{"apns":{}}'
clock $((M + 62000)); alarm
wait_token "$MAC3" $((first + 2))
check "a minute on: tried once more" "$(token_pushes "$MAC3")" '.' "$((first + 2))"
clock $((M + 30 * 60000)); alarm
/bin/sleep 0.5
check "and only that once" "$(token_pushes "$MAC3")" '.' "$((first + 2))"
claim mac-retry "$mac3_push"
ack_claimed

echo "▸ brief 178 r2, 6: a provider token Apple calls expired is replaced once, whichever sending finds it"
X=$((M + 2 * 60 * 60 * 1000))
clock $X
keyed POST /__test/push-key -d '{"key":null}'
sent=$(pushes)
mac_before=$(token_pushes "$MAC")
say xp-0 "Sign a provider token"
wait_token "$MAC" $((mac_before + 1))
/bin/sleep 0.5
first_jwt=$(fakelog | jq -r "[.pushes[$sent:][] | .jwt][0]")
# Apple now calls that token expired, and answers mac-test's push in 0.5 s and mac-two's in 1.5 s: mac-two's sending
# began with the old token and hears it is expired after mac-test's sending has signed a new one.
mode "{\"expireJwt\":\"$first_jwt\",\"apnsDelayFor\":{\"$MAC\":500,\"$MAC2\":1500}}"
sent=$(pushes)
two_sent=$(token_pushes "$MAC2")
claim mac-test "$mac_push"
ack_claimed
say xp-1 "Book the window cleaner"
claim mac-two "{\"token\":\"$MAC2\",\"environment\":\"development\",\"platform\":\"macOS\"}"
ack_claimed
say xp-2 "Call the window cleaner back"
wait_token "$MAC2" $((two_sent + 2))
/bin/sleep 0.5
check "both sendings were refused the old token and sent again" "$(fakelog)" \
  "[.pushes[$sent:][] | select(.expired)] | length" '2'
check "two token fingerprints in all: the old one and one new" "$(fakelog)" "[.pushes[$sent:][] | .jwt] | unique | length" '2'
mode '{"expireJwt":null,"apnsDelayFor":{}}'
claim mac-test "$mac_push"
ack_claimed
claim mac-two
ack_claimed
clock 0

echo "▸ review 2: a session the server forgets doesn't spin the relay"
mode '{"sessionIds":true,"session404":true}'
fake expire
connect
calls=$(fakelog | jq '.methods | length')
start=$(date +%s)
poll 25
took=$(($(date +%s) - start))
status
check "the trouble is said" "$BODY" '.stream.lastError | test("session")' 'true'
after=$(fakelog | jq '.methods | length')
refused=$(fakelog | jq '.session404s')
if [ "$refused" -le 10 ] && [ "$took" -lt 20 ]; then pass "a few calls and done ($((after - calls)) calls, $refused refused in all, ${took}s)"
else fail "a few calls and done" "$refused requests refused for their session; this poll ${took}s"; fi
req GET /
expect "the relay still answers" 200 '.ok' 'true'

echo
echo "$passes passed, $failures failed"
[ "$failures" = 0 ]
