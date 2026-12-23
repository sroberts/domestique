#!/bin/sh
# Writes the Info.plist the app is built with: App/Info.plist plus
# WKAppBoundDomains, from DOMESTIQUE_HOST and
# OUTPOST_HOST (set in the gitignored Local.xcconfig), plus localhost on the
# simulator for `make run`. WKWebView runs the PWA's service worker, and so
# opens it offline, only on these hosts. With none set the key is left out
# and the web view works as before, online only.
set -eu

plist="${DERIVED_FILE_DIR}/Info.plist"
buddy=/usr/libexec/PlistBuddy
mkdir -p "${DERIVED_FILE_DIR}"
cp "${SRCROOT}/App/Info.plist" "$plist.tmp"

hosts=""
for h in "${DOMESTIQUE_HOST:-}" "${OUTPOST_HOST:-}"; do
    h=$(printf '%s' "$h" | tr '[:upper:]' '[:lower:]')
    case "$h" in
        "") continue ;;
        *://* | */* | *:*)
            echo "error: app-bound hosts are bare host names, like domestique.example.ts.net, not '$h'" >&2
            exit 1 ;;
    esac
    hosts="$hosts $h"
done
if [ "${PLATFORM_NAME:-}" = iphonesimulator ]; then
    hosts="$hosts localhost"
fi

if [ -n "$hosts" ]; then
    "$buddy" -c "Add :WKAppBoundDomains array" "$plist.tmp"
    i=0
    for h in $hosts; do
        "$buddy" -c "Add :WKAppBoundDomains:$i string $h" "$plist.tmp"
        i=$((i + 1))
    done
    echo "WKAppBoundDomains:$hosts"
fi
# Replace only when changed, so an unchanged plist doesn't rebuild the app.
if cmp -s "$plist.tmp" "$plist"; then rm "$plist.tmp"; else mv "$plist.tmp" "$plist"; fi
