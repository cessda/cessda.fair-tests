#!/usr/bin/env bash
#
# Calls one CESSDA FAIR test through the REST API and checks that the API works.
#
# Usage:
#   check-fair-test.sh [options] <test> <url>
#   check-fair-test.sh --list
#
#   <test>  the name of the test, e.g. pid, access-rights, elsst-keywords (see --list)
#   <url>   the URL of the metadata record to test (given at run time)
#
# Options:
#   -s, --server URL   base URL of the FAIR tests server
#                      (default: $FAIR_TESTS_SERVER or https://fair-tests.cessda.eu)
#   -e, --expect VALUE also require the test result to be VALUE: pass, fail or indeterminate
#   -t, --timeout SEC  seconds to wait for each request (default 60)
#   -v, --verbose      print the full JSON response
#       --no-legacy    do not check the older GET /api/{test}?url=<url> endpoint
#       --list         list the test names and exit
#   -h, --help         show this help
#
# What is checked ("the API is working"):
#   1. POST {server}/assess/test/{test}, body {"resource_identifier": "<url>"}, answers HTTP 200
#   2. the answer is a JSON FTR TestResult whose assessmentTarget is the URL that was sent
#   3. its "value" is pass, fail or indeterminate, and "completion" is a number
#   4. the test description, GET {server}/api/{test}.ttl, answers HTTP 200
#   5. the older GET {server}/api/{test}?url=<url> endpoint answers HTTP 200 with the same value
#      (skipped with --no-legacy)
#
# A test result of "fail" or "indeterminate" does not mean that the API is broken: the record
# may simply not meet the test. Use --expect to also assert the result.
#
# Regression testing:
#   Use --expect to turn the script into a regression check for a test, with one record that is
#   known to pass and one that is known to fail:
#
#     check-fair-test.sh -e pass <test> <url of a record that should pass>
#     check-fair-test.sh -e fail <test> <url of a record that should fail>
#
#   Each command exits 0 only if the API works and the result is the one expected, and exits 3 if
#   the API works but the result is different (for example, a record that should fail now passes).
#   Run both against a local build before deploying, and against the deployed server afterwards:
#
#     check-fair-test.sh -s http://localhost:8080 -e pass <test> <url>
#
# Exit status: 0 the API works (and the result is the expected one, if --expect was given),
#              1 the API does not work, 2 wrong usage, 3 the API works but the result is not
#              the one expected.

set -u

TESTS="pid grounded-metadata searchable structured-metadata access-rights retrievable-protocol \
elsst-keywords fair-vocabulary formal-kr-language topic-class ddi-analysis-unit \
ddi-collection-mode ddi-time-method ddi-sampleproc provenance"

SERVER="${FAIR_TESTS_SERVER:-https://fair-tests.cessda.eu}"
EXPECT=""
TIMEOUT=60
VERBOSE=0
LEGACY=1

usage() { sed -n '3,48p' "$0" | sed 's/^# \{0,1\}//'; }
die()   { echo "error: $*" >&2; exit 2; }
fail()  { echo "FAIL: $*" >&2; FAILED=1; }
ok()    { echo "ok:   $*"; }

while [ $# -gt 0 ]; do
  case "$1" in
    -s|--server)  [ $# -ge 2 ] || die "$1 needs a value"; SERVER="$2"; shift 2 ;;
    -e|--expect)  [ $# -ge 2 ] || die "$1 needs a value"; EXPECT="$(printf '%s' "$2" | tr '[:upper:]' '[:lower:]')"; shift 2 ;;
    -t|--timeout) [ $# -ge 2 ] || die "$1 needs a value"; TIMEOUT="$2"; shift 2 ;;
    -v|--verbose) VERBOSE=1; shift ;;
    --legacy)     LEGACY=1; shift ;;
    --no-legacy)  LEGACY=0; shift ;;
    --list)       for t in $TESTS; do echo "$t"; done; exit 0 ;;
    -h|--help)    usage; exit 0 ;;
    --)           shift; break ;;
    -*)           die "unknown option $1 (try --help)" ;;
    *)            break ;;
  esac
done

[ $# -eq 2 ] || { usage >&2; exit 2; }
TEST="$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')"
URL="$2"

case " $TESTS " in *" $TEST "*) ;; *) die "unknown test '$1'. Known tests: $(echo $TESTS)" ;; esac
case "$URL" in http://*|https://*) ;; *) die "the URL must start with http:// or https://" ;; esac
case "$EXPECT" in ""|pass|fail|indeterminate) ;; *) die "--expect must be pass, fail or indeterminate" ;; esac
case "$TIMEOUT" in ''|*[!0-9]*) die "--timeout must be a number of seconds" ;; esac
command -v curl >/dev/null || die "curl is required"

SERVER="${SERVER%/}"
FAILED=0

