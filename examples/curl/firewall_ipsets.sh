#!/bin/sh
set -eu

: "${UAPI_BASE:?set UAPI_BASE}"
: "${UAPI_TOKEN:?set UAPI_TOKEN with firewall:ipsets:rw and firewall:rules:rw}"

H_AUTH="Authorization: Bearer $UAPI_TOKEN"
H_JSON='Content-Type: application/json'
req() { curl -ksS -H "$H_AUTH" "$@"; }

echo "# Create a set of networks"
created=$(req -H "$H_JSON" -X POST "$UAPI_BASE/firewall/ipsets" -d '{
	"name": "blocked",
	"match": ["src_net"],
	"entry": ["198.51.100.0/24", "203.0.113.9"]
}')
echo "$created"
id=$(printf '%s' "$created" | sed -n 's/.*"id": *"\([^"]*\)".*/\1/p')

echo
echo "# Drop what comes from it"
rule=$(req -H "$H_JSON" -X POST "$UAPI_BASE/firewall/rules" -d '{
	"name": "Drop-Blocked",
	"target": "DROP",
	"match": { "src_zone": "wan", "proto": ["all"], "ipset": ["blocked"] }
}')
echo "$rule"
rule_id=$(printf '%s' "$rule" | sed -n 's/.*"id": *"\([^"]*\)".*/\1/p')

echo
echo "# To delete, the rule first:"
echo "  curl -ksS -H \"$H_AUTH\" -X DELETE \"$UAPI_BASE/firewall/rules/$rule_id\""
echo "  curl -ksS -H \"$H_AUTH\" -X DELETE \"$UAPI_BASE/firewall/ipsets/$id\""
