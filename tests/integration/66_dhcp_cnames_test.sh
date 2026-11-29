#!/bin/sh
set -eu

. tests/integration/lib/install_uapi.sh
install_uapi

URL=http://127.0.0.1:8080/api/v4
ADMIN="Authorization: Bearer $ADMIN_TOKEN"

fail() { echo "FAIL: $*"; exit 1; }
call() { curl -sS -H "$ADMIN" -w "\n%{http_code}" "$@"; }
answer() { $SSH "nslookup $1 127.0.0.1 2>&1" || true; }
post() { call -X POST -H 'Content-Type: application/json' "$URL/$1" -d "$2"; }
id_of() { echo "$1" | grep -oE '"id": "[^"]+"' | head -1 | sed 's/^"id": "//; s/"$//'; }

echo "--- two dhcp/domains records give the alias a target that dnsmasq knows ---"
t1=$(id_of "$(post dhcp/domains '{"name": "uapitarget1.lan", "ip": "192.168.1.70"}')")
t2=$(id_of "$(post dhcp/domains '{"name": "uapitarget2.lan", "ip": "192.168.1.71"}')")
[ -n "$t1" ] && [ -n "$t2" ] || fail "the target records were not created"

echo "--- POST /dhcp/cnames creates an alias that dnsmasq answers ---"
created=$(post dhcp/cnames '{"cname": "uapialias.lan", "target": "uapitarget1.lan"}')
echo "$created"
echo "$created" | tail -1 | grep -q '^200$' || fail "POST expected 200"
id=$(id_of "$created")
[ -n "$id" ] || fail "POST missing id"
[ "$($SSH "uci -q get dhcp.$id")" = cname ] || fail "the section is not a config cname"
assert_dnsmasq_emits 'cname=uapialias.lan,uapitarget1.lan'
out=$(answer uapialias.lan)
echo "$out"
echo "$out" | grep -q 'canonical name = uapitarget1.lan' || fail "dnsmasq does not answer the CNAME"
echo "$out" | grep -q '192.168.1.70' || fail "dnsmasq does not answer the address of the target"
assert_dnsmasq_loads

echo "--- GET reads it back ---"
got=$(call "$URL/dhcp/cnames/$id" | sed '$d')
[ "$(printf '%s' "$got" | jq -c '[.cname, .target, .instance, .managed]')" = '["uapialias.lan","uapitarget1.lan",null,true]' ] \
	|| fail "the read is wrong: $got"

echo "--- PATCH of target moves the answer ---"
patched=$(call -X PATCH -H 'Content-Type: application/json' "$URL/dhcp/cnames/$id" -d '{"target": "uapitarget2.lan"}')
echo "$patched" | tail -1 | grep -q '^200$' || fail "PATCH expected 200: $patched"
out=$(answer uapialias.lan)
echo "$out"
echo "$out" | grep -q 'canonical name = uapitarget2.lan' || fail "dnsmasq does not answer the new target"
echo "$out" | grep -q '192.168.1.70' && fail "dnsmasq still answers the old target"

echo "--- a value that dnsmasq would read differently or not start with answers 422 ---"
long=$(printf '%064d' 0 | tr 0 a)
for body in '{"cname": "*.uapialias.lan"}' '{"cname": ".uapialias.lan"}' '{"cname": "a.lan,b.lan"}' \
	'{"target": "uapitarget2.lan,300"}' '{"cname": "two words"}' '{"instance": "nosuch"}' \
	"{\"cname\": \"$long.lan\"}" "{\"target\": \"$long.lan\"}" '{"cname": "uapialias.lan."}' \
	'{"cname": "my_host.lan"}' '{"target": "10.0.0.1"}' '{"target": "UAPIALIAS.lan"}'; do
	r=$(call -X PATCH -H 'Content-Type: application/json' "$URL/dhcp/cnames/$id" -d "$body")
	echo "$r" | tail -1 | grep -q '^422$' || fail "expected 422 for $body: $r"
done
r=$(post dhcp/cnames '{"cname": "notarget.lan"}')
echo "$r" | tail -1 | grep -q '^422$' || fail "a POST without target expected 422: $r"

echo "--- an alias that another section gives to the same instance answers 422 conflict ---"
r=$(post dhcp/cnames '{"cname": "UAPIALIAS.lan", "target": "uapitarget1.lan"}')
echo "$r"
echo "$r" | tail -1 | grep -q '^422$' || fail "a duplicate alias expected 422: $r"
echo "$r" | grep -q '"code": "conflict"' || fail "a duplicate alias expected conflict: $r"
assert_dnsmasq_loads

echo "--- a wildcard that LuCI saves reads as unmanaged, and dnsmasq answers no other name with it ---"
$SSH "uci add dhcp cname >/dev/null; uci set dhcp.@cname[-1].cname='*.uapiwild.lan'; uci set dhcp.@cname[-1].target=uapitarget1.lan; uci commit dhcp; /etc/init.d/dnsmasq reload"
list=$(call "$URL/dhcp/cnames" | sed '$d')
[ "$(printf '%s' "$list" | jq -c '[.[] | select(.cname == "*.uapiwild.lan") | .managed]')" = '[false]' ] \
	|| fail "the LuCI section does not read as unmanaged: $list"
out=$(answer foo.uapiwild.lan)
echo "$out"
echo "$out" | grep -q 'canonical name' && fail "dnsmasq answers a wildcard outside an auth-zone"
$SSH "uci delete dhcp.@cname[-1]; uci commit dhcp; /etc/init.d/dnsmasq reload"

echo "--- DELETE returns 204, and dnsmasq stops answering ---"
deleted=$(call -X DELETE "$URL/dhcp/cnames/$id")
echo "$deleted" | tail -1 | grep -q '^204$' || fail "DELETE expected 204"
answer uapialias.lan | grep -q 'canonical name' && fail "dnsmasq still answers the deleted alias"
call -X DELETE "$URL/dhcp/domains/$t1" >/dev/null
call -X DELETE "$URL/dhcp/domains/$t2" >/dev/null
assert_dnsmasq_loads

echo "dhcp cnames CRUD ok"
