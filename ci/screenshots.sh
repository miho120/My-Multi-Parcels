#!/bin/bash
# Zrzuty ekranu aplikacji w trybie demo (jasny i ciemny). Użycie: screenshots.sh <ścieżka .app> <bundle id> <katalog>
set -uo pipefail
APP="$1"
BUNDLE_ID="$2"
SHOTS="$3"
mkdir -p "$SHOTS"

DEVICE=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
data = json.load(sys.stdin)["devices"]
best = None
for runtime, devices in sorted(data.items(), reverse=True):
    if "iOS" not in runtime:
        continue
    for device in devices:
        name = device["name"]
        if not name.startswith("iPhone"):
            continue
        score = (2 if "Pro" in name and "Max" not in name else 1, runtime)
        if best is None or score > best[0]:
            best = (score, device["udid"], name, runtime)
print(best[1] if best else "")
if best:
    sys.stderr.write("Symulator: %s (%s)\n" % (best[2], best[3]))
')
if [ -z "$DEVICE" ]; then
  echo "Brak dostępnego symulatora iPhone'a"
  exit 1
fi
xcrun simctl boot "$DEVICE" 2>/dev/null || true
xcrun simctl bootstatus "$DEVICE" -b >/dev/null
xcrun simctl status_bar "$DEVICE" override --time "9:41" --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true
xcrun simctl install "$DEVICE" "$APP"

SCREENS="${SCREENS:-list list-grouped detail detail-map numbers settings add}"
for appearance in light dark; do
  xcrun simctl ui "$DEVICE" appearance "$appearance"
  for screen in $SCREENS; do
    xcrun simctl terminate "$DEVICE" "$BUNDLE_ID" 2>/dev/null || true
    xcrun simctl launch "$DEVICE" "$BUNDLE_ID" -demo 1 -screen "$screen" >/dev/null
    sleep 6
    xcrun simctl io "$DEVICE" screenshot "$SHOTS/$screen-$appearance.png" >/dev/null 2>&1
    # Mniejsze pliki: szerokość 600 px wystarcza do oceny układu.
    sips -Z 1300 "$SHOTS/$screen-$appearance.png" >/dev/null 2>&1 || true
  done
done
xcrun simctl terminate "$DEVICE" "$BUNDLE_ID" 2>/dev/null || true
xcrun simctl shutdown "$DEVICE" 2>/dev/null || true
ls -la "$SHOTS"
