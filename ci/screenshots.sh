#!/bin/bash
# Zrzuty ekranu aplikacji w trybie demo (jasny i ciemny). Użycie: screenshots.sh <ścieżka .app> <bundle id> <katalog>
#
# Aplikacja jest uruchamiana raz na motyw; kolejne ekrany przełącza powiadomienie Darwin
# `<bundle id>.demo.<ekran>` (patrz App/Demo/DemoDirector.swift). Aplikacja potwierdza przełączenie plikiem
# `Library/Caches/demo-screen.txt`; gdy potwierdzenia nie ma, skrypt wraca do uruchomienia z `-screen`.
#
# Zmienne środowiskowe:
#   SCREENS      lista ekranów (domyślnie wszystkie),
#   APPEARANCES  motywy, domyślnie "light dark",
#   APP_LANG     język aplikacji (`-lang de`), domyślnie język symulatora,
#   BRAND_LOGOS  0 = kafelki z literami zamiast znaków przewoźników (zrzuty do App Store),
#   FULL_SIZE    1 = bez pomniejszania (zrzuty do App Store muszą mieć pełną rozdzielczość),
#   DEVICE_NAME  nazwa symulatora, np. "iPhone 17 Pro Max" (zrzuty 6,9 cala do App Store).
set -uo pipefail
APP="$1"
BUNDLE_ID="$2"
SHOTS="$3"
mkdir -p "$SHOTS"

DEVICE=$(xcrun simctl list devices available -j | python3 -c '
import json, os, sys
data = json.load(sys.stdin)["devices"]
best = None
for runtime, devices in sorted(data.items(), reverse=True):
    if "iOS" not in runtime:
        continue
    for device in devices:
        name = device["name"]
        if not name.startswith("iPhone"):
            continue
        wanted = os.environ.get("DEVICE_NAME", "")
        if wanted and name != wanted:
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
xcrun simctl install "$DEVICE" "$APP" > "$SHOTS/../install.txt" 2>&1
echo "simctl install: $?" >> "$SHOTS/../install.txt"
cat "$SHOTS/../install.txt"
# Informacyjnie: czy system zarejestrował rozszerzenie z widżetem (build CI nie jest podpisany, więc może go pominąć).
xcrun simctl spawn "$DEVICE" pluginkit -m -p com.apple.widgetkit-extension 2>&1 | grep -i "$BUNDLE_ID" \
  > "$SHOTS/../widget-registered.txt" || echo "nie zarejestrowano" > "$SHOTS/../widget-registered.txt"

DATA=$(xcrun simctl get_app_container "$DEVICE" "$BUNDLE_ID" data 2>/dev/null || true)
MARKER=""
if [ -n "$DATA" ]; then
  MARKER="$DATA/Library/Caches/demo-screen.txt"
fi

SCREENS="${SCREENS:-list list-sent list-hidden list-grouped list-numbers list-finished list-allegro detail detail-sent detail-order detail-timeline detail-transit detail-map detail-actions code numbers number-edit login-sms settings settings-notifications settings-places settings-list settings-refresh settings-appearance settings-language settings-security settings-numbers settings-carplay settings-data settings-about widgets api-keys diagnostics add add-filled add-sent share share-qr share-incoming list-shared lock onboarding onboarding-try onboarding-number onboarding-carriers onboarding-notifications onboarding-security onboarding-done empty empty-numbers}"
SETTLE="${SETTLE:-2.5}"
APPEARANCES="${APPEARANCES:-light dark}"
EXTRA_ARGS=()
if [ -n "${APP_LANG:-}" ]; then
  EXTRA_ARGS+=(-lang "$APP_LANG")
fi
if [ -n "${BRAND_LOGOS:-}" ]; then
  EXTRA_ARGS+=(-brandLogos "$BRAND_LOGOS")
fi

launch_app() {
  xcrun simctl terminate "$DEVICE" "$BUNDLE_ID" 2>/dev/null || true
  [ -n "$MARKER" ] && rm -f "$MARKER"
  xcrun simctl launch "$DEVICE" "$BUNDLE_ID" -demo 1 -screen "$1" ${EXTRA_ARGS[@]+"${EXTRA_ARGS[@]}"} >/dev/null
}

# Czeka, aż aplikacja potwierdzi ekran $1; $2 = liczba prób co pół sekundy.
wait_marker() {
  [ -n "$MARKER" ] || return 1
  for _ in $(seq 1 "$2"); do
    if [ "$(cat "$MARKER" 2>/dev/null)" = "$1" ]; then
      return 0
    fi
    sleep 0.5
  done
  return 1
}

for appearance in $APPEARANCES; do
  xcrun simctl ui "$DEVICE" appearance "$appearance"
  running=0
  for screen in $SCREENS; do
    confirmed=0
    if [ "$running" = 1 ]; then
      rm -f "$MARKER"
      xcrun simctl spawn "$DEVICE" notifyutil -p "$BUNDLE_ID.demo.$screen" >/dev/null 2>&1 || true
      wait_marker "$screen" 16 && confirmed=1
    fi
    if [ "$confirmed" = 0 ]; then
      [ "$running" = 1 ] && echo "Brak potwierdzenia ekranu $screen — ponowne uruchomienie"
      launch_app "$screen"
      if wait_marker "$screen" 80; then
        running=1
      else
        running=0
        sleep 6
      fi
    fi
    sleep "$SETTLE"
    xcrun simctl io "$DEVICE" screenshot "$SHOTS/$screen-$appearance.png" >/dev/null 2>&1
    # Mniejsze pliki wystarczają do oceny układu; do App Store potrzebna jest pełna rozdzielczość.
    if [ "${FULL_SIZE:-0}" != 1 ]; then
      sips -Z 1300 "$SHOTS/$screen-$appearance.png" >/dev/null 2>&1 || true
    fi
  done
done
xcrun simctl terminate "$DEVICE" "$BUNDLE_ID" 2>/dev/null || true
xcrun simctl shutdown "$DEVICE" 2>/dev/null || true
ls -la "$SHOTS"
