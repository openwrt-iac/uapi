#!/bin/sh
set -eu

. tests/integration/lib/install_uapi.sh
install_uapi

URL=http://127.0.0.1:8080/api/v4
ADMIN="Authorization: Bearer $ADMIN_TOKEN"
RO="Authorization: Bearer $RO_TOKEN"

fail() { echo "FAIL: $*"; exit 1; }

call() {
	curl -sS -H "$ADMIN" -w "\n%{http_code}" "$@"
}

echo "--- POST /firewall/rules (admin token) ---"
created=$(curl -sS -H "$ADMIN" -i -X POST -H 'Content-Type: application/json' \
	-w "\n%{http_code}" "$URL/firewall/rules" -d '{
	"target": "ACCEPT",
	"match": { "src_zone": "lan", "dest_port": ["22"], "proto": ["tcp"] }
}')
echo "$created"
status=$(echo "$created" | tail -1)
request_id=$(echo "$created" | grep -i '^X-Request-Id:' | tail -1 | sed 's/^[Xx]-[Rr]equest-[Ii]d:[[:space:]]*//; s/[[:space:]]*$//; s/\r$//')
body=$(echo "$created" | sed -n '/^{/,/^}/p')
[ "$status" = "200" ] || fail "POST expected 200, got $status"
[ -n "$request_id" ] || fail "POST response missing X-Request-Id header"
echo "$body" | grep -q '"managed": true' || fail "created rule missing managed:true"
echo "$body" | grep -q '"target": "ACCEPT"' || fail "created rule missing target"
id=$(echo "$body" | grep -oE '"id": "[^"]+"' | head -1 | sed 's/^"id": "//; s/"$//')
[ -n "$id" ] || fail "created rule missing id"
echo "  new id: $id  request_id: $request_id"

echo "--- firewall4 actually renders the rule (a 200 alone does not prove it) ---"
assert_fw4_emits "!fw4: $id" "tcp dport 22"
assert_fw4_loads

echo "--- icmp_type narrows the rule in the ruleset, and a type without icmp is refused ---"
ping=$(call -X POST -H 'Content-Type: application/json' "$URL/firewall/rules" -d '{
	"name": "uapi_icmp_type", "target": "ACCEPT",
	"match": { "src_zone": "lan", "proto": ["icmp"], "family": "ipv4", "icmp_type": ["echo-request", "3/4"] }
}')
echo "$ping" | tail -1 | grep -q '^200$' || fail "rule with icmp_type expected 200: $ping"
ping_id=$(echo "$ping" | grep -oE '"id": "[^"]+"' | head -1 | sed 's/^"id": "//; s/"$//')
assert_fw4_emits "!fw4: uapi_icmp_type" "icmp type 8 "
assert_fw4_emits "!fw4: uapi_icmp_type" "icmp type . icmp code { 3 . 4 }"
assert_fw4_loads
badtype=$(call -X PATCH -H 'Content-Type: application/json' "$URL/firewall/rules/$ping_id" -d '{"match": {"proto": ["tcp"]}}')
echo "$badtype" | tail -1 | grep -q '^422$' || fail "icmp_type on tcp expected 422: $badtype"

echo "--- log and log_limit reach the ruleset, and a prefix that nft refuses is a 422 ---"
logged=$(call -X PATCH -H 'Content-Type: application/json' "$URL/firewall/rules/$ping_id" -d '{"log": "uapi ping: ", "log_limit": "7/minute"}')
echo "$logged" | tail -1 | grep -q '^200$' || fail "PATCH of log expected 200: $logged"
assert_fw4_emits "limit rate 7/minute" 'log prefix "uapi ping: "'
assert_fw4_loads
badlog=$(call -X PATCH -H 'Content-Type: application/json' "$URL/firewall/rules/$ping_id" -d '{"log": "$uapi"}')
echo "$badlog" | tail -1 | grep -q '^422$' || fail "log prefix with a variable expected 422: $badlog"

echo "--- a schedule reaches the ruleset, and swapped dates are a 422 ---"
timed=$(call -X PATCH -H 'Content-Type: application/json' "$URL/firewall/rules/$ping_id" -d '{
	"log": null, "log_limit": null,
	"match": {"weekdays": ["Mon", "Sat"], "start_time": "08:30", "stop_time": "18:00", "start_date": "2026-01-02"}
}')
echo "$timed" | tail -1 | grep -q '^200$' || fail "PATCH of the schedule expected 200: $timed"
assert_fw4_emits "!fw4: uapi_icmp_type" 'meta time >= "2026-01-02 00:00:00" meta hour "08:30:00"-"18:00:00" meta day { "Monday", "Saturday" }'
assert_fw4_loads
swapped=$(call -X PATCH -H 'Content-Type: application/json' "$URL/firewall/rules/$ping_id" -d '{"match": {"stop_date": "2026-01-01"}}')
echo "$swapped" | tail -1 | grep -q '^422$' || fail "stop_date before start_date expected 422: $swapped"
call -X DELETE "$URL/firewall/rules/$ping_id" | tail -1 | grep -q '^204$' || fail "icmp_type rule DELETE failed"

