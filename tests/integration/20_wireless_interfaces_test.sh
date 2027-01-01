#!/bin/sh
set -eu

. tests/integration/lib/install_uapi.sh
install_uapi

URL=http://127.0.0.1:8080/api/v4
ADMIN="Authorization: Bearer $ADMIN_TOKEN"
fail() { echo "FAIL: $*"; exit 1; }
call() { curl -sS -H "$ADMIN" -w "\n%{http_code}" "$@"; }
wait_for() {
	local what="$1" check="$2"
	for _ in $(seq 20); do
		eval "$check" && return 0
		sleep 1
	done
	fail "$what"
}

ensure_wireless_radio || fail "could not bring up a simulated radio via mac80211_hwsim"

echo "--- POST /wireless/interfaces (open network) ---"
created=$(call -X POST -H 'Content-Type: application/json' "$URL/wireless/interfaces" -d '{
	"device": "radio0",
	"network": "lan",
	"mode": "ap",
	"ssid": "uapi-test-open",
	"encryption": "none"
}')
echo "$created"
echo "$created" | tail -1 | grep -q '^200$' || fail "POST expected 200"
id=$(echo "$created" | grep -oE '"id": "[^"]+"' | head -1 | sed 's/^"id": "//; s/"$//')
[ -n "$id" ] || fail "POST missing id"

cleanup() {
	for i in $id ${sid:-} ${nid:-} ${stid:-}; do
		curl -sS -H "$ADMIN" -X DELETE "$URL/wireless/interfaces/$i" >/dev/null 2>&1 || true
	done
}
trap cleanup EXIT INT TERM

echo "--- GET /wireless/interfaces/$id ---"
got=$(call "$URL/wireless/interfaces/$id")
echo "$got" | tail -1 | grep -q '^200$' || fail "GET expected 200"
echo "$got" | grep -q '"ssid": "uapi-test-open"' || fail "GET missing ssid"
echo "$got" | grep -q '"encryption": "none"' || fail "GET missing encryption"

echo "--- validate: missing device rejected ---"
bad=$(call -X POST -H 'Content-Type: application/json' "$URL/wireless/interfaces" -d '{
	"mode": "ap", "ssid": "no-device"
}')
echo "$bad" | tail -1 | grep -q '^422$' || fail "missing device expected 422"

echo "--- validate: encryption psk2 without key rejected ---"
no_key=$(call -X POST -H 'Content-Type: application/json' "$URL/wireless/interfaces" -d '{
	"device": "radio0", "ssid": "secured", "encryption": "psk2"
}')
echo "$no_key" | tail -1 | grep -q '^422$' || fail "psk2 without key expected 422"
echo "$no_key" | grep -q '"field": "key"' || fail "expected error on key field"

echo "--- POST a psk2 interface with key, then GET masks the key but reports has_key ---"
secured=$(call -X POST -H 'Content-Type: application/json' "$URL/wireless/interfaces" -d '{
	"device": "radio0", "network": "lan", "mode": "ap",
	"ssid": "uapi-test-secured", "encryption": "psk2", "key": "supersecret"
}')
echo "$secured" | tail -1 | grep -q '^200$' || fail "secured POST expected 200"
sid=$(echo "$secured" | grep -oE '"id": "[^"]+"' | head -1 | sed 's/^"id": "//; s/"$//')
echo "$secured" | grep -q '"has_key": true' || fail "expected has_key:true on creation response"
echo "$secured" | grep -q '"key":' && echo "$secured" | grep -E '"key":[[:space:]]*"' \
	&& fail "key should not appear in response body"

echo "--- PATCH ssid only; key is preserved (Track 4 wifi PATCH key-preservation fix) ---"
patched=$(call -X PATCH -H 'Content-Type: application/json' "$URL/wireless/interfaces/$sid" -d '{
	"ssid": "uapi-test-secured-renamed"
}')
echo "$patched" | tail -1 | grep -q '^200$' || fail "PATCH expected 200 (key should be preserved)"
echo "$patched" | grep -q '"ssid": "uapi-test-secured-renamed"' || fail "PATCH did not rename SSID"
echo "$patched" | grep -q '"has_key": true' || fail "PATCH lost has_key (key was not preserved)"

# Verify the cleartext key is actually still on disk
$SSH "uci get wireless.$sid.key" | grep -q '^supersecret$' \
	|| fail "uci-level key was overwritten or lost during PATCH"

