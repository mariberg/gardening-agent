#!/usr/bin/env bash
#
# Smoke test for a deployed Gardening Agent stack.
#
# Calls every in-scope /api/v1 endpoint with a real Cognito ID token and checks
# status codes and response shapes. Replaces the old validate-deployment.sh
# (which only validated CloudFormation templates, not a running stack).
#
# Usage:
#   BASE=https://<id>.execute-api.<region>.amazonaws.com/<stage>/api/v1 \
#   ID_TOKEN=<cognito id token> \
#   ./scripts/smoke_test.sh
#
# Environment:
#   BASE          (required) API base URL. This is the `ApiGatewayUrl` stack output
#                 (it ends in /api/v1). A stage URL without /api/v1, as used in
#                 frontend/config.json, is accepted too: /api/v1 is appended.
#   ID_TOKEN      (required) Cognito *ID* token (not the access token) of a user that
#                 already has a UserProfiles item (see scripts/seed_demo_data.py).
#   SPECIES_ID    (optional) Species used for the test plant. Default: plant#rose
#                 (seeded by scripts/seed_species.py).
#   CHAT_TIMEOUT  (optional) Seconds to poll the chat turn. Default: 120.
#   CHAT_INTERVAL (optional) Seconds between polls. Default: 2.
#
# Tools: bash, curl, and either jq or python3. jq is used when present; otherwise
# the script falls back to python3 for JSON checks. It exits with an error if
# neither is available.
#
# Side effects (the API has no delete for these, so they are marked, not removed):
#   - POST /plants creates one plant with the nickname "smoke-test-<timestamp>".
#   - It gets one action log and one watered log whose notes start "[smoke-test]".
#   - POST /care-instructions creates one instruction titled "[smoke-test] ...".
#   - POST /agent/session-open regenerates the garden's dashboard summary and
#     today's watering tasks (an AI-written refresh, as the app does at launch).
#   - PATCH /users/me is a round trip: it writes back the values it just read.
#   - The chat thread is created and then deleted through the API.
# The IDs of everything created are printed at the end so they can be removed
# by hand (DynamoDB console / CLI) if wanted. Run it against a dev stack.
#
# The token is never printed: it is passed to curl through a 0600 header file,
# not on the command line, and tracing is switched off.
#
# Exit status: 0 when every check passed, 1 when any check failed, 2 on usage or
# environment errors.
#
# Requirements: 14.4

set -euo pipefail
set +x

# ---------------------------------------------------------------------------
# Setup
# ---------------------------------------------------------------------------

if [ -z "${BASE:-}" ] || [ -z "${ID_TOKEN:-}" ]; then
  echo "usage: BASE=<api base url> ID_TOKEN=<cognito id token> $0" >&2
  echo "  BASE is the ApiGatewayUrl stack output (ends in /api/v1)." >&2
  exit 2
fi

for tool in curl; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    echo "error: '$tool' is required but not installed." >&2
    exit 2
  fi
done

if command -v jq >/dev/null 2>&1; then
  JSON_TOOL=jq
elif command -v python3 >/dev/null 2>&1; then
  JSON_TOOL=python3
else
  echo "error: either 'jq' or 'python3' is required for JSON checks." >&2
  exit 2
fi

BASE="${BASE%/}"
case "$BASE" in
  */api/v1) ;;
  *) BASE="$BASE/api/v1" ;;
esac

SPECIES_ID="${SPECIES_ID:-plant#rose}"
CHAT_TIMEOUT="${CHAT_TIMEOUT:-120}"
CHAT_INTERVAL="${CHAT_INTERVAL:-2}"
MARK="smoke-test"
STAMP="$(date -u +%Y%m%d-%H%M%S)"

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT
HEADER_FILE="$WORK_DIR/auth_header"
BODY_FILE="$WORK_DIR/body.json"
( umask 077; printf 'Authorization: Bearer %s\n' "$ID_TOKEN" > "$HEADER_FILE" )

PASS_COUNT=0
FAIL_COUNT=0
STATUS=""
LAST_OK=0

if [ -t 1 ]; then
  C_GREEN=$'\033[0;32m'; C_RED=$'\033[0;31m'; C_DIM=$'\033[2m'; C_OFF=$'\033[0m'
else
  C_GREEN=""; C_RED=""; C_DIM=""; C_OFF=""
fi