echo "--- limit and limit_burst reach the ruleset ---"
limited=$(call -X POST -H 'Content-Type: application/json' "$URL/firewall/rules" -d '{
	"name": "uapi_limit", "target": "ACCEPT", "limit": "10/minute", "limit_burst": 7,
	"match": { "src_zone": "lan", "proto": ["tcp"], "dest_port": ["8099"] }
}')
echo "$limited" | tail -1 | grep -q '^200$' || fail "rule with limit expected 200: $limited"
limited_id=$(echo "$limited" | grep -oE '"id": "[^"]+"' | head -1 | sed 's/^"id": "//; s/"$//')
assert_fw4_emits "!fw4: uapi_limit" "limit rate 10/minute burst 7 packets"
assert_fw4_loads
call -X DELETE "$URL/firewall/rules/$limited_id" | tail -1 | grep -q '^204$' || fail "limit rule DELETE failed"

echo "--- successful POST emits an AUDIT line in logread carrying that request_id ---"
sleep 1
$SSH "logread | tail -200" > /tmp/uapi_logread.txt || true
grep -F "$request_id" /tmp/uapi_logread.txt | grep -q 'AUDIT' \
	|| { cat /tmp/uapi_logread.txt; fail "no AUDIT line for request_id=$request_id"; }
rm -f /tmp/uapi_logread.txt

echo "--- GET /firewall/rules/$id ---"
got=$(call "$URL/firewall/rules/$id")
echo "$got"
echo "$got" | tail -1 | grep -q '^200$' || fail "GET expected 200"
echo "$got" | grep -q "\"id\": \"$id\"" || fail "GET returned wrong id"

echo "--- GET /firewall/rules (list) shows the new rule ---"
listed=$(call "$URL/firewall/rules")
echo "$listed" | tail -1 | grep -q '^200$' || fail "LIST expected 200"
echo "$listed" | grep -q "\"id\": \"$id\"" || fail "LIST missing new rule"

echo "--- PATCH /firewall/rules/$id (change target) ---"
patched=$(call -X PATCH -H 'Content-Type: application/json' "$URL/firewall/rules/$id" -d '{"target": "DROP"}')
echo "$patched"
echo "$patched" | tail -1 | grep -q '^200$' || fail "PATCH expected 200"
echo "$patched" | grep -q '"target": "DROP"' || fail "PATCH did not update target"

echo "--- PUT /firewall/rules/$id (full replace) ---"
replaced=$(call -X PUT -H 'Content-Type: application/json' "$URL/firewall/rules/$id" -d '{
	"target": "REJECT",
	"match": { "src_zone": "lan" }
}')
echo "$replaced"
echo "$replaced" | tail -1 | grep -q '^200$' || fail "PUT expected 200"
echo "$replaced" | grep -q '"target": "REJECT"' || fail "PUT did not update target"

echo "--- POST with invalid body returns 422 with multiple errors ---"
invalid=$(call -X POST -H 'Content-Type: application/json' "$URL/firewall/rules" -d '{}')
echo "$invalid"
echo "$invalid" | tail -1 | grep -q '^422$' || fail "invalid POST expected 422"
echo "$invalid" | grep -q '"code": "validation_failed"' || fail "422 missing code"
echo "$invalid" | grep -q '"errors":' || fail "422 missing errors array"

echo "--- POST without auth returns 401 ---"
no_auth=$(curl -sS -w "\n%{http_code}" -X POST -H 'Content-Type: application/json' "$URL/firewall/rules" -d '{"target":"ACCEPT","match":{"src_zone":"lan"}}')
echo "$no_auth" | tail -1 | grep -q '^401$' || fail "no-auth expected 401"

echo "--- POST with read-only token returns 403 ---"
ro_post=$(curl -sS -H "$RO" -w "\n%{http_code}" -X POST -H 'Content-Type: application/json' "$URL/firewall/rules" -d '{"target":"ACCEPT","match":{"src_zone":"lan"}}')
echo "$ro_post" | tail -1 | grep -q '^403$' || fail "ro POST expected 403"
echo "$ro_post" | grep -q '"code": "insufficient_scope"' || fail "403 missing insufficient_scope"

echo "--- GET with read-only token returns 200 ---"
ro_get=$(curl -sS -H "$RO" -w "\n%{http_code}" "$URL/firewall/rules")
echo "$ro_get" | tail -1 | grep -q '^200$' || fail "ro GET expected 200"

echo "--- DELETE /firewall/rules/$id ---"
deleted=$(call -X DELETE "$URL/firewall/rules/$id")
echo "$deleted"
echo "$deleted" | tail -1 | grep -q '^204$' || fail "DELETE expected 204"

echo "--- GET /firewall/rules/$id after delete returns 404 ---"
gone=$(call "$URL/firewall/rules/$id")
echo "$gone" | tail -1 | grep -q '^404$' || fail "after delete expected 404"

echo "--- and firewall4 no longer renders it, not just gone from uci ---"
assert_fw4_omits "!fw4: $id"
assert_fw4_loads

echo "firewall rules CRUD ok"