echo "--- a PUT of the read keeps a forced cipher and the 802.11r group, key holders included (#238) ---"
kh=00112233445566778899aabbccddeeff
$SSH "uci set wireless.$sid.encryption=psk2+ccmp
      uci set wireless.$sid.ieee80211r=1
      uci set wireless.$sid.ft_over_ds=0
      uci set wireless.$sid.ft_psk_generate_local=0
      uci set wireless.$sid.mobility_domain=4f57
      uci set wireless.$sid.nasid=ap1
      uci set wireless.$sid.r1_key_holder=02aabbccddee
      uci set wireless.$sid.pmk_r1_push=1
      uci add_list wireless.$sid.r0kh=ff:ff:ff:ff:ff:ff,*,$kh
      uci add_list wireless.$sid.r1kh=00:00:00:00:00:00,00:00:00:00:00:00,$kh
      uci commit wireless"
read_body=$(curl -sS -H "$ADMIN" "$URL/wireless/interfaces/$sid")
echo "$read_body" | jq -e '.encryption == "psk2+ccmp" and .ieee80211r == true and .ft_over_ds == false
	and .ft_psk_generate_local == false and .mobility_domain == "4f57" and .nasid == "ap1"
	and .r1_key_holder == "02aabbccddee" and .pmk_r1_push == true and .has_r0kh and .has_r1kh
	and (has("r0kh") or has("r1kh") | not)' >/dev/null \
	|| fail "GET did not read the options, or showed a key holder list: $read_body"
put=$(call -X PUT -H 'Content-Type: application/json' "$URL/wireless/interfaces/$sid" \
	-d "$(echo "$read_body" | jq -c 'del(.id, .managed, .runtime, .has_key, .has_r0kh, .has_r1kh) | .ssid = "uapi-test-ft"')")
echo "$put" | tail -1 | grep -q '^200$' || fail "PUT of the read: $put"
got=$($SSH "for o in encryption ieee80211r ft_over_ds ft_psk_generate_local mobility_domain nasid r1_key_holder pmk_r1_push r0kh r1kh key; do uci get wireless.$sid.\$o; done" | tr '\n' ' ')
[ "$got" = "psk2+ccmp 1 0 0 4f57 ap1 02aabbccddee 1 ff:ff:ff:ff:ff:ff,*,$kh 00:00:00:00:00:00,00:00:00:00:00:00,$kh supersecret " ] \
	|| fail "PUT of the read changed the options: $got"

# wifi-scripts writes these into hostapd's config without escaping, so a newline added a
# directive, and hostapd refuses its whole config for one key holder entry it cannot parse.
echo "--- a key, nasid or key holder entry that hostapd cannot take answers 422 and changes nothing ---"
for body in '{"key":"abcdefgh\nssid2=\"x\""}' '{"nasid":"ap1\nssid2=\"x\""}' \
	"{\"r0kh\":[\"02:00:00:00:00:01,ap1,$kh$kh\\nssid2=x\"]}" \
	'{"r0kh":["02:00:00:00:00:01,ap1,secret"]}' "{\"r1kh\":[\"02:00:00:00:00:01,ap1,$kh\"]}"; do
	r=$(call -X PATCH -H 'Content-Type: application/json' "$URL/wireless/interfaces/$sid" -d "$body")
	echo "$r" | tail -1 | grep -q '^422$' || fail "PATCH $body expected 422: $r"
done
got=$($SSH "for o in key nasid r0kh r1kh; do uci get wireless.$sid.\$o; done" | tr '\n' ' ')
[ "$got" = "supersecret ap1 ff:ff:ff:ff:ff:ff,*,$kh 00:00:00:00:00:00,00:00:00:00:00:00,$kh " ] \
	|| fail "a refused PATCH changed uci: $got"
r=$(call -X PATCH -H 'Content-Type: application/json' "$URL/wireless/interfaces/$sid" \
	-d "{\"r0kh\":[\"02:00:00:00:00:01,ap-1.example.com,$kh$kh\"]}")
echo "$r" | tail -1 | grep -q '^200$' || fail "PATCH of a 64-hex-digit r0kh entry: $r"
$SSH "uci get wireless.$sid.r0kh" | grep -qx "02:00:00:00:00:01,ap-1.example.com,$kh$kh" \
	|| fail "the r0kh entry was not stored"