# json_get <json> <jq path> : prints a value from a JSON document (uses jq, or python3 if there is no jq)
json_get() {
  if command -v jq >/dev/null; then
    printf '%s' "$1" | jq -r "$2 // empty" 2>/dev/null
  elif command -v python3 >/dev/null; then
    printf '%s' "$1" | python3 -c '
import json, sys
path = sys.argv[1].lstrip(".").replace("\"", "").split(".")
try:
    v = json.load(sys.stdin)
    for p in path:
        v = v[p]
    print(v if not isinstance(v, (dict, list)) else json.dumps(v))
except Exception:
    pass' "$2"
  else
    die "jq or python3 is required to read the JSON answer"
  fi
}

# request <outfile> <curl args...> : runs curl, prints the HTTP status ("000" if no answer)
request() {
  local out="$1"; shift
  curl -sS -m "$TIMEOUT" -o "$out" -w '%{http_code}' "$@" 2>"$out.err" || true
}

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT

echo "Server: $SERVER"
echo "Test:   $TEST"
echo "Record: $URL"
echo

# 1. the FTR endpoint
BODY="$(printf '{"resource_identifier":"%s"}' "$(printf '%s' "$URL" | sed 's/\\/\\\\/g; s/"/\\"/g')")"
CODE="$(request "$TMP/post.json" -X POST -H 'Content-Type: application/json' -H 'Accept: application/json' -d "$BODY" "$SERVER/assess/test/$TEST")"
if [ "$CODE" != "200" ]; then
  fail "POST /assess/test/$TEST answered HTTP $CODE $(head -c 200 "$TMP/post.json.err")"
  [ -s "$TMP/post.json" ] && head -c 400 "$TMP/post.json" >&2 && echo >&2
  exit 1
fi
ok "POST /assess/test/$TEST answered HTTP 200"
RESPONSE="$(cat "$TMP/post.json")"
[ "$VERBOSE" -eq 1 ] && { echo "$RESPONSE" | { command -v jq >/dev/null && jq . || cat; }; echo; }

# 2. a JSON TestResult for this record
TYPE="$(json_get "$RESPONSE" '.["@type"]')"
TARGET="$(json_get "$RESPONSE" '.assessmentTarget["@id"]')"
if [ -z "$TYPE" ]; then
  fail "the answer is not a JSON object with a @type"
elif [ "$TYPE" != "https://w3id.org/ftr#TestResult" ]; then
  fail "the answer's @type is '$TYPE', not https://w3id.org/ftr#TestResult"
else
  ok "the answer is an FTR TestResult"
fi
if [ "$TARGET" = "$URL" ]; then
  ok "assessmentTarget is the URL that was sent"
else
  fail "assessmentTarget is '$TARGET', not the URL that was sent"
fi

# 3. the result
VALUE="$(json_get "$RESPONSE" '.value' | tr '[:upper:]' '[:lower:]')"
COMPLETION="$(json_get "$RESPONSE" '.completion["@value"]')"
case "$VALUE" in
  pass|fail|indeterminate) ok "result: $VALUE" ;;
  *) fail "the result value is '$VALUE', not pass, fail or indeterminate" ;;
esac
case "$COMPLETION" in ''|*[!0-9]*) fail "completion is '$COMPLETION', not a number" ;; *) ok "completion: $COMPLETION" ;; esac
LOG="$(json_get "$RESPONSE" '.log')"
[ -n "$LOG" ] && echo "      log: $LOG"

# 4. the test description
CODE="$(request "$TMP/ttl" "$SERVER/api/$TEST.ttl")"
if [ "$CODE" = "200" ]; then ok "GET /api/$TEST.ttl answered HTTP 200"; else fail "GET /api/$TEST.ttl answered HTTP $CODE"; fi

# 5. the older GET endpoint (unless --no-legacy)
if [ "$LEGACY" -eq 1 ]; then
CODE="$(request "$TMP/get.json" -H 'Accept: application/json' -G --data-urlencode "url=$URL" "$SERVER/api/$TEST")"
if [ "$CODE" = "200" ]; then
  GET_VALUE="$(tr -d '"[:space:]' < "$TMP/get.json" | tr '[:upper:]' '[:lower:]')"
  if [ "$GET_VALUE" = "$VALUE" ]; then
    ok "GET /api/$TEST?url=... answered HTTP 200 with the same result"
  else
    fail "GET /api/$TEST?url=... answered '$GET_VALUE', but the POST answered '$VALUE'"
  fi
else
  fail "GET /api/$TEST?url=... answered HTTP $CODE"
fi
fi

echo
if [ "$FAILED" -ne 0 ]; then
  echo "The API is NOT working as expected."
  exit 1
fi
echo "The API is working."
if [ -n "$EXPECT" ] && [ "$VALUE" != "$EXPECT" ]; then
  echo "But the result is '$VALUE', not the expected '$EXPECT'." >&2
  exit 3
fi
exit 0
