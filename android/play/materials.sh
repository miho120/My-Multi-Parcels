#!/usr/bin/env bash
# Package the Android captures from this build. Never use Apple device mockups.
set -euo pipefail
if [ "$#" -ne 2 ]; then
  echo "Usage: $0 RAW_CAPTURE_DIR OUTPUT_DIR" >&2
  exit 2
fi
root="$(cd "$(dirname "$0")/../.." && pwd)"
src="$1"
out="$2"
if [ "$src" = "$out" ]; then
  echo "Use a separate output directory" >&2
  exit 2
fi
if command -v magick >/dev/null; then
  convert_cmd=magick
else
  convert_cmd=convert
fi

mkdir -p "$out"
# Original, unmasked app mark and language-neutral map. Play applies its own corner mask.
"$convert_cmd" "$root/App/Resources/Assets.xcassets/AppIcon.appiconset/icon-1024.png" \
  -resize 512x512 -strip "PNG32:$out/icon.png"
"$convert_cmd" "$root/AppStore/product/header.png" \
  -resize '1024x500^' -gravity center -extent 1024x500 -strip "PNG24:$out/featureGraphic.png"
cp -R "$root/android/play/listings" "$out/"
cp "$root/android/play/data-safety-draft.csv" "$root/android/play/DECLARATIONS.md" "$out/"
for language in pl-PL en-US; do
  for device in phone tablet7 tablet10; do
    set_dir="$language/$device"
    mkdir -p "$out/$set_dir"
    for shot in 01-list 02-detail 03-accounts 04-settings; do
      # Preserve native resolution and layout. Opaque RGB is required by Google Play.
      "$convert_cmd" "$src/$set_dir/$shot.png" -background white -alpha remove -strip \
        "PNG24:$out/$set_dir/$shot.png"
    done
  done
done
python3 "$root/android/play/play.py" check --assets "$out"