up_ifname() { $SSH 'ubus call network.wireless status' | jq -r --arg s "$1" '[.[].interfaces[]? | select(.section == $s) | .ifname // empty][0] // empty'; }
# The CI image has no network.wireless object, so wifi-scripts sets up nothing there. The checks of
# what wifi-scripts and hostapd do run only where it does, such as the test VM.
daemon=0
$SSH 'ubus call network.wireless status' >/dev/null 2>&1 && daemon=1
[ "$daemon" = 1 ] || echo "skip: no network.wireless object, so the wifi-scripts and hostapd checks do not run"
# A write answers before wifi-scripts has set up the radio, so an SSID without an interface proves
# nothing until netifd lists it and reports radio0 up, with the access point $id set up again. The
# wait before the POST lets a setup that an earlier write started end first, so that its end cannot
# pass for the setup of the new config.
radio0_set_up() {
	$SSH 'ubus call network.wireless status' | jq -e --arg s "$1" --arg ap "$id" '.radio0 | .up and (.pending | not)
		and any(.interfaces[]; .section == $s) and any(.interfaces[]; .section == $ap and .ifname != null)' >/dev/null
}

# wifi-scripts sets up no interface for a section with no mode, which a read reports as null (#307).
echo "--- a POST with no mode stores no mode, and the read answers null ---"
[ "$daemon" = 0 ] || wait_for "radio0 did not set up $id" 'radio0_set_up "$id"'
nomode=$(call -X POST -H 'Content-Type: application/json' "$URL/wireless/interfaces" -d '{
	"device": "radio0", "network": "lan", "ssid": "uapi-test-nomode", "encryption": "none"
}')
echo "$nomode" | tail -1 | grep -q '^200$' || fail "POST with no mode expected 200: $nomode"
nid=$(echo "$nomode" | grep -oE '"id": "[^"]+"' | head -1 | sed 's/^"id": "//; s/"$//')
[ -z "$($SSH "uci -q get wireless.$nid.mode")" ] || fail "a POST with no mode stored a mode"
echo "$(call "$URL/wireless/interfaces/$nid")" | sed '$d' | jq -e '.mode == null' >/dev/null \
	|| fail "a section with no mode did not read null"
if [ "$daemon" = 1 ]; then
	wait_for "radio0 did not set up the config that holds $nid" 'radio0_set_up "$nid"'
	[ -z "$(up_ifname "$nid")" ] || fail "wifi-scripts set up an interface for $nid, which has no mode"
fi

echo "--- a mode, ssid or key that the daemons refuse answers 422 ---"
for body in '{"mode":"wds"}' '{"ssid":"'"$(printf '%033d' 0)"'"}' \
	'{"encryption":"psk2","key":"short"}' '{"encryption":"sae","key":"'"$kh$kh"'"}' \
	'{"mode":"sta","encryption":"psk2","key":"'"$kh$kh"'"}' '{"encryption":"owe","ieee80211r":true}'; do
	r=$(call -X PATCH -H 'Content-Type: application/json' "$URL/wireless/interfaces/$nid" -d "$body")
	echo "$r" | tail -1 | grep -q '^422$' || fail "PATCH $body expected 422: $r"
done

# v4 (#307): a null mode is accepted and removes the option; the section then sets up nothing.
echo "--- a write that sends mode as null answers 200 and removes the stored mode ---"
sta=$(call -X POST -H 'Content-Type: application/json' "$URL/wireless/interfaces" -d '{
	"device": "radio0", "network": "lan", "mode": "sta", "ssid": "uapi-test-sta",
	"encryption": "psk2", "key": "correcthorse", "disabled": true
}')
echo "$sta" | tail -1 | grep -q '^200$' || fail "POST of a station expected 200: $sta"
stid=$(echo "$sta" | grep -oE '"id": "[^"]+"' | head -1 | sed 's/^"id": "//; s/"$//')
null_mode() {
	echo "$2" | tail -1 | grep -q '^200$' || fail "$1 expected 200: $2"
}
put_body=$(call "$URL/wireless/interfaces/$stid" | sed '$d' \
	| jq -c 'del(.id, .managed, .runtime, .has_key, .has_r0kh, .has_r1kh) | .mode = null')
null_mode "merge PATCH" "$(call -X PATCH -H 'Content-Type: application/json' "$URL/wireless/interfaces/$stid" -d '{"mode":null}')"
null_mode "PUT" "$(call -X PUT -H 'Content-Type: application/json' "$URL/wireless/interfaces/$stid" -d "$put_body")"
null_mode "JSON Patch remove" "$(call -X PATCH -H 'Content-Type: application/json-patch+json' \
	"$URL/wireless/interfaces/$stid" -d '[{"op":"remove","path":"/mode"}]')"
