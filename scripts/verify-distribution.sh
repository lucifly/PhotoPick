#!/bin/bash
# Run against the actual app extracted from a distribution archive.
set -euo pipefail
app=${1:?Pass the extracted app bundle}
[[ $# == 1 && -d "$app" ]] || exit 2
codesign --verify --deep --strict --verbose=2 "$app"
signature="$(codesign -dvvv "$app" 2>&1)"
for field in '^Authority=Developer ID Application:' '^TeamIdentifier=[A-Z0-9]{10}$' '^Timestamp=' 'flags=.*runtime'; do
    if ! grep -Eq "$field" <<< "$signature"; then
        echo "Release signature missing $field" >&2
        exit 1
    fi
done
xcrun stapler validate "$app"
syspolicy_check distribution "$app"
spctl --assess --type execute --verbose=2 "$app"
echo "Distribution checks passed."