# ---------------------------------------------------------------------------
# Output helpers
# ---------------------------------------------------------------------------

pass() {
  PASS_COUNT=$((PASS_COUNT + 1))
  LAST_OK=1
  printf '%sPASS%s  %s\n' "$C_GREEN" "$C_OFF" "$1"
}

fail() {
  FAIL_COUNT=$((FAIL_COUNT + 1))
  LAST_OK=0
  printf '%sFAIL%s  %s\n' "$C_RED" "$C_OFF" "$1"
  if [ -n "${2:-}" ]; then
    printf '      %s%s%s\n' "$C_DIM" "$2" "$C_OFF"
  fi
}

section() {
  printf '\n== %s ==\n' "$1"
}

# First 300 characters of the last response body, on one line.
body_excerpt() {
  head -c 300 "$BODY_FILE" 2>/dev/null | tr '\n' ' ' || true
}

# ---------------------------------------------------------------------------
# JSON helper (jq, or python3 when jq is absent)
#
#   json_q <file> <dot.path> <op>
#
# Path elements are object keys or array indexes ("created.0.action_id"); an
# empty path is the document itself. Ops:
#   value   the value (strings raw, other types as compact JSON; "null" if missing)
#   type    null | boolean | number | string | array | object | invalid
#   has     true when the path's parent is an object that has the last key
#   length  length of an array/object/string
# Prints "invalid" for a body that is not JSON.
# ---------------------------------------------------------------------------

PY_JSON_Q='
import json, sys
path_s, op = sys.argv[1], sys.argv[2]
try:
    doc = json.load(sys.stdin)
except Exception:
    print("invalid" if op == "type" else "null"); sys.exit(0)
path = [] if path_s == "" else path_s.split(".")
def walk(node, keys):
    for k in keys:
        if isinstance(node, dict) and k in node:
            node = node[k]
        elif isinstance(node, list) and k.isdigit() and int(k) < len(node):
            node = node[int(k)]
        else:
            return False, None
    return True, node
found, val = walk(doc, path)
if op == "has":
    pf, parent = walk(doc, path[:-1])
    print("true" if pf and isinstance(parent, dict) and path and path[-1] in parent else "false")
elif op == "type":
    t = {type(None): "null", bool: "boolean", int: "number", float: "number",
         str: "string", list: "array", dict: "object"}
    print(t[type(val)] if found else "null")
elif op == "length":
    print(len(val) if found and isinstance(val, (list, dict, str)) else 0)
else:
    print(val if isinstance(val, str) else json.dumps(val))
'

json_q() {
  local file="$1" path="$2" op="$3"
  if [ "$JSON_TOOL" = jq ]; then
    jq -r --arg p "$path" --arg op "$op" '
      ($p | if . == "" then [] else split(".") | map(if test("^[0-9]+$") then tonumber else . end) end) as $path
      | (try getpath($path) catch null) as $v
      | if $op == "has" then
          (($path | length) > 0
           and ((try getpath($path[:-1]) catch null) | type) == "object"
           and ((try getpath($path[:-1]) catch null) | has($path[-1] | tostring)))
        elif $op == "type" then ($v | type)
        elif $op == "length" then (try ($v | length) catch 0)
        else (if $v == null then "null" elif ($v | type) == "string" then $v else ($v | tojson) end)
        end
    ' < "$file" 2>/dev/null || { [ "$op" = type ] && echo invalid || echo null; }
  else
    python3 -c "$PY_JSON_Q" "$path" "$op" < "$file" 2>/dev/null || echo null
  fi
}

# ---------------------------------------------------------------------------
# HTTP helpers
# ---------------------------------------------------------------------------

# http <METHOD> <path> [json-body] [auth: yes|none|bad]
# Sets STATUS (e.g. 200, or 000 when curl itself failed) and writes the body to
# $BODY_FILE. Never prints the token.
http() {
  local method="$1" path="$2" body="${3:-}" auth="${4:-yes}"
  local args=(-sS -o "$BODY_FILE" -w '%{http_code}' --connect-timeout 10 --max-time 40 -X "$method")
  case "$auth" in
    yes) args+=(-H "@$HEADER_FILE") ;;
    bad) args+=(-H "Authorization: Bearer not-a-real-token") ;;
    none) ;;
  esac
  if [ -n "$body" ]; then
    args+=(-H "Content-Type: application/json" --data "$body")
  fi
  : > "$BODY_FILE"
  STATUS="$(curl "${args[@]}" "$BASE$path" 2>"$WORK_DIR/curl_err")" || STATUS="000"
  if [ "$STATUS" = "000" ] && [ -s "$WORK_DIR/curl_err" ]; then
    head -c 200 "$WORK_DIR/curl_err" > "$BODY_FILE"
  fi
}