null_mode "JSON Patch replace" "$(call -X PATCH -H 'Content-Type: application/json-patch+json' \
	"$URL/wireless/interfaces/$stid" -d '[{"op":"replace","path":"/mode","value":null}]')"
null_mode "JSON Patch move" "$(call -X PATCH -H 'Content-Type: application/json-patch+json' \
	"$URL/wireless/interfaces/$stid" -d '[{"op":"move","from":"/mode","path":"/network"}]')"
null_mode "POST" "$(call -X POST -H 'Content-Type: application/json' "$URL/wireless/interfaces" \
	-d '{"device":"radio0","ssid":"uapi-test-nullmode","mode":null}')"
[ -z "$($SSH "uci -q get wireless.$stid.mode")" ] \
	|| fail "a null mode did not remove the stored mode"
# v4 (#307): the POST succeeds and stores a section with no mode.
nid2=$(call "$URL/wireless/interfaces" | sed '$d' | jq -r '.[] | select(.ssid == "uapi-test-nullmode") | .id // empty')
[ -n "$nid2" ] || fail "POST with mode null stored no section: $r"
[ -z "$($SSH "uci -q get wireless.$nid2.mode")" ] || fail "a POST with mode null stored a mode"
call -X DELETE "$URL/wireless/interfaces/$nid2" | tail -1 | grep -q '^204$' || fail "null-mode DELETE expected 204"
call -X DELETE "$URL/wireless/interfaces/$stid" | tail -1 | grep -q '^204$' || fail "station DELETE expected 204"

# netifd converts a number with ucode's `+v`, and validate.uc stops the setup of the radio for a
# reassociation_deadline outside 1000 to 65535 on any enabled SSID. wifi-scripts validates only an
# SSID that it sets up, and it sets up none without a mode (#307), so the section gets one first.
echo "--- a stored reassociation_deadline reads as wifi-scripts reads it, and one out of range stops the radio ---"
r=$(call -X PATCH -H 'Content-Type: application/json' "$URL/wireless/interfaces/$nid" -d '{"mode":"ap"}')
echo "$r" | tail -1 | grep -q '^200$' || fail "PATCH of mode ap expected 200: $r"
refused() { $SSH logread | grep -c 'reassociation_deadline: 500 is lower than the minimum value' || true; }
before=$(refused)
$SSH "uci set wireless.$nid.reassociation_deadline=' 500'; uci commit wireless; ubus call network reload"
r=$(call "$URL/wireless/interfaces/$nid" | sed '$d')
echo "$r" | jq -e '.reassociation_deadline == 500' >/dev/null || fail "' 500' did not read 500: $r"
sweep=$(call "$URL/uapi/diagnostics?validate=1" | sed '$d')
echo "$sweep" | jq -e --arg s "$nid" '.invalid_sections | tostring | contains($s)' >/dev/null \
	|| fail "the sweep did not list reassociation_deadline ' 500': $sweep"
[ "$daemon" = 0 ] || wait_for "validate.uc did not refuse reassociation_deadline 500" '[ "$(refused)" -gt "$before" ]'
$SSH "uci delete wireless.$nid.reassociation_deadline; uci commit wireless; ubus call network reload"
[ "$daemon" = 0 ] || wait_for "the radio did not come back after reassociation_deadline went" '[ -n "$(up_ifname "$nid")" ]'

# netifd reads `yes` as null, and validate.uc turns that into false, so wifi-scripts writes the
# key holder lists that it derives, where the default for psk2 is to generate the keys locally.
# Only this SSID can give hostapd the derived ff:ff:ff:ff:ff:ff entry: the PATCH above replaced
# the one of $sid.
echo "--- ft_psk_generate_local 'yes' reads false, as hostapd gets it ---"
$SSH "uci set wireless.$nid.encryption=psk2; uci set wireless.$nid.key=correcthorse
      uci set wireless.$nid.ieee80211r=1; uci set wireless.$nid.ft_psk_generate_local=yes
      uci commit wireless; ubus call network reload"
r=$(call "$URL/wireless/interfaces/$nid" | sed '$d')
echo "$r" | jq -e '.ft_psk_generate_local == false' >/dev/null || fail "ft_psk_generate_local 'yes' did not read false: $r"
[ "$daemon" = 0 ] || wait_for "hostapd did not get the key holders that wifi-scripts derives" \
	"$SSH 'cat /var/run/hostapd-*.conf' | grep -q '^r0kh=ff:ff:ff:ff:ff:ff \*'"

