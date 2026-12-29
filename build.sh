#!/bin/bash
set -euo pipefail

source_dir="$(cd "$(dirname "$0")" && pwd)"
output_dir="${1:-$source_dir/build}"
if [[ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" != "1" ]]; then
    echo "Pulse requires an Apple Silicon Mac (arm64); Intel Macs are not supported." >&2
    exit 1
fi
mkdir -p "$output_dir"
output_dir="$(cd "$output_dir" && pwd)"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/pulse-build.XXXXXXXX")"
destination="$output_dir/Пульс.app"
staged="$output_dir/.Пульс.app.new.$$"
trap 'rm -rf "$scratch" "$staged"' EXIT
app="$scratch/Пульс.app"

mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$source_dir/.build/module-cache"
cp "$source_dir/Info.plist" "$app/Contents/Info.plist"
/usr/bin/ditto "$source_dir/Resources" "$app/Contents/Resources"

compiler=(/usr/bin/xcrun swiftc -module-cache-path "$source_dir/.build/module-cache" -swift-version 6 -O)
"${compiler[@]}" -target arm64-apple-macos13.0 "$source_dir"/Sources/*.swift -o "$app/Contents/MacOS/Pulse"

"${compiler[@]}" "$source_dir/make-icon.swift" -o "$scratch/make-icon"
"$scratch/make-icon" "$app/Contents/Resources/AppIcon.icns"

/usr/bin/codesign --force --sign - "$app"
/usr/bin/codesign --verify --strict "$app"
# Install a fresh bundle: ditto would otherwise merge the new build into the
# previous app and leave stale resources behind.
/usr/bin/ditto "$app" "$staged"
rm -rf "$destination"
mv "$staged" "$destination"
/usr/bin/codesign --verify --strict "$destination"