# expect <label> <expected-status> <METHOD> <path> [json-body] [auth]
# Makes the call and records PASS/FAIL on the status code. LAST_OK tells the
# caller whether to go on with checks on the body.
expect() {
  local label="$1" want="$2"
  shift 2
  http "$@"
  if [ "$STATUS" = "$want" ]; then
    pass "$label ($1 $2 -> $STATUS)"
  else
    fail "$label ($1 $2 -> $STATUS, expected $want)" "$(body_excerpt)"
  fi
}

# check_json <label> <dot.path> <op> <expected>   (checks the last response body)
check_json() {
  local label="$1" path="$2" op="$3" want="$4" got
  got="$(json_q "$BODY_FILE" "$path" "$op")"
  if [ "$got" = "$want" ]; then
    pass "$label"
  else
    fail "$label" "'${path:-<body>}' $op: expected '$want', got '$got'"
  fi
}

# Same, but a number/length that must be >= a minimum.
check_json_min() {
  local label="$1" path="$2" op="$3" min="$4" got
  got="$(json_q "$BODY_FILE" "$path" "$op")"
  case "$got" in
    ''|*[!0-9]*) fail "$label" "'$path' $op: expected a number >= $min, got '$got'" ;;
    *)
      if [ "$got" -ge "$min" ]; then pass "$label"; else
        fail "$label" "'$path' $op: expected >= $min, got '$got'"
      fi
      ;;
  esac
}

# Non-empty string at <path> in the last response; sets REPLY_VALUE on success.
extract_string() {
  local label="$1" path="$2" got
  got="$(json_q "$BODY_FILE" "$path" value)"
  if [ -n "$got" ] && [ "$got" != "null" ] && [ "$(json_q "$BODY_FILE" "$path" type)" = "string" ]; then
    REPLY_VALUE="$got"
    pass "$label"
  else
    REPLY_VALUE=""
    fail "$label" "'$path' missing or not a string. $(body_excerpt)"
  fi
}

REPLY_VALUE=""
PLANT_ID=""
ACTION_ID=""
INSTRUCTION_ID=""
TURN_ID=""

echo "Gardening Agent smoke test"
echo "  base:        $BASE"
echo "  json tool:   $JSON_TOOL"
echo "  species:     $SPECIES_ID"
echo "  test marker: $MARK-$STAMP"

# ---------------------------------------------------------------------------
# 1. Authentication
# ---------------------------------------------------------------------------

section "Authentication (no/invalid token must return 401)"
expect "no token: GET /plants" 401 GET /plants "" none
expect "no token: POST /plants" 401 POST /plants '{"species_id":"x","nickname":"x"}' none
expect "no token: GET /users/me" 401 GET /users/me "" none
expect "invalid token: GET /plants" 401 GET /plants "" bad

# ---------------------------------------------------------------------------
# 2. User profile (reads first, so later steps know the token maps to a profile)
# ---------------------------------------------------------------------------

section "Users"
expect "get profile" 200 GET /users/me
USER_BODY="$WORK_DIR/user_me.json"
if [ "$LAST_OK" = 1 ]; then
  cp "$BODY_FILE" "$USER_BODY"
  check_json "profile has user_id" user_id type string
  check_json "profile has location object" location type object
else
  echo '{}' > "$USER_BODY"
  fail "profile lookup failed; token needs a UserProfiles item (see seed_demo_data.py --cognito-sub)"
fi

expect "stats" 200 GET /users/me/stats
if [ "$LAST_OK" = 1 ]; then
  check_json "stats total_plants is a number" total_plants type number
  check_json "stats active_issues is a number" active_issues type number
  check_json "stats total_actions is a number" total_actions type number
fi

expect "patch profile with no fields is rejected" 400 PATCH /users/me '{}'

# Round trip: write back exactly what GET returned, so nothing changes.
PY_PATCH_BODY='
import json, sys
d = json.load(open(sys.argv[1]))
out = {}
if isinstance(d.get("name"), str) and d["name"]:
    out["name"] = d["name"]
