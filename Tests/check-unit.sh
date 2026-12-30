#!/bin/bash
set -eu
root="$(cd "$(dirname "$0")/.." && pwd)"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/pulse-unit-check.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
sources=()
for source in "$root"/Sources/*.swift; do
    case "$(basename "$source")" in
        main.swift|Interface.swift|DashboardMenu.swift|MenuBarDisplay.swift|SettingsView.swift) ;;
        *) sources+=("$source") ;;
    esac
done
xcrun swiftc -swift-version 6 -module-cache-path "$scratch/modules" "${sources[@]}" \
    "$root/Tests/UnitTests/main.swift" -o "$scratch/UnitTests"
"$scratch/UnitTests"

python3 - "$root" <<'PY'
import glob
import os
import re
import sys

root = sys.argv[1]
text = ""
for pattern in ("Sources/*.swift", "Tests/**/*.swift"):
    for path in glob.glob(os.path.join(root, pattern), recursive=True):
        text += open(path, encoding="utf-8").read() + "\n"
used = set(re.findall(r'L10n\.(?:text|format)\("((?:[^"\\]|\\.)*)"', text))

def load(path):
    values = {}
    line_pattern = re.compile(r'^"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;$')
    for raw in open(path, encoding="utf-8"):
        match = line_pattern.match(raw.strip())
        if match:
            values[match.group(1)] = match.group(2)
    return values

languages = {code: load(os.path.join(root, "Resources", f"{code}.lproj", "Localizable.strings"))
             for code in ("en", "ru")}
failed = False
if set(languages["en"]) != set(languages["ru"]):
    print("FAIL: en and ru localization keys differ")
    failed = True
for code, values in languages.items():
    missing = sorted(used - set(values))
    unused = sorted(set(values) - used)
    if missing or unused:
        print(f"FAIL: {code} missing={missing} unused={unused}")
        failed = True
if failed:
    sys.exit(1)
print("PASS: en and ru localization keys match and cover every used string")
PY
