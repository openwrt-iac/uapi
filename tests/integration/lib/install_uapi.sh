SSH="tests/vm/ssh.sh"
UAPI_PREFIX_ENTRY="/api/v4=/usr/share/uapi/main.uc"
# A standing box that ran the 3.x suite still mounts main.uc at /api/v3.
UAPI_OLD_PREFIX_ENTRY="/api/v3=/usr/share/uapi/main.uc"

# Everything the box runs. Named once so the push and the fingerprint below
# cannot drift apart and start attesting to a different set of files than the
# one actually installed. The spec goes over on its own, as the compact copy
# that the release APK installs, so its source and the tool that compacts it
# are named apart, and so is the package Makefile, whose DEPENDS the bootstrap
# installs.
PUSH_PATHS="src/main.uc src/raw.uc VERSION cli/uapi-token src/lib src/resources"
SPEC_SOURCE=build/openapi.json
SPEC_TOOL=tools/compact_json.py
PKG_MAKEFILE=build/openwrt/uapi/Makefile

fail() { echo "FAIL: $*"; exit 1; }

push_file_to_vm() {
	$SSH "cat > $2" < "$1"
}

# The feed server cuts transfers at times. The output holds every attempt, because the one that
# installed a package can fail on another.
vm_apk_add() {
	local n=1
	until $SSH "apk add $* 2>&1"; do
		[ $n -lt 5 ] || return 1
		n=$((n + 1))
	done
}

ensure_wireless_radio() {
	if $SSH 'ls /sys/class/ieee80211/ 2>/dev/null | grep -q .'; then return 0; fi
	vm_apk_add kmod-mac80211-hwsim || return 1
	$SSH 'modprobe mac80211_hwsim radios=1' || return 1
	# The module registers its radios through netlink, which a snapshot image
	# has taken 10 s and more to finish: too short a wait reads as no radio.
	for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
		$SSH 'ls /sys/class/ieee80211/ 2>/dev/null | grep -q .' && break
		sleep 1
	done
	$SSH 'ls /sys/class/ieee80211/ 2>/dev/null | grep -q .' || return 1
	$SSH 'wifi config 2>&1 | tail -3' >/dev/null 2>&1 || true
	return 0
}

# Content fingerprint of exactly what gets pushed, and of the DEPENDS that get
# installed, so a change to DEPENDS alone is not a no-op on a standing box.
# Paths are included so a rename counts as a change, and mtimes are not, so an
# untouched tree keeps its fingerprint across runs.
source_fingerprint() {
	# shellcheck disable=SC2086
	find $PUSH_PATHS $SPEC_SOURCE $SPEC_TOOL $PKG_MAKEFILE -type f | sort | xargs md5sum | md5sum | cut -d' ' -f1
}

# The DEPENDS of the package is the one source of truth for what the handler
# needs: the bootstrap installs exactly what `apk add uapi` would pull, so the
# suite can never run against a module list the package does not ship. A
# hand-kept list here once missed ucode-mod-log, which the stable image ships
# and the main snapshot's bare image does not, and the handler then killed
# uhttpd at its start on every request. EXTRA_DEPENDS is left out: it only
# sets a floor on netifd, which every image has.
package_depends() {
	awk '/^[ \t]*DEPENDS:=/ { f = 1; sub(/^.*DEPENDS:=/, "") }
	     f { print; if (!/\\$/) f = 0 }' "$PKG_MAKEFILE" \
		| tr ' \\' '  ' | tr -s ' ' '\n' | sed 's/^+//' | grep -v '^$' | tr '\n' ' '
}