loc = d.get("location") or {}
if all(isinstance(loc.get(k), (int, float)) and not isinstance(loc.get(k), bool) for k in ("latitude", "longitude")):
    out["location"] = {"latitude": loc["latitude"], "longitude": loc["longitude"]}
if out:
    print(json.dumps(out))
'
PATCH_BODY=""
if [ "$JSON_TOOL" = jq ]; then
  PATCH_BODY="$(jq -c '
    ( if (.name | type) == "string" and .name != "" then {name: .name} else {} end )
    + ( if (.location.latitude | type) == "number" and (.location.longitude | type) == "number"
        then {location: {latitude: .location.latitude, longitude: .location.longitude}} else {} end )
    | if . == {} then empty else . end
  ' "$USER_BODY" 2>/dev/null || true)"
else
  PATCH_BODY="$(python3 -c "$PY_PATCH_BODY" "$USER_BODY" 2>/dev/null || true)"
fi
if [ -n "$PATCH_BODY" ]; then
  expect "patch profile (round trip, values unchanged)" 200 PATCH /users/me "$PATCH_BODY"
  if [ "$LAST_OK" = 1 ]; then
    check_json "patched profile has user_id" user_id type string
  fi
else
  fail "patch profile round trip: profile has neither a name nor a location to write back" \
    "set a name or location on the test user's profile and re-run"
fi

# ---------------------------------------------------------------------------
# 3. Plants
# ---------------------------------------------------------------------------

section "Plants"
expect "list plants" 200 GET /plants
if [ "$LAST_OK" = 1 ]; then
  check_json "plants is an array" plants type array
fi

expect "create plant without species_id is rejected" 400 POST /plants '{"nickname":"x"}'
expect "create plant with unknown species is rejected" 400 POST /plants \
  "{\"species_id\":\"plant#smoke_test_no_such_species\",\"nickname\":\"$MARK\"}"

expect "create test plant" 201 POST /plants \
  "{\"species_id\":\"$SPECIES_ID\",\"nickname\":\"$MARK-$STAMP\",\"emoji\":\"🧪\",\"garden_location\":\"smoke test\"}"
if [ "$LAST_OK" = 1 ]; then
  extract_string "created plant has instance_id" instance_id
  PLANT_ID="$REPLY_VALUE"
else
  echo "      (is $SPECIES_ID seeded? run scripts/seed_species.py, or set SPECIES_ID)"
fi

if [ -n "$PLANT_ID" ]; then
  expect "get plant" 200 GET "/plants/$PLANT_ID"
  if [ "$LAST_OK" = 1 ]; then
    check_json "plant instance_id matches" instance_id value "$PLANT_ID"
    check_json "plant has ai_insight_text key" ai_insight_text has true
  fi

  expect "list plants again" 200 GET /plants
  if [ "$LAST_OK" = 1 ]; then
    if grep -qF "$PLANT_ID" "$BODY_FILE"; then
      pass "new plant appears in the list"
    else
      fail "new plant appears in the list" "instance_id $PLANT_ID not in GET /plants"
    fi
  fi
else
  fail "get plant (skipped: no test plant was created)"
fi
expect "get unknown plant" 404 GET /plants/smoke-test-no-such-plant

# ---------------------------------------------------------------------------
# 4. Action logs
# ---------------------------------------------------------------------------

section "Action logs"
if [ -n "$PLANT_ID" ]; then
  expect "create log with invalid action_type is rejected" 400 POST "/plants/$PLANT_ID/action-logs" \
    '{"action_type":"not_a_type"}'
  expect "create log" 201 POST "/plants/$PLANT_ID/action-logs" \
    "{\"action_type\":\"issue_found\",\"title\":\"$MARK\",\"notes\":\"[$MARK] leaves look pale\",\"severity\":\"mild\"}"
  if [ "$LAST_OK" = 1 ]; then
    extract_string "created log has action_id" action_id
    ACTION_ID="$REPLY_VALUE"
    check_json "created log instance_id matches" instance_id value "$PLANT_ID"
  fi

  expect "list plant logs" 200 GET "/plants/$PLANT_ID/action-logs?limit=10&offset=0"
  if [ "$LAST_OK" = 1 ]; then
    check_json "plant logs entries is an array" entries type array
    check_json_min "plant logs total >= 1" total value 1
  fi
else
  fail "create/list plant logs (skipped: no test plant)"
