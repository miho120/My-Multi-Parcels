#!/bin/bash
# Zrzuty ekranu aplikacji w trybie demo (jasny i ciemny). Użycie: screenshots.sh <ścieżka .app> <bundle id> <katalog>
#
# Aplikacja jest uruchamiana raz na motyw; kolejne ekrany przełącza powiadomienie Darwin
# `<bundle id>.demo.<ekran>` (patrz ios/App/Demo/DemoDirector.swift). Aplikacja potwierdza przełączenie plikiem
# `Library/Caches/demo-screen.txt`; gdy potwierdzenia nie ma, skrypt wraca do uruchomienia z `-screen`.
#
# Zmienne środowiskowe:
#   SCREENS      lista ekranów (domyślnie wszystkie),
#   APPEARANCES  motywy, domyślnie "light dark",
#   AX_SCREENSHOTS 1 = Dynamic Type AX3 oraz dostępne ustawienia kontrastu i ruchu w simctl,
#   APP_LANG     język aplikacji (`-lang de`), domyślnie język symulatora,
#   BRAND_LOGOS  0 = kafelki z literami zamiast znaków przewoźników (zrzuty do App Store),
#   FULL_SIZE    1 = bez pomniejszania (zrzuty do App Store muszą mieć pełną rozdzielczość),
#   DEVICE_NAME  nazwa symulatora, np. "iPhone 17 Pro Max" (zrzuty 6,9 cala do App Store),
#   DEVICE_MATCH fragment nazwy symulatora, np. "iPad Pro 13" albo "Duo" (wybiera najnowszy pasujący;
#                gdy żadnego nie ma, tworzy go z pasującego typu urządzenia),
#   ORIENTATION  landscape = aplikacja sama obraca się do poziomu (`-orientation landscape`),
#   KEEP_BOOTED  1 = nie wyłączaj symulatora po zrzutach (następne wywołanie użyje go bez ponownego rozruchu),
#   BOOT_TIMEOUT limit czasu rozruchu symulatora w sekundach (domyślnie 420; pierwszy rozruch iPhone'a Duo
#                trwa na maszynie CI około 3,5 minuty).
set -uo pipefail
APP="$1"
BUNDLE_ID="$2"
SHOTS="$3"

step() {
  echo "[$(date +%H:%M:%S)] $*"
}

# Polecenie z limitem czasu (macOS nie ma `timeout`); po przekroczeniu kończy się błędem.
limited() {
  local seconds="$1"
  shift
  perl -e 'alarm shift; exec @ARGV' "$seconds" "$@"
}

pick_device() {
  xcrun simctl list devices available -j | python3 -c '
import json, os, sys
data = json.load(sys.stdin)["devices"]
wanted = os.environ.get("DEVICE_NAME", "")
match = os.environ.get("DEVICE_MATCH", "").lower()
best = None
for runtime, devices in sorted(data.items(), reverse=True):
    if "iOS" not in runtime:
        continue
    for device in devices:
        name = device["name"]
        if match:
            if match not in name.lower():
                continue
            score = (1, runtime, name)
        else:
            # Domyślnie zwykły iPhone; składany i tablety tylko na wyraźne życzenie.
            if not name.startswith("iPhone") or "Duo" in name:
                continue
            if wanted and name != wanted:
                continue
            score = (2 if "Pro" in name and "Max" not in name else 1, runtime, "")
        if best is None or score > best[0]:
            best = (score, device["udid"], name, runtime)
print(best[1] if best else "")
if best:
    sys.stderr.write("Symulator: %s (%s)\n" % (best[2], best[3]))
'
}

