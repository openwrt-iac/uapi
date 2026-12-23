#!/bin/sh
set -eu

APK_PATH=${1:-}
OLD_APK=${2:-}
PREV_APK=${3:-}
[ -n "$APK_PATH" ] || { echo "usage: $0 <path-to-uapi.apk> [<path-to-uapi-3.2.0.apk> [<path-to-uapi-4.1.1.apk>]]"; exit 1; }
[ -f "$APK_PATH" ] || { echo "no such file: $APK_PATH"; exit 1; }
[ -z "$OLD_APK" ] || [ -f "$OLD_APK" ] || { echo "no such file: $OLD_APK"; exit 1; }
[ -z "$PREV_APK" ] || [ -f "$PREV_APK" ] || { echo "no such file: $PREV_APK"; exit 1; }

SSH="tests/vm/ssh.sh"
URL=http://127.0.0.1:8080/api/v4

fail() { echo "FAIL: $*"; exit 1; }

assert_store_kept() {
	$SSH 'test -f /etc/config/uapi' || fail "/etc/config/uapi is missing $1"
	$SSH 'test "$(find /etc/config/uapi -perm 600)" = /etc/config/uapi' || fail "/etc/config/uapi is not mode 0600 $1"
	$SSH 'apk info -W /etc/config/uapi | grep -q "owned by uapi-"' || fail "the package does not own /etc/config/uapi $1"
	$SSH 'sysupgrade -l | grep -qx /etc/config/uapi' || fail "sysupgrade -l does not list the token store $1"
}

assert_no_token() {
	$SSH 'uci -q show uapi | grep -q "=token$"' && fail "the token store holds a token $1" || true
}

push_file() { $SSH "cat > $2" < "$1"; }

echo "--- push apk into the VM ---"
push_file "$APK_PATH" /tmp/uapi.apk

echo "--- mark the VM insecure for non-localhost testing ---"
$SSH 'touch /etc/uapi.insecure'

echo "--- align the uhttpd family on the feed ---"
tests/vm/align_uhttpd.sh

echo "--- apk add the uapi package ---"
$SSH 'apk add --allow-untrusted /tmp/uapi.apk 2>&1 | tail -10'

echo "--- the package carries the netifd floor that keeps it off OpenWrt 25.12 ---"
$SSH 'apk info -R uapi' | grep -q '^netifd>=' || fail "the package does not depend on a netifd version"

echo "--- post-install: uci-defaults should have wired the prefix and removed itself ---"
$SSH 'uci show uhttpd.main.ucode_prefix' | grep -q '/api/v4=/usr/share/uapi/main.uc' \
	|| fail "ucode_prefix not wired by uci-defaults"
$SSH 'test ! -e /etc/uci-defaults/99-uapi' || fail "uci-defaults script was not removed after running"

echo "--- post-install: the package installed the token store, without a token ---"
assert_store_kept "after a fresh install"
assert_no_token "after a fresh install"
$SSH 'uapi-token list' || fail "uapi-token list failed on a store without tokens"

echo "--- the test scripts of the openwrt/packages CI pass ---"
# The version of the APK under test, not of the checkout. apk spells a prerelease 4.2.0_rc1 and
# VERSION spells it 4.2.0-rc1. openwrt/packages carries no prerelease.
version=$($SSH 'apk list -I uapi' | cut -d' ' -f1 | sed -n 's/^uapi-\(.*\)-r[0-9]*$/\1/p' | tr _ -)
[ -n "$version" ] || fail "apk list -I uapi gave no version"
for f in test.sh test-version.sh; do
	push_file "build/openwrt/uapi/$f" "/tmp/$f"
	$SSH "PKG_NAME=uapi PKG_VERSION=$version sh /tmp/$f" || fail "$f of the package failed"
done

echo "--- /api/v4/healthz reachable ---"
healthz=$(curl -sS -w "\n%{http_code}" "$URL/healthz")
echo "$healthz"
echo "$healthz" | tail -1 | grep -q '^200$' || fail "healthz expected 200"

echo "--- mint a token and curl a curated endpoint ---"
ADMIN_TOKEN=$($SSH 'uapi-token create --name smoke --scope "*:rw"' 2>/dev/null | head -1)
[ -n "$ADMIN_TOKEN" ] || fail "uapi-token create produced no token"
echo "  token length: ${#ADMIN_TOKEN}"

sys=$(curl -sS -H "Authorization: Bearer $ADMIN_TOKEN" -w "\n%{http_code}" "$URL/system")
echo "$sys" | tail -1 | grep -q '^200$' || fail "GET /system expected 200"
echo "$sys" | grep -q '"hostname"' || fail "GET /system missing hostname field"

echo "--- openapi.json reachable ---"
oa=$(curl -sS -o /dev/null -w "%{http_code}" "$URL/openapi.json")
[ "$oa" = "200" ] || fail "openapi.json expected 200, got $oa"

