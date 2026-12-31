#!/bin/sh
# fetch-resume.sh - download a file from a server that cuts long transfers.
#
# Usage: tools/fetch-resume.sh <url> <file> [curl option...]
#
# curl's own --retry starts the file over even with -C -, so each attempt is a new curl that
# resumes from the partial file. A partial file left by an earlier run would be resumed too, so it
# goes first. A fixed count of attempts ran out 38 MB short of a 300 MB snapshot SDK, so only
# attempts that add nothing count against the limit.
set -eu

url=${1:?usage: fetch-resume.sh <url> <file> [curl option...]}
file=${2:?usage: fetch-resume.sh <url> <file> [curl option...]}
shift 2

rm -f "$file"
got=0
stalled=0
# The CDN cuts HTTP/2 streams (curl 92), so this asks for HTTP/1.1.
until curl -fsSL --http1.1 "$@" -C - -o "$file" "$url"; do
	now=$(wc -c 2>/dev/null < "$file" || echo 0)
	if [ "$now" -gt "$got" ]; then stalled=0; else stalled=$((stalled + 1)); fi
	got=$now
	[ $stalled -lt 5 ] || exit 1
	sleep "${FETCH_RETRY_DELAY:-5}"
done
