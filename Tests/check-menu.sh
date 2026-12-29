#!/bin/bash
set -eu
root="$(cd "$(dirname "$0")/.." && pwd)"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/pulse-menu-check.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
sources=()
for source in "$root"/Sources/*.swift; do
    if [[ "$source" != "$root/Sources/main.swift" ]]; then sources+=("$source"); fi
done
xcrun swiftc -swift-version 6 -module-cache-path "$scratch/modules" "${sources[@]}" \
    "$root/Tests/MenuClick/main.swift" -o "$scratch/MenuClick"
"$scratch/MenuClick"