# Bootstrap: install deps, push every source file in a single tar stream and
# the compact spec after it, wire the uhttpd prefix, restart. Each request to
# /api/v4 forks a fresh ucode child that reads the on-disk source, so per-test
# isolation only needs a clean token store, not a re-copy of the source tree.
#
# The sentinel records WHICH tree is installed, not merely that something is.
# A bare "have we bootstrapped" flag lives in tmpfs and so outlives the session
# that wrote it: a leftover one silently made the whole suite exercise whatever
# was already on the box instead of the working tree, and a run that passed
# that way looked exactly like a real pass. Recording the fingerprint also
# makes an edit-then-rerun cycle correct rather than merely fast.
bootstrap_uapi() {
	local want installed spec deps install_out
	want=$(source_fingerprint)
	installed=$($SSH 'cat /var/run/uapi-bootstrapped 2>/dev/null' 2>/dev/null || true)
	if [ "$want" = "$installed" ] && [ -z "${UAPI_FORCE_BOOTSTRAP:-}" ]; then
		return 0
	fi

	deps=$(package_depends)
	[ -n "$deps" ] || fail "no DEPENDS parsed from $PKG_MAKEFILE"
	if ! install_out=$(vm_apk_add "$deps"); then
		printf '%s\n' "$install_out"
		fail "apk add of the package DEPENDS failed on the test box"
	fi
	printf '%s\n' "$install_out" | tail -3
	case "$install_out" in
	*rpcd-mod-iwinfo*)
		# rpcd loads its plugins only at start, so one installed under a
		# running rpcd stays invisible until it restarts.
		$SSH '/etc/init.d/rpcd restart >/dev/null 2>&1 || true'
		;;
	esac
	# shellcheck disable=SC2086
	if ! tar c -C . $PUSH_PATHS \
		| $SSH '
			rm -rf /tmp/uapi-bundle &&
			mkdir -p /tmp/uapi-bundle /usr/share/uapi/lib /usr/share/uapi/resources &&
			tar x -C /tmp/uapi-bundle &&
			cp /tmp/uapi-bundle/src/main.uc /usr/share/uapi/main.uc &&
			cp /tmp/uapi-bundle/src/raw.uc /usr/share/uapi/raw.uc &&
			cp /tmp/uapi-bundle/VERSION /usr/share/uapi/VERSION &&
			cp /tmp/uapi-bundle/src/lib/*.uc /usr/share/uapi/lib/ &&
			cp /tmp/uapi-bundle/src/resources/*.uc /usr/share/uapi/resources/ &&
			cp /tmp/uapi-bundle/cli/uapi-token /usr/bin/uapi-token &&
			chmod +x /usr/bin/uapi-token &&
			rm -rf /tmp/uapi-bundle
		'
	then
		fail "pushing the uapi source to the test box failed; the box still runs whatever it had"
	fi
	spec=$(mktemp)
	if ! python3 "$SPEC_TOOL" "$SPEC_SOURCE" "$spec" \
		|| ! push_file_to_vm "$spec" /usr/share/uapi/openapi.json
	then
		rm -f "$spec"
		fail "pushing the compact spec to the test box failed, so the box still serves whatever spec it had"
	fi
	rm -f "$spec"

	# The fingerprint is written last and only on success, so a push that dies
	# halfway leaves no claim about what is installed and the next run retries.
	$SSH "touch /etc/uapi.insecure
	      uci -q del_list uhttpd.main.ucode_prefix='$UAPI_OLD_PREFIX_ENTRY' || true
	      uci -q del_list uhttpd.main.ucode_prefix='$UAPI_PREFIX_ENTRY' || true
	      uci add_list uhttpd.main.ucode_prefix='$UAPI_PREFIX_ENTRY'
	      uci commit uhttpd
	      /etc/init.d/uhttpd restart
	      printf %s '$want' > /var/run/uapi-bootstrapped"
	sleep 2
}

# install_uapi is kept for backward compat with every existing integration
# test. After bootstrap it's lightweight: clean the token store and mint
# the per-test tokens. The bootstrap step is a no-op on second-and-later
# calls thanks to the sentinel.
install_uapi() {
	bootstrap_uapi
	ensure_daemon_packages || echo "WARN: lldpd/vnstat2 not installable; their resources will answer 503"
	$SSH 'rm -f /etc/config/uapi'
	ADMIN_TOKEN=$($SSH 'uapi-token create --name test_admin --scope "*:rw"' 2>/dev/null | head -1)
	RO_TOKEN=$($SSH 'uapi-token create --name test_readonly --scope "*:ro"' 2>/dev/null | head -1)
	FW_RO_TOKEN=$($SSH 'uapi-token create --name test_firewall_ro --scope "firewall:ro"' 2>/dev/null | head -1)
	export ADMIN_TOKEN RO_TOKEN FW_RO_TOKEN
}

# firewall4 renders the uci config and nftables loads it as one atomic
# transaction, so an HTTP 200 says nothing about whether a rule exists on the
# box. fw4 silently drops a section it cannot parse, and nft rejects the whole
# table if any rendered rule is invalid. Both failures are invisible to a
# status-code assertion, and both have shipped.
#
# These assert on what fw4 RENDERS from uci rather than on the applied table.
# The CI image stubs /etc/init.d/firewall to a no-op because applying a real
# ruleset would tear down the port forwards the tests run over, so the live
# table is never populated here. Rendering needs no running firewall, shows
# both failures anyway (a dropped section emits no rule; an unloadable one
# fails `nft -c`), and is equally safe to run against a real router.

# Guards against the assertions quietly passing on an image missing either tool,
# which would recreate exactly the false confidence this is meant to remove.
# Memoized because the answer cannot change mid-run and every assertion would
# otherwise spend an SSH round trip re-asking.
require_fw4() {
	if [ -z "${FW4_PRESENT:-}" ]; then
		$SSH 'command -v fw4 >/dev/null 2>&1 && command -v nft >/dev/null 2>&1' \
			|| fail "the test image lacks fw4 or nft; the firewall assertions cannot run"
		FW4_PRESENT=1
	fi
}

fw4_render() {
	$SSH 'fw4 print 2>/dev/null'
}

# fw4 tags every rule it emits with `!fw4: <section>` on the same line as the
# match, so passing the section id first and a rendered fragment second pins the
# fragment to the section under test instead of to any rule that happens to
# contain it. On failure, report fw4's own complaint: a dropped section is nearly
# always the reason, and the warning names the option at fault.
assert_fw4_emits() {
	require_fw4
	local hits needle warnings why
	hits=$(fw4_render)
	for needle in "$@"; do
		hits=$(printf '%s\n' "$hits" | grep -F -- "$needle" || true)
	done
	if [ -z "$hits" ]; then
		warnings=$($SSH 'fw4 print 2>&1 >/dev/null' | grep -v 'is disabled' || true)
		why=$(printf '%s\n' "$warnings" \
			| grep -iF -- "$(printf '%s' "$1" | sed 's/^!fw4: //')" | head -2)
		[ -n "$why" ] || why=$(printf '%s\n' "$warnings" | head -3 | tr '\n' ' ')
		fail "firewall4 renders no single rule matching '$*' -- ${why:-no fw4 warning either; the section may never have been written}"
	fi
}

assert_fw4_omits() {
	require_fw4
	if fw4_render | grep -qF -- "$1"; then
		fail "firewall4 still renders a rule matching '$1'"
	fi
}

# Check-loads the rendered ruleset without applying it, which is the assertion
# that catches the atomic-failure class: nft -f is all-or-nothing, so a single
# unrenderable token rejects every rule and the router keeps its old ruleset
# while `firewall reload` still exits 0.
assert_fw4_loads() {
	require_fw4
	local rendered err
	rendered=$(fw4_render)
	# nft -c exits 0 on empty input, so an fw4 that rendered nothing at all would
	# otherwise pass the very check this exists to make.
	if [ -z "$rendered" ]; then
		fail "fw4 rendered no ruleset at all: $($SSH 'fw4 print 2>&1 >/dev/null' | head -3 | tr '\n' ' ')"
	fi
	err=$(printf '%s\n' "$rendered" | $SSH 'nft -c -f - 2>&1' | head -3)
	[ -z "$err" ] || fail "nftables would reject the whole ruleset: $err"
}

# The same gap on the dhcp side. uapi writes /etc/config/dhcp, and dnsmasq
# compiles that into /var/etc/dnsmasq.conf.<id> on reload; a write that reaches
# uci but never reaches the compiled file is invisible to a status code and to
# a read-back. `dnsmasq --test` is the counterpart to `nft -c`: it parses the
# generated file and reports a bad option or a bad value without disturbing the
# running server.
# Every instance, not just the first. OpenWrt compiles one file per `config
# dnsmasq` section, and dhcp/hosts exposes an `instance` field, so a host bound
# to a non-default instance lands in a file that a `head -1` glob never reads:
# that reported "no line matching" for a host the daemon had compiled correctly,
# and it also skipped a syntax error in any instance but the first.
#
# Caveat: deleting an instance leaves its compiled file behind until dnsmasq is
# restarted, so on a box with that history the glob can read a stale file. The
# tests never create or delete instances, so this cannot arise in a suite run.
DNSMASQ_CONFS='/var/etc/dnsmasq.conf.*'

require_dnsmasq() {
	if [ -z "${DNSMASQ_PRESENT:-}" ]; then
		$SSH "command -v dnsmasq >/dev/null 2>&1 && ls $DNSMASQ_CONFS >/dev/null 2>&1" \
			|| fail "the test image has no dnsmasq or no compiled config; the dhcp assertions cannot run"
		DNSMASQ_PRESENT=1
	fi
}

dnsmasq_render() {
	$SSH "cat $DNSMASQ_CONFS 2>/dev/null"
}

# dnsmasq --test takes one file at a time, so check each instance and report the
# first complaint. Empty output means every instance parsed.
dnsmasq_complaints() {
	$SSH "for f in $DNSMASQ_CONFS; do dnsmasq --test -C \"\$f\" 2>&1; done" \
		| grep -v 'syntax check OK' || true
}

# The reload of dnsmasq.init returns before dnsmasq listens. A check that a name has no answer
# passes on "Connection refused" too, so ask again until dnsmasq replies.
dnsmasq_answer() {
	local out n=0
	while [ $n -lt 15 ]; do
		out=$($SSH "nslookup $1 127.0.0.1 2>&1" || true)
		case "$out" in
		*"no servers could be reached"*|"") ;;
		*) printf '%s\n' "$out"; return 0 ;;
		esac
		n=$((n + 1)); sleep 1
	done
	echo "FAIL: dnsmasq did not reply for $1: $out" >&2
	return 1
}

assert_dnsmasq_emits() {
	require_dnsmasq
	if ! dnsmasq_render | grep -qF -- "$1"; then
		local why
		why=$(dnsmasq_complaints | head -2 | tr '\n' ' ')
		fail "no dnsmasq instance compiled a line matching '$1' -- ${why:-no dnsmasq complaint either; the section may never have been written}"
	fi
}

assert_dnsmasq_omits() {
	require_dnsmasq
	if dnsmasq_render | grep -qF -- "$1"; then
		fail "a dnsmasq instance still compiles a line matching '$1'"
	fi
}

assert_dnsmasq_loads() {
	require_dnsmasq
	local rendered err
	rendered=$(dnsmasq_render)
	# An empty compiled file would sail through --test, which is the same trap
	# nft -c has on empty input.
	if [ -z "$rendered" ]; then
		fail "dnsmasq compiled no config at all"
	fi
	err=$(dnsmasq_complaints | head -3 | tr '\n' ' ')
	[ -z "$err" ] || fail "dnsmasq would reject its own compiled config: $err"
}

# lldpd and vnstat2 are outside the bare image, so their resources answered 503
# init_script_missing and were never exercised against a real daemon. That is how
# `vnstat/interfaces` shipped modelling a section type vnstat never reads.
#
# Installed here rather than inside a test, and guarded on its own rather than on the
# bootstrap fingerprint, which covers the source tree and not this package list: adding
# a package would otherwise be a no-op on any VM already carrying the current source.
ensure_daemon_packages() {
	$SSH 'apk info -e lldpd >/dev/null 2>&1 && apk info -e vnstat2 >/dev/null 2>&1' && return 0
	vm_apk_add lldpd vnstat2 || return 1
	$SSH 'apk info -e lldpd >/dev/null 2>&1 && apk info -e vnstat2 >/dev/null 2>&1'
}

# netifd restarts a wireguard interface on every peer change (its ucode proto
# handler reads the peer sections as part of the interface config), so the
# kernel state of a write lands seconds after the write returned, and a check
# that runs at once can see the interface mid-cycle.
wait_iface_settled() {
	n=0
	while [ $n -lt 20 ]; do
		st=$($SSH "ubus call network.interface.$1 status 2>/dev/null" || true)
		printf '%s' "$st" | grep -q '"up": *true' \
			&& printf '%s' "$st" | grep -q '"pending": *false' && return 0
		n=$((n + 1)); sleep 1
	done
	return 1
}

# kmod-wireguard alone is not enough. netifd scans /lib/netifd/proto only when it
# starts, so a proto handler installed underneath a running netifd stays invisible
# and proto=wireguard never gets a netdev. The restart has to be detached, since
# it drops the link this ssh session is riding on. Readiness is netifd actually
# advertising the handler, not a fixed sleep.
ensure_wireguard() {
	$SSH 'apk info -e kmod-wireguard >/dev/null 2>&1 && apk info -e wireguard-tools >/dev/null 2>&1' && {
		$SSH 'lsmod | grep -q "^wireguard " || modprobe wireguard 2>/dev/null
		      lsmod | grep -q "^wireguard " && command -v wg >/dev/null' && \
		$SSH 'ubus call network get_proto_handlers 2>/dev/null | grep -q wireguard' && return 0
	}

	vm_apk_add kmod-wireguard wireguard-tools || return 1
	$SSH '(sleep 1; /etc/init.d/network restart) >/dev/null 2>&1 &' || true

	n=0
	while [ $n -lt 40 ]; do
		if $SSH 'ubus call network get_proto_handlers 2>/dev/null | grep -q wireguard'; then
			$SSH 'lsmod | grep -q "^wireguard " || modprobe wireguard 2>/dev/null' || true
			$SSH 'lsmod | grep -q "^wireguard " && command -v wg >/dev/null' && return 0
		fi
		n=$((n + 1)); sleep 2
	done
	return 1
}

# The busybox applet, the only ip of an OpenWrt main image, ignores the proto filter and decodes no
# tunnel. A download that the CDN cuts leaves the applet, and the tests then read wrong routes.
ensure_iproute2() {
	local n=0
	until $SSH 'ip -V 2>&1 | grep -q iproute2'; do
		[ $n -lt 3 ] || return 1
		$SSH 'apk add ip-tiny 2>&1 | tail -2' || true
		n=$((n + 1))
	done
}

# Real handlers of protos that uapi does not model, a test handler that keeps the config netifd
# hands it, so that a write is checked against what the handler receives, and the tools with which
# test 62 reads a tunnel back from the kernel, since the ip of busybox decodes none. netifd scans
# /lib/netifd/proto, and reads the option list and the flags of each handler, only when it starts,
# as for wireguard above. So a changed init_config of the test handler reaches it only through a
# restart.
proto_handlers_ready() {
	$SSH 'lsmod | grep -q "^dummy " && ip -V 2>&1 | grep -q iproute2 && apk info -e ucode-mod-rtnl >/dev/null' \
		&& [ "$($SSH 'md5sum < /lib/netifd/proto/uapitest.sh' 2>/dev/null)" \
			= "$(md5sum < tests/integration/lib/uapitest_proto.sh)" ] \
		&& $SSH 'ubus call network get_proto_handlers 2>/dev/null' \
		| jq -e 'has("6in4") and has("gre") and has("ipip") and has("vxlan") and has("uapitest")' >/dev/null
}

ensure_proto_handlers() {
	proto_handlers_ready && return 0
	local netifd
	netifd=$($SSH 'pidof netifd')
	# ip-full decodes tunnels too, and apk refuses ip-tiny beside it.
	vm_apk_add 6in4 gre ipip vxlan kmod-dummy ucode-mod-rtnl || return 1
	$SSH 'modprobe dummy' || return 1
	ensure_iproute2 || return 1
	push_file_to_vm tests/integration/lib/uapitest_proto.sh /lib/netifd/proto/uapitest.sh || return 1
	$SSH 'chmod +x /lib/netifd/proto/uapitest.sh; (sleep 1; /etc/init.d/network restart) >/dev/null 2>&1 &' || true
	# When only the test handler changed, the old netifd lists every handler already.
	n=0
	while [ $n -lt 40 ]; do
		[ "$($SSH 'pidof netifd' 2>/dev/null)" != "$netifd" ] && proto_handlers_ready && return 0
		n=$((n + 1)); sleep 2
	done
	return 1
}
