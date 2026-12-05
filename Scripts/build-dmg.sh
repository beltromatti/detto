#!/bin/bash
set -euo pipefail

app="${1:?Specify the path to Detto.app}"
destination="${2:?Specify the output DMG path}"
identity="${DETTO_SIGNING_IDENTITY:--}"
assembly="$(mktemp -d)"
trap 'rm -rf "$assembly"' EXIT

codesign --verify --strict --deep "$app"
mkdir -p "$assembly/volume" "$(dirname "$destination")"
ditto "$app" "$assembly/volume/Detto.app"
ln -s /Applications "$assembly/volume/Applications"
hdiutil create -quiet -fs HFS+ -volname Detto -srcfolder "$assembly/volume" \
    -format UDZO -imagekey zlib-level=5 "$assembly/Detto.dmg"
if [[ "$identity" != "-" ]]; then
    codesign --sign "$identity" --timestamp "$assembly/Detto.dmg"
    codesign --verify --strict "$assembly/Detto.dmg"
fi
if [[ -n "${DETTO_NOTARY_PROFILE:-}" ]]; then
    xcrun notarytool submit "$assembly/Detto.dmg" --keychain-profile "$DETTO_NOTARY_PROFILE" --wait
    xcrun stapler staple "$assembly/Detto.dmg"
    xcrun stapler validate "$assembly/Detto.dmg"
fi
hdiutil verify "$assembly/Detto.dmg"
mv "$assembly/Detto.dmg" "$destination"