fi
expect "create log for unknown plant" 404 POST /plants/smoke-test-no-such-plant/action-logs \
  '{"action_type":"watered"}'

expect "list all logs" 200 GET /action-logs
if [ "$LAST_OK" = 1 ]; then
  check_json "logs entries is an array" entries type array
fi
expect "list logs with filters" 200 GET "/action-logs?type=issue_found&resolved=false"
if [ "$LAST_OK" = 1 ]; then
  check_json "filtered logs entries is an array" entries type array
fi

if [ -n "$ACTION_ID" ]; then
  expect "patch log is_draft=true" 200 PATCH "/action-logs/$ACTION_ID" '{"is_draft":true}'
  if [ "$LAST_OK" = 1 ]; then
    check_json "patched log is_draft is true" is_draft value true
  fi
  expect "patch log is_draft=false (restore)" 200 PATCH "/action-logs/$ACTION_ID" '{"is_draft":false}'
  if [ "$LAST_OK" = 1 ]; then
    check_json "patched log is_draft is false" is_draft value false
  fi
  expect "patch log with nothing to update is rejected" 400 PATCH "/action-logs/$ACTION_ID" '{}'
else
  fail "patch log (skipped: no test log)"
fi
expect "patch unknown log" 404 PATCH /action-logs/smoke-test-no-such-log '{"is_draft":true}'

# ---------------------------------------------------------------------------
# 5. Watering
# ---------------------------------------------------------------------------

section "Watering"
expect "watering due" 200 GET /watering/due
if [ "$LAST_OK" = 1 ]; then
  check_json "due_plants is an array" due_plants type array
fi

expect "bulk-log with empty instance_ids is rejected" 400 POST /watering/bulk-log '{"instance_ids":[]}'
expect "bulk-log with unknown instance is rejected" 400 POST /watering/bulk-log \
  '{"instance_ids":["smoke-test-no-such-plant"]}'
if [ -n "$PLANT_ID" ]; then
  expect "bulk-log test plant" 200 POST /watering/bulk-log \
    "{\"instance_ids\":[\"$PLANT_ID\"],\"notes\":\"[$MARK] watered\"}"
  if [ "$LAST_OK" = 1 ]; then
    check_json "bulk-log logged_count is 1" logged_count value 1
    check_json "bulk-log created[0].instance_id matches" created.0.instance_id value "$PLANT_ID"
  fi
else
  fail "bulk-log test plant (skipped: no test plant)"
fi

# ---------------------------------------------------------------------------
# 6. Dashboard and agent session
# ---------------------------------------------------------------------------

section "Dashboard and session-open"
expect "dashboard summary" 200 GET /dashboard/summary
if [ "$LAST_OK" = 1 ]; then
  check_json "summary has ai_summary_text key" ai_summary_text has true
  check_json "summary weather_chips is an array" weather_chips type array
  check_json "summary has generated_at key (null while generating)" generated_at has true
fi

expect "session-open accepted" 202 POST /agent/session-open "{}"
if [ "$LAST_OK" = 1 ]; then
  check_json "session-open status is accepted" status value accepted
fi

# ---------------------------------------------------------------------------
# 7. Care instructions
# ---------------------------------------------------------------------------

section "Care instructions"
if [ -n "$PLANT_ID" ]; then
  expect "list care instructions for plant" 200 GET "/plants/$PLANT_ID/care-instructions"
  if [ "$LAST_OK" = 1 ]; then
    check_json "instructions is an array" instructions type array
  fi
else
  fail "list care instructions (skipped: no test plant)"
fi
expect "list care instructions for unknown plant" 404 GET /plants/smoke-test-no-such-plant/care-instructions

expect "create care instruction without fields is rejected" 400 POST /care-instructions '{}'
expect "create care instruction" 201 POST /care-instructions \
  "{\"species_id\":\"$SPECIES_ID\",\"title\":\"[$MARK] $STAMP\",\"body\":\"Created by smoke_test.sh. Safe to delete.\",\"source_type\":\"other\"}"
if [ "$LAST_OK" = 1 ]; then
  extract_string "created instruction has instruction_id" instruction_id
  INSTRUCTION_ID="$REPLY_VALUE"
  check_json "instruction review_status is pending" review_status value pending
fi

