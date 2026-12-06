#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
destination="${1:?Specify the output directory}"
models="${2:-$root/local/models}"
build_options=(--package-path "$root" --cache-path "$root/.build/cache" -c release)
identity="${DETTO_SIGNING_IDENTITY:--}"
assembly="$(mktemp -d)"
trap 'rm -rf "$assembly"' EXIT

if [[ $# -lt 2 && ! -d "$models/parakeet-ultra-coreml" && -d "$root/.build/models/parakeet-ultra-coreml" ]]; then
    models="$root/.build/models"
fi
if [[ ! -f "$models/parakeet-ultra-coreml/Encoder.mlmodelc/weights/weight.bin" ]]; then
    python3 "$root/Scripts/fetch-model.py" "$models"
fi
python3 "$root/Scripts/check-localizations.py"
swift build "${build_options[@]}"
binary="$(swift build "${build_options[@]}" --show-bin-path)/Detto"
app="$assembly/Detto.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources/Models" "$assembly/Detto.iconset" "$destination"
cp "$root/Scripts/Info.plist" "$app/Contents"
for locale in "$root"/Resources/*.lproj; do
    ditto "$locale" "$app/Contents/Resources/$(basename "$locale")"
done
install -m 755 "$binary" "$app/Contents/MacOS/Detto"
swift "$root/Scripts/icon.swift" "$assembly/Detto.iconset"
iconutil -c icns "$assembly/Detto.iconset" -o "$app/Contents/Resources/Detto.icns"
ditto "$models/parakeet-ultra-coreml" "$app/Contents/Resources/Models/parakeet-ultra-coreml"
cp "$root/THIRD-PARTY-NOTICES.md" "$app/Contents/Resources/"
cp "$root/FLUIDAUDIO-LICENSE" "$app/Contents/Resources/"
if [[ "$identity" == "-" ]]; then
    codesign --force --sign - --options runtime --entitlements "$root/Scripts/Entitlements.plist" "$app"
else
    codesign --force --sign "$identity" --timestamp --options runtime --entitlements "$root/Scripts/Entitlements.plist" "$app"
fi
codesign --verify --strict --deep "$app"
ditto "$app" "$destination/Detto.app"