echo "--- token store preserved across reinstall (apk add same package over itself) ---"
$SSH 'cp /etc/config/uapi /tmp/uapi.conf.before'
$SSH 'apk add --allow-untrusted --force-reinstall /tmp/uapi.apk 2>&1 | tail -5 || apk add --allow-untrusted /tmp/uapi.apk 2>&1 | tail -5'
$SSH 'test -f /etc/config/uapi' || fail "/etc/config/uapi vanished on reinstall"
$SSH 'cmp /etc/config/uapi /tmp/uapi.conf.before' \
	|| fail "/etc/config/uapi changed on reinstall"
$SSH 'uci show >/dev/null' || fail "uci fails beside the files that the reinstall left in /etc/config"
reinstall_check=$(curl -sS -H "Authorization: Bearer $ADMIN_TOKEN" -w "\n%{http_code}" "$URL/system")
echo "$reinstall_check" | tail -1 | grep -q '^200$' \
	|| fail "token from before reinstall no longer works"
$SSH 'rm -f /tmp/uapi.conf.before'

echo "--- a missing token store: no token authenticates, and a create makes it again ---"
$SSH 'mv /etc/config/uapi /tmp/uapi.store'
missing=$(curl -sS -o /dev/null -w "%{http_code}" -H "Authorization: Bearer $ADMIN_TOKEN" "$URL/system")
[ "$missing" = "401" ] || fail "GET /system without a store expected 401, got $missing"
$SSH 'uapi-token list' || fail "uapi-token list failed without a store"
$SSH 'uapi-token create --name missing --scope "*:ro" >/dev/null 2>&1' || fail "uapi-token create failed without a store"
$SSH 'test "$(find /etc/config/uapi -perm 600)" = /etc/config/uapi' || fail "uapi-token create made a store that is not mode 0600"
$SSH 'mv /tmp/uapi.store /etc/config/uapi'

# procd kills every process of the cgroup of uhttpd when uhttpd stops, so a script that restarts
# uhttpd from there leaves it down, and apk dies before it writes its database.
under_uhttpd() {
	$SSH 'mkdir -p /www/cgi-bin && cat > /www/cgi-bin/smoke-apk && chmod +x /www/cgi-bin/smoke-apk' <<-CGI
	#!/bin/sh
	printf 'Content-Type: text/plain\r\n\r\n'
	$1 >/tmp/smoke-apk.log 2>&1
	echo "apk exit \$?"
	CGI
	was=$($SSH 'pgrep -o uhttpd')
	reply=$(curl -sS -m 50 "${URL%/api/v4}/cgi-bin/smoke-apk" || true)
	[ "$reply" = "apk exit 0" ] || { $SSH 'cat /tmp/smoke-apk.log'; fail "'$1' under uhttpd answered '$reply'"; }
	for i in $(seq 1 20); do
		now=$($SSH 'pgrep -o uhttpd' || true)
		[ -n "$now" ] && [ "$now" != "$was" ] && break
		sleep 1
	done
	[ -n "$now" ] && [ "$now" != "$was" ] || fail "uhttpd did not restart after '$1' under uhttpd"
	sleep 1
	$SSH 'rm -f /www/cgi-bin/smoke-apk /tmp/smoke-apk.log'
}

echo "--- a reinstall and a removal that uhttpd runs, as LuCI does, bring uhttpd back ---"
# The image gets uhttpd only as a dependency of uapi, so apk removes it with uapi and stops it.
$SSH 'apk add uhttpd >/dev/null 2>&1' || fail "apk add uhttpd"
under_uhttpd 'apk add --allow-untrusted --force-reinstall /tmp/uapi.apk'
curl -sS -o /dev/null -w "%{http_code}" "$URL/healthz" | grep -q '^200$' || fail "healthz expected 200 after a reinstall under uhttpd"
under_uhttpd 'apk del uapi'
$SSH 'apk info -e uapi' >/dev/null && fail "apk still lists uapi after a removal under uhttpd" || true
curl -sS -o /dev/null -w "%{http_code}" "$URL/healthz" | grep -q '^404$' || fail "healthz expected 404 after a removal under uhttpd"
$SSH 'apk add --allow-untrusted /tmp/uapi.apk 2>&1 | tail -5'
$SSH 'apk del uhttpd >/dev/null 2>&1' || true

echo "--- apk remove cleans up the uhttpd prefix ---"
$SSH 'apk del uapi 2>&1 | tail -5'
$SSH 'uci show uhttpd.main.ucode_prefix' 2>/dev/null | grep '/api/v4=' && fail "ucode_prefix still wired after removal" || true
echo "  prefix removed"