if [ -n "$PLANT_ID" ] && [ -n "$INSTRUCTION_ID" ]; then
  expect "list care instructions again" 200 GET "/plants/$PLANT_ID/care-instructions"
  if [ "$LAST_OK" = 1 ]; then
    if grep -qF "$INSTRUCTION_ID" "$BODY_FILE"; then
      pass "new instruction appears in the list"
    else
      fail "new instruction appears in the list" "instruction_id $INSTRUCTION_ID not returned"
    fi
  fi
fi

# ---------------------------------------------------------------------------
# 8. Chat: POST -> poll GET ?turn_id= -> DELETE
# ---------------------------------------------------------------------------

section "Action-log chat"
if [ -n "$ACTION_ID" ]; then
  CHAT_PATH="/action-logs/$ACTION_ID/chat"

  expect "chat with blank message is rejected" 400 POST "$CHAT_PATH" '{"message":"   "}'
  expect "chat on unknown log" 404 POST /action-logs/smoke-test-no-such-log/chat '{"message":"hi"}'
  expect "poll without turn_id is rejected" 400 GET "$CHAT_PATH"

  expect "start chat turn" 202 POST "$CHAT_PATH" \
    '{"message":"This is an automated smoke test. Reply with one short sentence.","image_refs":[]}'
  if [ "$LAST_OK" = 1 ]; then
    extract_string "chat turn has turn_id" turn_id
    TURN_ID="$REPLY_VALUE"
    check_json "chat turn status is pending" status value pending
  fi

  if [ -n "$TURN_ID" ]; then
    expect "poll with unknown turn_id" 404 GET "$CHAT_PATH?turn_id=smoke-test-no-such-turn"

    printf 'Polling chat turn every %ss, up to %ss...\n' "$CHAT_INTERVAL" "$CHAT_TIMEOUT"
    chat_state="pending"
    chat_start="$SECONDS"
    while :; do
      http GET "$CHAT_PATH?turn_id=$TURN_ID"
      if [ "$STATUS" != "200" ]; then
        chat_state="http_$STATUS"
        break
      fi
      chat_state="$(json_q "$BODY_FILE" status value)"
      if [ "$chat_state" != "pending" ]; then
        break
      fi
      if [ $((SECONDS - chat_start)) -ge "$CHAT_TIMEOUT" ]; then
        chat_state="timeout"
        break
      fi
      sleep "$CHAT_INTERVAL"
    done
    elapsed=$((SECONDS - chat_start))

    case "$chat_state" in
      done)
        pass "chat turn finished with status done (after ${elapsed}s)"
        check_json "chat reply is a string" reply type string
        check_json_min "chat reply is not empty" reply length 1
        check_json "chat response has diagnosis_card key" diagnosis_card has true
        ;;
      error)
        fail "chat turn finished with status error (after ${elapsed}s)" \
          "$(json_q "$BODY_FILE" error value) (see the Lambda logs for the cause)"
        ;;
      timeout)
        fail "chat turn still pending after ${CHAT_TIMEOUT}s" \
          "async worker may have failed or Bedrock is slow; check the Lambda logs"
        ;;
      *)
        fail "chat poll returned unexpected result: $chat_state" "$(body_excerpt)"
        ;;
    esac
  fi

  # Always reset the thread, even if the turn failed, so the log is left clean.
  expect "reset chat thread" 200 DELETE "$CHAT_PATH"
  if [ -n "$TURN_ID" ]; then
    expect "poll after reset returns 404" 404 GET "$CHAT_PATH?turn_id=$TURN_ID"
  fi
else
  fail "chat flow (skipped: no test log)"
fi

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------

section "Summary"
TOTAL=$((PASS_COUNT + FAIL_COUNT))
printf '%s checks: %s passed, %s failed\n' "$TOTAL" "$PASS_COUNT" "$FAIL_COUNT"

echo
echo "Test data left in the garden (marked '$MARK'):"
echo "  plant instance_id:  ${PLANT_ID:-<none>}"
echo "  action log id:      ${ACTION_ID:-<none>}"
echo "  care instruction:   ${INSTRUCTION_ID:-<none>} (species $SPECIES_ID)"
echo "  plus one 'watered' log for the plant, and a refreshed dashboard summary."

if [ "$FAIL_COUNT" -gt 0 ]; then
  printf '\n%sSMOKE TEST FAILED%s\n' "$C_RED" "$C_OFF"
  exit 1
fi
printf '\n%sSMOKE TEST PASSED%s\n' "$C_GREEN" "$C_OFF"
