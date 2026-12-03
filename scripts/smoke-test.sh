#!/usr/bin/env bash
# Smoke test: a real customer journey against a running system — local Compose, or the live AWS deployment.
#   ./scripts/smoke-test.sh                                   # http://localhost:8080
#   BASE_URL=https://support.example.com EXPECTED_VERSION=0.1.0 ./scripts/smoke-test.sh
# Exits non-zero on the first failure, so CI and the deploy workflow can stop (and roll back).
# Needs: curl, jq.
set -euo pipefail

BASE_URL="${BASE_URL:-http://localhost:8080}"
EXPECTED_VERSION="${EXPECTED_VERSION:-}"
RETRIES="${RETRIES:-30}"

pass() { echo "✓ $*"; }
fail() { echo "✗ $*" >&2; exit 1; }
command -v jq >/dev/null || fail "jq is not installed (sudo apt install jq / brew install jq)"

# 1. Wait until the app answers (a new deployment can take a minute to become healthy).
for ((i = 1; i <= RETRIES; i++)); do
  if health=$(curl -sf --max-time 5 "$BASE_URL/healthz"); then break; fi
  [[ $i -eq $RETRIES ]] && fail "no answer from $BASE_URL/healthz after $RETRIES attempts"
  sleep 5
done
pass "healthz: $health"

if [[ -n "$EXPECTED_VERSION" ]]; then
  version=$(jq -r .version <<<"$health")
  [[ "$version" == "$EXPECTED_VERSION" ]] || fail "running version is $version, expected $EXPECTED_VERSION"
  pass "running the expected version $EXPECTED_VERSION"
fi

ready=$(curl -sf --max-time 5 "$BASE_URL/readyz") || fail "readyz failed: the app can't reach its database"
pass "readyz: $ready"

# 2. The web app is served.
code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 "$BASE_URL/support")
[[ "$code" == "200" ]] || fail "/support returned $code"
pass "customer page loads"

# 3. A customer starts a chat and the AI answers (this calls the real model on AWS).
chat=$(curl -sf --max-time 60 -X POST "$BASE_URL/api/public/chat" \
  -H 'content-type: application/json' \
  -d '{"name":"Smoke Test","email":"smoke-test@example.com","message":"[automated smoke test] What are your opening hours?"}') \
  || fail "could not start a chat"
token=$(jq -r .token <<<"$chat")
authors=$(jq -r '[.messages[].author] | join(",")' <<<"$chat")
[[ "$authors" == customer,ai* ]] || fail "expected an AI reply, got authors: $authors ($(jq -c . <<<"$chat"))"
pass "chat started and the AI replied: $(jq -r '.messages[1].body' <<<"$chat" | head -c 100)…"

# 4. The conversation link works.
again=$(curl -sf --max-time 10 "$BASE_URL/api/public/chat/$token") || fail "chat link $token does not load"
[[ $(jq '.messages | length' <<<"$again") -ge 2 ]] || fail "chat link shows fewer messages than expected"
pass "chat link works"

# 5. Agent endpoints are protected.
code=$(curl -s -o /dev/null -w '%{http_code}' "$BASE_URL/api/requests")
[[ "$code" == "401" ]] || fail "/api/requests without sign-in returned $code, expected 401"
pass "agent API requires sign-in"

echo
echo "Smoke test passed against $BASE_URL"