echo "--- a token store that holds a token is preserved across remove ---"
$SSH 'test -f /etc/config/uapi' || fail "/etc/config/uapi disappeared on remove"

echo "--- apk del --purge deletes the token store ---"
$SSH 'apk add --allow-untrusted /tmp/uapi.apk 2>&1 | tail -5'
$SSH 'apk del --purge uapi 2>&1 | tail -5'
$SSH 'test ! -e /etc/config/uapi' || fail "/etc/config/uapi is still there after apk del --purge"

install_release() {
	$SSH 'apk del uapi >/dev/null 2>&1; rm -f /etc/config/uapi /etc/config/uapi.apk-new'
	$SSH "apk add --allow-untrusted $1 2>&1 | tail -5"
	$SSH 'test -f /etc/config/uapi' || fail "$1 left no /etc/config/uapi"
	if $SSH 'apk info -W /etc/config/uapi 2>&1' | grep -q 'owned by uapi-'; then owned=yes; else owned=no; fi
	[ "$owned" = "$2" ] || fail "$1: the package owns /etc/config/uapi: $owned, expected $2"
}

upgrade_keeps_tokens() {
	install_release "$1" "$2"
	TOKEN=$($SSH 'uapi-token create --name upgrade --scope "*:ro"' 2>/dev/null | head -1)
	[ -n "$TOKEN" ] || fail "uapi-token create of $1 produced no token"
	$SSH 'cp /etc/config/uapi /tmp/uapi.conf.before'
	$SSH 'apk add --allow-untrusted /tmp/uapi.apk 2>&1 | tail -5'
	$SSH 'cmp /etc/config/uapi /tmp/uapi.conf.before' || fail "the upgrade from $1 changed /etc/config/uapi"
	assert_store_kept "after the upgrade from $1 with tokens"
	upgraded=$(curl -sS -o /dev/null -w "%{http_code}" -H "Authorization: Bearer $TOKEN" "$URL/system")
	[ "$upgraded" = "200" ] || fail "a token of $1 expected 200 after the upgrade, got $upgraded"
}

if [ -n "$OLD_APK" ]; then
	push_file "$OLD_APK" /tmp/uapi-old.apk

	echo "--- upgrade from $(basename "$OLD_APK") keeps the tokens ---"
	upgrade_keeps_tokens /tmp/uapi-old.apk yes
	$SSH 'uci show uhttpd.main.ucode_prefix' | grep '/api/v3=' && fail "the upgrade left the /api/v3 mount" || true

	echo "--- upgrade from $(basename "$OLD_APK") with the store as shipped ---"
	install_release /tmp/uapi-old.apk yes
	$SSH 'apk add --allow-untrusted /tmp/uapi.apk 2>&1 | tail -5'
	assert_store_kept "after the upgrade with the store as shipped"
	assert_no_token "after the upgrade with the store as shipped"

	# apk-tools 3 deletes a changed conffile with --purge only when it removes the package.
	echo "--- upgrade from $(basename "$OLD_APK") with --purge keeps the tokens ---"
	install_release /tmp/uapi-old.apk yes
	$SSH 'uapi-token create --name purged --scope "*:ro" >/dev/null 2>&1'
	$SSH 'cp /etc/config/uapi /tmp/uapi.conf.before'
	$SSH 'apk --purge add --allow-untrusted /tmp/uapi.apk 2>&1 | tail -5'
	$SSH 'cmp /etc/config/uapi /tmp/uapi.conf.before' || fail "the upgrade with --purge changed /etc/config/uapi"

	$SSH 'rm -f /tmp/uapi-old.apk'
fi

if [ -n "$PREV_APK" ]; then
	push_file "$PREV_APK" /tmp/uapi-prev.apk

	echo "--- upgrade from $(basename "$PREV_APK"), whose package does not own the store, keeps the tokens ---"
	upgrade_keeps_tokens /tmp/uapi-prev.apk no

	echo "--- a move back to $(basename "$PREV_APK") keeps the tokens, and loses them with --purge ---"
	$SSH 'cp /etc/config/uapi /tmp/uapi.conf.before'
	$SSH 'apk add --allow-untrusted /tmp/uapi-prev.apk 2>&1 | tail -5'
	$SSH 'cmp /etc/config/uapi /tmp/uapi.conf.before' || fail "the move back to $(basename "$PREV_APK") changed /etc/config/uapi"
	$SSH 'apk add --allow-untrusted /tmp/uapi.apk 2>&1 | tail -5'
	$SSH 'apk --purge add --allow-untrusted /tmp/uapi-prev.apk 2>&1 | tail -5'
	assert_no_token "after the move back to $(basename "$PREV_APK") with --purge"

	$SSH 'rm -f /tmp/uapi-prev.apk'
fi

$SSH 'rm -f /tmp/uapi.conf.before'

echo "release apk smoke ok"