# wifi-scripts writes the 802.11k reports for any hostapd, and the 802.11v flags only suit the full
# one, which answers -veap. With a smaller one the write is refused, and hostapd keeps its config.
echo "--- the 802.11k and 802.11w options reach hostapd's config, and 802.11v needs the full hostapd ---"
hapd_conf() { $SSH 'cat /var/run/hostapd-*.conf 2>/dev/null' | grep -qx "$1"; }
r=$(call -X PATCH -H 'Content-Type: application/json' "$URL/wireless/interfaces/$nid" \
	-d '{"ieee80211k":true,"rrm_beacon_report":false,"ieee80211w":1,"ieee80211w_max_timeout":2000}')
echo "$r" | tail -1 | grep -q '^200$' || fail "PATCH of the 802.11k and 802.11w options: $r"
[ "$($SSH "uci get wireless.$nid.ieee80211w_max_timeout")" = 2000 ] || fail "ieee80211w_max_timeout was not stored"
if [ "$daemon" = 1 ]; then
	for l in rrm_neighbor_report=1 rrm_beacon_report=0 ieee80211w=1 assoc_sa_query_max_timeout=2000; do
		wait_for "hostapd did not get $l" "hapd_conf $l"
	done
fi
want=200
$SSH '[ ! -e /usr/sbin/hostapd ] || /usr/sbin/hostapd -veap' >/dev/null 2>&1 || want=422
r=$(call -X PATCH -H 'Content-Type: application/json' "$URL/wireless/interfaces/$nid" -d '{"bss_transition":true}')
echo "$r" | tail -1 | grep -q "^$want$" || fail "PATCH of bss_transition expected $want: $r"
[ "$daemon" = 0 ] || [ "$want" = 422 ] || wait_for "hostapd did not get bss_transition" "hapd_conf bss_transition=1"
r=$(call -X PATCH -H 'Content-Type: application/json' "$URL/wireless/interfaces/$nid" \
	-d '{"ieee80211k":null,"rrm_beacon_report":null,"ieee80211w":null,"ieee80211w_max_timeout":null,"bss_transition":null}')
echo "$r" | tail -1 | grep -q '^200$' || fail "PATCH that clears the options: $r"
[ -z "$($SSH "uci show wireless.$nid" | grep -E 'ieee80211[kw]|rrm_|bss_transition')" ] || fail "a null did not remove the options"

echo "--- a RADIUS server and its secret reach hostapd's config, and a new server does not get the secret ---"
r=$(call -X PATCH -H 'Content-Type: application/json' "$URL/wireless/interfaces/$nid" -d '{"encryption":"wpa2"}')
echo "$r" | tail -1 | grep -q '^422$' || fail "an EAP access point without a RADIUS server expected 422: $r"
r=$(call -X PATCH -H 'Content-Type: application/json' "$URL/wireless/interfaces/$nid" \
	-d '{"encryption":"wpa2","auth_server":["192.0.2.1"],"auth_secret":"radsecret"}')
echo "$r" | tail -1 | grep -q "^$want$" || fail "PATCH of the RADIUS server expected $want: $r"
if [ "$want" = 200 ]; then
	echo "$r" | sed '$d' | jq -e '.has_auth_secret and (has("auth_secret") | not) and .auth_server == ["192.0.2.1"]' >/dev/null \
		|| fail "the read showed the secret or lost the server: $r"
	if [ "$daemon" = 1 ]; then
		for l in auth_server_addr=192.0.2.1 auth_server_port=1812 auth_server_shared_secret=radsecret; do
			wait_for "hostapd did not get $l" "hapd_conf $l"
		done
	fi
	r=$(call -X PATCH -H 'Content-Type: application/json' "$URL/wireless/interfaces/$nid" -d '{"auth_server":["192.0.2.2"]}')
	echo "$r" | sed '$d' | jq -e '.has_auth_secret == false' >/dev/null || fail "the new server got the stored secret: $r"
	[ -z "$($SSH "uci -q get wireless.$nid.auth_secret")" ] || fail "the secret of the old server is still stored"
	r=$(call -X PATCH -H 'Content-Type: application/json' "$URL/wireless/interfaces/$nid" -d '{"encryption":"psk2","auth_server":null}')
	echo "$r" | tail -1 | grep -q '^200$' || fail "PATCH that removes the RADIUS server: $r"