# Obraz runnera nie musi mieć gotowego symulatora każdego typu — wtedy tworzymy go z typu urządzenia.
create_device() {
  local type runtime
  type=$(xcrun simctl list devicetypes -j | python3 -c '
import json, os, sys
match = os.environ.get("DEVICE_MATCH", "").lower()
types = [t for t in json.load(sys.stdin)["devicetypes"] if match in t["name"].lower()]
newest = max(types, key=lambda t: t["name"]) if types else None
print(newest["identifier"] if newest else "")
')
  runtime=$(xcrun simctl list runtimes -j | python3 -c '
import json, sys
runtimes = [r for r in json.load(sys.stdin)["runtimes"] if r.get("isAvailable") and r.get("platform", "iOS") == "iOS"]
newest = max(runtimes, key=lambda r: [int(x) for x in r.get("version", "0").split(".") if x.isdigit()]) if runtimes else None
print(newest["identifier"] if newest else "")
')
  if [ -n "$type" ] && [ -n "$runtime" ]; then
    echo "Tworzę symulator: $type ($runtime)" >&2
    xcrun simctl create "CI ${DEVICE_MATCH}" "$type" "$runtime" >&2 || true
  fi
}

DEVICE=$(pick_device)
if [ -z "$DEVICE" ] && [ -n "${DEVICE_MATCH:-}" ]; then
  create_device
  DEVICE=$(pick_device)
fi
if [ -z "$DEVICE" ]; then
  echo "Brak dostępnego symulatora (${DEVICE_MATCH:-iPhone})"
  exit 1
fi
mkdir -p "$SHOTS"
step "rozruch symulatora"
xcrun simctl boot "$DEVICE" 2>/dev/null || true
if ! limited "${BOOT_TIMEOUT:-420}" xcrun simctl bootstatus "$DEVICE" -b > "$SHOTS/boot.txt" 2>&1; then
  tail -n 5 "$SHOTS/boot.txt"
  echo "Symulator nie wystartował w ${BOOT_TIMEOUT:-420} s"
  xcrun simctl shutdown "$DEVICE" 2>/dev/null || true
  exit 1
fi
step "symulator gotowy"

# Nadpisanie paska stanu potrafi zawisnąć na świeżo uruchomionym symulatorze (iPhone Duo) — to tylko kosmetyka
# zrzutu (godzina 9:41), więc nie czekamy na nie długo.
limited 25 xcrun simctl status_bar "$DEVICE" override --time "9:41" --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true
limited 240 xcrun simctl install "$DEVICE" "$APP" > "$SHOTS/../install.txt" 2>&1
INSTALL_STATUS=$?
echo "simctl install: $INSTALL_STATUS" >> "$SHOTS/../install.txt"
cat "$SHOTS/../install.txt"
if [ "$INSTALL_STATUS" -ne 0 ]; then
  echo "Nie udało się zainstalować aplikacji w symulatorze"
  exit 1
fi
step "aplikacja zainstalowana"
# Ustawienia dotyczą wyłącznie wybranego symulatora. Nie każdy Xcode obsługuje
# reduce_motion. Czytamy stan przed zmianą i po niej, żeby raport opisywał rzeczywisty zrzut.
ax_restore=""
restore_accessibility() {
  local pair
  for pair in $ax_restore; do
    limited 45 xcrun simctl ui "$DEVICE" "${pair%%=*}" "${pair#*=}" \
      || echo "::warning::Nie udało się przywrócić ${pair%%=*}"
  done
  ax_restore=""
}

set_accessibility() {
  local option="$1" desired="$2" before after
  if ! before=$(limited 45 xcrun simctl ui "$DEVICE" "$option" 2>/dev/null); then
    # Usługa UI bywa niedostępna jeszcze przez chwilę po uruchomieniu symulatora.
    if [ "$option" = reduce_motion ]; then
      before=unsupported
    else
      before=$(limited 60 xcrun simctl ui "$DEVICE" "$option") || return 1
    fi
  fi
  case "$before" in
    ""|unknown|unsupported)
      echo "$option: $before"
      [ "$option" != content_size ]
      return
      ;;
  esac
  if [ "$before" != "$desired" ]; then
    ax_restore="$ax_restore $option=$before"
    limited 45 xcrun simctl ui "$DEVICE" "$option" "$desired" || return 1
  fi
  after=$(limited 45 xcrun simctl ui "$DEVICE" "$option") || return 1
  echo "$option: $before -> $after (oczekiwano $desired)"
  [ "$after" = "$desired" ]
}

if [ "${AX_SCREENSHOTS:-0}" = 1 ]; then
  trap restore_accessibility EXIT
  if ! {
    set_accessibility content_size accessibility-extra-large &&
    set_accessibility increase_contrast enabled &&
    set_accessibility reduce_motion enabled
  } > "$SHOTS/accessibility.txt" 2>&1; then
    cat "$SHOTS/accessibility.txt"
    echo "::error::Nie udało się potwierdzić ustawień dostępności symulatora"
    exit 1
  fi
  if grep -q '^reduce_motion: unsupported' "$SHOTS/accessibility.txt"; then
    echo "Ogranicz animacje: ustawienie aplikacji w trybie demo" >> "$SHOTS/accessibility.txt"
  fi
  cat "$SHOTS/accessibility.txt"
fi

# Informacyjnie: czy system zarejestrował rozszerzenie z widżetem (build CI nie jest podpisany, więc może go pominąć).
xcrun simctl spawn "$DEVICE" pluginkit -m -p com.apple.widgetkit-extension 2>&1 | grep -i "$BUNDLE_ID" \
  > "$SHOTS/../widget-registered.txt" || echo "nie zarejestrowano" > "$SHOTS/../widget-registered.txt"

# Wyjścia obrazu symulatora. Składany telefon ma dwa wbudowane ekrany (zewnętrzny i wewnętrzny): zrzut domyślny
# pokazuje jeden z nich, dlatego przy kilku ekranach wbudowanych zapisujemy każdy osobno (plik z dopiskiem -dN).
xcrun simctl io "$DEVICE" enumerate > "$SHOTS/io.txt" 2>&1 || true
DISPLAYS=$(python3 -c '
import re, sys
text = open(sys.argv[1], encoding="utf-8", errors="replace").read()
found = []
for block in re.split(r"\n\s*\(\d+\) ", text):
    number = re.search(r"Screen ID: (\d+)", block)
    if number and "Screen Type: Integrated" in block:
        found.append(number.group(1))
print(" ".join(found) if len(found) > 1 else "")
' "$SHOTS/io.txt" 2>/dev/null || true)
[ -n "$DISPLAYS" ] && echo "Ekrany wbudowane: $DISPLAYS"

DATA=$(xcrun simctl get_app_container "$DEVICE" "$BUNDLE_ID" data 2>/dev/null || true)
MARKER=""
if [ -n "$DATA" ]; then
  MARKER="$DATA/Library/Caches/demo-screen.txt"
fi

SCREENS="${SCREENS:-list list-sent list-hidden list-grouped list-numbers list-finished list-allegro detail detail-sent detail-order detail-timeline detail-transit detail-map detail-actions code numbers number-edit login-sms settings settings-notifications settings-places settings-home settings-list settings-refresh settings-appearance settings-language settings-security settings-numbers settings-carplay settings-data settings-about widgets api-keys diagnostics add add-filled add-sent share share-qr share-incoming list-shared lock onboarding onboarding-try onboarding-number onboarding-carriers onboarding-notifications onboarding-places onboarding-done empty empty-numbers}"
SETTLE="${SETTLE:-2.5}"
APPEARANCES="${APPEARANCES:-light dark}"
EXTRA_ARGS=()
if [ "${AX_SCREENSHOTS:-0}" = 1 ] && grep -q '^reduce_motion: unsupported' "$SHOTS/accessibility.txt"; then
  EXTRA_ARGS+=(-demoReduceMotion)
fi
# Ekran do oceny polskiej oferty powinien otworzyć się jako pierwszy (argument -screen).
if [ "${SCREENS%% *}" = paywall ]; then
  APP_LANG="${APP_LANG:-pl}"
fi
if [ -n "${APP_LANG:-}" ]; then
  EXTRA_ARGS+=(-lang "$APP_LANG")
fi
if [ -n "${ORIENTATION:-}" ]; then
  EXTRA_ARGS+=(-orientation "$ORIENTATION")
fi
if [ -n "${BRAND_LOGOS:-}" ]; then
  EXTRA_ARGS+=(-brandLogos "$BRAND_LOGOS")
fi

launch_app() {
  xcrun simctl terminate "$DEVICE" "$BUNDLE_ID" 2>/dev/null || true
  [ -n "$MARKER" ] && rm -f "$MARKER"
  limited 60 xcrun simctl launch "$DEVICE" "$BUNDLE_ID" -demo 1 -screen "$1" ${EXTRA_ARGS[@]+"${EXTRA_ARGS[@]}"} >/dev/null
}

# Zapisuje zrzut ekranu $1 (nazwa pliku bez rozszerzenia); przy kilku ekranach wbudowanych każdy osobno.
capture() {
  local file
  xcrun simctl io "$DEVICE" screenshot "$SHOTS/$1.png" >/dev/null 2>&1
  for display in $DISPLAYS; do
    xcrun simctl io "$DEVICE" screenshot --display="$display" "$SHOTS/$1-d$display.png" >/dev/null 2>&1
  done
  # Mniejsze pliki wystarczają do oceny układu; do App Store potrzebna jest pełna rozdzielczość.
  if [ "${FULL_SIZE:-0}" != 1 ] && [ "$screen" != paywall ]; then
    for file in "$SHOTS/$1.png" "$SHOTS/$1"-d*.png; do
      [ -f "$file" ] && sips -Z 1300 "$file" >/dev/null 2>&1
    done
  fi
  return 0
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
    capture "$screen-$appearance"
    if [ "${AX_SCREENSHOTS:-0}" = 1 ] && { [ "$running" != 1 ] || [ ! -s "$SHOTS/$screen-$appearance.png" ]; }; then
      echo "::error::Brak potwierdzenia ekranu lub pliku $screen-$appearance.png"
      exit 1
    fi
    # Przy tym ekranie aplikacja robi próbę ekranu samochodu; wynik ocenia ci/ios/ios.sh.
    if [ "$screen" = "settings-carplay" ] && [ -n "$DATA" ] && [ ! -f "$SHOTS/../carplay-check.txt" ]; then
      cp "$DATA/Library/Caches/carplay-check.txt" "$SHOTS/../carplay-check.txt" 2>/dev/null \
        || echo "BRAK WYNIKU" > "$SHOTS/../carplay-check.txt"
    fi
  done
done
step "zrzuty gotowe"
xcrun simctl terminate "$DEVICE" "$BUNDLE_ID" 2>/dev/null || true
if [ "${AX_SCREENSHOTS:-0}" = 1 ]; then
  restore_accessibility
  trap - EXIT
fi
if [ "${KEEP_BOOTED:-0}" != 1 ]; then
  xcrun simctl shutdown "$DEVICE" 2>/dev/null || true
fi
ls -la "$SHOTS"
