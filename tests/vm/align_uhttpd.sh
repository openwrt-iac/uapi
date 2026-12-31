#!/bin/sh
# The release image ships uhttpd and uhttpd-mod-ubus from the release build, and the feed is
# rebuilt after the release. uhttpd and its plugins share structs with no version pin between
# them: under uhttpd 2026.08.24, uhttpd-mod-ucode 2026.11.05 stops uhttpd at its start
# ("Unable to open ucode handler"), and under uhttpd 2026.11.05, uhttpd-mod-ubus 2026.08.24
# segfaults it on the first /ubus request. `apk add` of a dependency installs the plugin alone,
# so the family is aligned on the feed first, as docs/installation.md tells an operator to do.
# The feed server cuts transfers at times, and apk keeps the indexes that it got whole.
set -eu
"$(dirname "$0")/ssh.sh" '
	apk_retry() {
		n=1
		until out=$(apk "$@" 2>&1); do
			[ $n -lt 5 ] || { echo "$out"; echo "apk $1 failed in the VM"; exit 1; }
			n=$((n + 1))
			sleep 2
		done
	}
	apk_retry update
	apk_retry upgrade uhttpd uhttpd-mod-ubus uhttpd-mod-ucode uhttpd-mod-lua
	echo "$out" | tail -5
	apk list -I 2>/dev/null | grep "^uhttpd" | cut -d" " -f1
'