fi
r=$(call -X PATCH -H 'Content-Type: application/json' "$URL/wireless/interfaces/$nid" -d '{"auth_server":["radius.lan"]}')
echo "$r" | tail -1 | grep -q '^422$' || fail "a RADIUS server by name expected 422: $r"

# netifd sets up no SSID of a disabled radio, so a stored value that wifi-scripts refuses is dormant
# there, and the write that turns the radio on is the one that makes the daemon read it.
echo "--- a radio does not come on while an enabled SSID of it holds a value that wifi-scripts refuses ---"
$SSH 'cp /etc/config/wireless /tmp/uapi20-radio.bak'
restore_radio() { $SSH 'test -e /tmp/uapi20-radio.bak && mv /tmp/uapi20-radio.bak /etc/config/wireless && ubus call network reload' || true; }
trap 'restore_radio; cleanup' EXIT INT TERM
r=$(call -X PATCH -H 'Content-Type: application/json' "$URL/wireless/devices/radio0" -d '{"disabled":true}')
echo "$r" | tail -1 | grep -q '^200$' || fail "PATCH radio0 disabled: $r"
$SSH "uci set wireless.uapi20r=wifi-iface; uci set wireless.uapi20r.device=radio0; uci set wireless.uapi20r.mode=ap
      uci set wireless.uapi20r.network=lan; uci set wireless.uapi20r.ssid=uapi-test-radio
      uci set wireless.uapi20r.encryption=none; uci set wireless.uapi20r.disabled=1
      uci set wireless.uapi20r.reassociation_deadline=500; uci commit wireless"
r=$(call -X PATCH -H 'Content-Type: application/json' "$URL/wireless/interfaces/uapi20r" -d '{"disabled":false}')
# v4 (#308): the stored reassociation_deadline=500 is an error the section holds, so any write is refused.
echo "$r" | tail -1 | grep -q '^422$' || fail "enabling an SSID with a stored bad value expected 422: $r"
echo "$r" | sed '$d' | jq -e '[.errors[] | [.field, .code]] == [["reassociation_deadline", "out_of_range"]]' >/dev/null \
	|| fail "expected the stored reassociation_deadline error: $r"
# LuCI or a hand edit can still enable the SSID.
$SSH 'uci set wireless.uapi20r.disabled=0; uci commit wireless'
r=$(call -X PATCH -H 'Content-Type: application/json' "$URL/wireless/devices/radio0" -d '{"disabled":false}')
echo "$r" | tail -1 | grep -q '^422$' || fail "turning radio0 on expected 422: $r"
echo "$r" | sed '$d' | jq -e '[.errors[] | [.field, .code]] == [["disabled", "conflict"]]
	and (.errors[0].message | contains("uapi20r (reassociation_deadline)"))' >/dev/null || fail "turning radio0 on: $r"
[ "$($SSH 'uci get wireless.radio0.disabled')" = 1 ] || fail "a refused PATCH turned radio0 on"
$SSH 'uci set wireless.uapi20r.disabled=1; uci commit wireless'
# v4 (#308): the SSID above could not be enabled while its stored value was bad, so the radio
# comes on cleanly; the stored error was already reported by the refused PATCH.
r=$(call -X PATCH -H 'Content-Type: application/json' "$URL/wireless/devices/radio0" -d '{"disabled":false}')
echo "$r" | tail -1 | grep -q '^200$' || fail "turning radio0 on after the refused SSID: $r"
$SSH 'uci delete wireless.uapi20r.reassociation_deadline; uci commit wireless'
r=$(call -X PATCH -H 'Content-Type: application/json' "$URL/wireless/interfaces/uapi20r" -d '{"disabled":false}')
echo "$r" | tail -1 | grep -q '^200$' || fail "enabling the SSID after the stored value was fixed out-of-band: $r"
[ "$daemon" = 0 ] || wait_for "wifi-scripts set up the enabled SSID for uapi20r" '[ -n "$(up_ifname uapi20r)" ]'
restore_radio
trap cleanup EXIT INT TERM

echo "--- DELETE all three ---"
call -X DELETE "$URL/wireless/interfaces/$nid" | tail -1 | grep -q '^204$' || fail "no-mode DELETE expected 204"
call -X DELETE "$URL/wireless/interfaces/$sid" | tail -1 | grep -q '^204$' || fail "secured DELETE expected 204"
call -X DELETE "$URL/wireless/interfaces/$id"  | tail -1 | grep -q '^204$' || fail "open DELETE expected 204"

echo "wireless.interfaces CRUD + key preservation ok."
