#!/bin/sh
# openwrt-sdk.sh - resolve and fetch the OpenWrt main snapshot SDK for one target.
#
# Usage:
#   tools/openwrt-sdk.sh name <target>           print the tarball filename
#   tools/openwrt-sdk.sh key <target>            print the cache key: the filename and the start of its sha256
#   tools/openwrt-sdk.sh fetch <target> [dest]   download, verify, extract into dest
#
# target is an OpenWrt target path, e.g. x86/64 or armsr/armv8.
#
# A snapshot SDK changes daily and keeps its filename, and OpenWrt deletes the previous one, so no
# checksum in the repo can pin it. The pin is the key instead: fetch checks the signature of the
# sha256sums published beside the tarball against build/openwrt-snapshot-usign.pub, the usign key
# of the OpenWrt snapshot builds, and then the tarball against those sums. SIGNIFY names the
# verifier, signify-openbsd by default; usign takes the same arguments.
set -eu

cmd=${1:?usage: openwrt-sdk.sh name|key|fetch <target> [dest]}
target=${2:?usage: openwrt-sdk.sh name|key|fetch <target> [dest]}
dest=${3:-build/sdk}

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)

# x86/64 -> x86-64, armsr/armv8 -> armsr-armv8: the target path is the filename
# segment the SDK tarball is named by.
segment=$(printf '%s' "$target" | tr / -)

base=https://downloads.openwrt.org/snapshots/targets/$target
sums=$(mktemp)
"$root/tools/fetch-resume.sh" "$base/sha256sums" "$sums"
line=$(grep -m1 "openwrt-sdk-${segment}_gcc-.*Linux-x86_64\.tar\.zst" "$sums")

tarball=${line##* }
tarball=${tarball#\*}

if [ "$cmd" = name ]; then
	echo "$tarball"
	exit 0
fi
# A snapshot SDK keeps its filename across the daily rebuilds, so the name alone kept serving the
# SDK of the first run.
if [ "$cmd" = key ]; then
	echo "$tarball-$(printf '%s' "${line%% *}" | cut -c1-16)"
	exit 0
fi
if [ "$cmd" != fetch ]; then
	echo "unknown command: $cmd" >&2
	exit 2
fi

"$root/tools/fetch-resume.sh" "$base/sha256sums.sig" "$sums.sig"
"${SIGNIFY:-signify-openbsd}" -V -q -p "$root/build/openwrt-snapshot-usign.pub" -x "$sums.sig" -m "$sums"

mkdir -p "$dest"
"$root/tools/fetch-resume.sh" "$base/$tarball" "/tmp/$tarball"
printf '%s\n' "$line" > /tmp/openwrt-sdk-sums.one
( cd /tmp && sha256sum -c openwrt-sdk-sums.one )
tar --use-compress-program=unzstd -xf "/tmp/$tarball" -C "$dest" --strip-components=1
rm -f "/tmp/$tarball"
