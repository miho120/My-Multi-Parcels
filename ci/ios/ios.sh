#!/bin/bash
# Budowanie aplikacji na runnerze macOS. Użycie: ci/ios/ios.sh build | shots | device
#   build  — build symulatora (Debug) i testy pakietu,
#   shots  — to samo plus zrzuty ekranu w trybie demo,
#   device — build Release na urządzenie, bez podpisu: dokładnie to, co archiwizuje wysyłka do TestFlight
#            (ci/ios/testflight.sh), tylko bez konta Apple — wyłapuje błędy kompilacji, zanim ruszy wysyłka.
# Wyniki (lista błędów, końcówka logu, zrzuty ekranu) trafiają do build/ci/ — publikuje je ci/ios/publish.sh.
set -uo pipefail
MODE="${1:-build}"
cd "$(dirname "$0")/../.."
OUT="$PWD/build/ci"
DERIVED="$PWD/build/dd"
BUNDLE_ID="com.miho120.MyMultiParcels"
mkdir -p "$OUT"

for candidate in /Applications/Xcode_27.2.app /Applications/Xcode_27.1.app /Applications/Xcode_27.0.app; do
  if [ -d "$candidate" ]; then
    sudo xcode-select -s "$candidate"
    break
  fi
done
{
  echo "mode: $MODE"
  echo "sha: ${GITHUB_SHA:-local}"
  sw_vers 2>/dev/null
  xcodebuild -version
  swift --version 2>&1 | head -2
} | tee "$OUT/environment.txt"

echo "::group::Projekt"
python3 tools/validate_pbxproj.py | tee "$OUT/project.txt"
xcodebuild -list -project ios/MyMultiParcels.xcodeproj 2>&1 | tee -a "$OUT/project.txt"
LIST_STATUS=${PIPESTATUS[0]}
echo "::endgroup::"
if [ "$LIST_STATUS" -ne 0 ]; then
  echo "::error::Xcode nie potrafi otworzyć projektu (xcodebuild -list)"
  echo "xcodebuild -list failed" > "$OUT/errors.txt"
  exit 1
fi

if [ "$MODE" = "device" ]; then
  CONFIGURATION=Release
  DESTINATION='generic/platform=iOS'
  PRODUCTS="$DERIVED/Build/Products/Release-iphoneos"
  ARCH_SETTINGS=""
else
  CONFIGURATION=Debug
  DESTINATION='generic/platform=iOS Simulator'
  PRODUCTS="$DERIVED/Build/Products/Debug-iphonesimulator"
  ARCH_SETTINGS="ARCHS=arm64 ONLY_ACTIVE_ARCH=NO"
fi

# Fragment nazwy symulatora dla celu zrzutów (pusty = zwykły iPhone); "?" dla nieznanego celu i końca listy.
shot_device() {
  case "$1" in
    iphone*) echo "" ;;
    max*) echo "Pro Max" ;;
    ipad*) echo "iPad Pro 13" ;;
    duo*) echo "Duo" ;;
    *) echo "?" ;;
  esac
}

# Polecenie z limitem czasu (macOS nie ma `timeout`); po przekroczeniu kończy się błędem.
limited() {
  local seconds="$1"
  shift
  perl -e 'alarm shift; exec @ARGV' "$seconds" "$@"
}

echo "::group::Build ($CONFIGURATION, $DESTINATION)"
# shellcheck disable=SC2086 — ARCH_SETTINGS to celowo kilka osobnych argumentów albo nic
xcodebuild build \
  -project ios/MyMultiParcels.xcodeproj \
  -scheme MyMultiParcels \
  -configuration "$CONFIGURATION" \
  -destination "$DESTINATION" \
  -derivedDataPath "$DERIVED" \
  -skipPackagePluginValidation -skipMacroValidation \
  $ARCH_SETTINGS \
  CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO \
  OTHER_SWIFT_FLAGS='$(inherited) -continue-building-after-errors' \
  > "$OUT/build.log" 2>&1
BUILD_STATUS=$?
echo "::endgroup::"
tail -n 400 "$OUT/build.log" > "$OUT/build-tail.log"
python3 ci/ios/annotate.py "$OUT/build.log" "$OUT" || true
rm -f "$OUT/build.log"
if [ "$BUILD_STATUS" -ne 0 ]; then
  echo "::error::Build aplikacji nie powiódł się — szczegóły w errors.txt"
  exit 1
fi
echo "Build OK"

# Widżet: rozszerzenie musi leżeć w aplikacji i mieć identyfikator zaczynający się od identyfikatora aplikacji.
APPEX="$PRODUCTS/MyMultiParcels.app/PlugIns/MyMultiParcelsWidget.appex"
{
  if [ -d "$APPEX" ]; then
    echo "appex: OK"
    plutil -p "$APPEX/Info.plist" | grep -E "CFBundleIdentifier|CFBundleDisplayName|CFBundleShortVersionString|CFBundleVersion|AppGroupIdentifier|NSExtensionPointIdentifier|MinimumOSVersion"
    echo "app:"
    plutil -p "$PRODUCTS/MyMultiParcels.app/Info.plist" | grep -E "CFBundleIdentifier|CFBundleShortVersionString|CFBundleVersion|AppGroupIdentifier"
    ls "$APPEX"
  else
    echo "appex: BRAK ($APPEX)"
  fi
} > "$OUT/widget.txt" 2>&1
cat "$OUT/widget.txt"
if [ ! -d "$APPEX" ]; then
  echo "::error::Rozszerzenie z widżetem nie zostało osadzone w aplikacji"
  echo "Brak MyMultiParcelsWidget.appex w PlugIns" >> "$OUT/errors.txt"
  exit 1
fi

# Scena CarPlay musi być w manifeście scen zbudowanej aplikacji: stamtąd system bierze klasę sceny i delegata,
# a bez wpisu zamyka aplikację przy otwarciu na ekranie samochodu.
python3 tools/check_scene_manifest.py "$PRODUCTS/MyMultiParcels.app/Info.plist" > "$OUT/scene-manifest.txt" 2>&1
MANIFEST_STATUS=$?
plutil -extract UIApplicationSceneManifest xml1 -o - "$PRODUCTS/MyMultiParcels.app/Info.plist" \
  >> "$OUT/scene-manifest.txt" 2>&1 || true
cat "$OUT/scene-manifest.txt"
if [ "$MANIFEST_STATUS" -ne 0 ]; then
  echo "::error::Zbudowana aplikacja nie deklaruje sceny CarPlay w manifeście scen (scene-manifest.txt)"
  echo "Manifest scen bez sceny CarPlay — szczegóły w scene-manifest.txt" >> "$OUT/errors.txt"
  exit 1
fi

if [ "$MODE" = "device" ]; then
  # Build na urządzenie sprawdza tylko kompilację wydania; testy i zrzuty robią pozostałe tryby.
  exit 0
fi

# Testy pakietu przechodzą na Linuksie przy każdym pushu; na macOS powtarza je tryb build. Tryb shots je pomija,
# bo każda minuta runnera macOS liczy się dziesięciokrotnie, a zrzuty z kilku symulatorów trwają długo.
if [ "$MODE" != "shots" ]; then
  echo "::group::Testy pakietu na macOS"
  if swift test --package-path shared/ParcelKit > "$OUT/package-tests.log" 2>&1; then
    tail -n 3 "$OUT/package-tests.log"
  else
    tail -n 60 "$OUT/package-tests.log"
    echo "::warning::Testy pakietu na macOS nie przeszły (szczegóły w package-tests.log)"
  fi
  echo "::endgroup::"
fi

if [ "$MODE" = "shots" ] && [[ " ${SCREENS:-} " == *" backup-"* ]]; then
  # The Apple crypto and KVS tests are only compiled on an Apple SDK.
  if ! swift test --package-path shared/ParcelKit --filter SessionBackupTests > "$OUT/backup-tests.log" 2>&1 ||
     ! grep -Fq 'accountCloudDocumentRequiresDecryptionAndKeepsThePreviousCopyOnFailure() passed' "$OUT/backup-tests.log"; then
    tail -n 40 "$OUT/backup-tests.log"
    echo "::error::Test zaszyfrowanej kopii iCloud nie przeszedł"
    exit 1
  fi
  tail -n 12 "$OUT/backup-tests.log"
fi

if [ "$MODE" = "shots" ]; then
  # Spis symulatorów i poleceń — przy nowych urządzeniach (składany iPhone) nazwy trzeba po prostu zobaczyć.
  {
    xcrun simctl list devicetypes | grep -E "iPhone|iPad"
    echo "--- urządzenia"
    xcrun simctl list devices available
    echo "--- simctl"
    xcrun simctl help 2>&1
    echo "--- simctl io"
    xcrun simctl io 2>&1
    echo "--- simctl ui"
    xcrun simctl ui 2>&1
  } > "$OUT/simulators.txt" 2>&1 || true
  # Cele zrzutów: iphone (domyślnie), max (iPhone Pro Max — w poziomie ma szeroki układ, ten sam co iPad
  # i otwarty iPhone Duo), ipad, duo oraz te same z dopiskiem -landscape. Cele tego samego urządzenia warto
  # podawać obok siebie — symulator startuje wtedy raz.
  #
  # Runner macOS liczy minuty dziesięciokrotnie, a symulatory iPada i Duo potrafią startować bardzo długo
  # (Duo: ok. 3,5 min pierwszego rozruchu i ponad minuta instalacji). Dlatego czas jest pilnowany dwa razy: każdy
  # cel ma limit TARGET_LIMIT sekund, a cały skrypt kończy zrzuty przed SHOTS_DEADLINE sekund od startu —
  # wyniki zdążą się wtedy opublikować przed limitem zadania (20 min lub 38 min dla zrzutów dostępności).
  TARGETS="${SHOT_TARGETS:-iphone}"
  shots_failed=0
  set -- $TARGETS
  while [ "$#" -gt 0 ]; do
    target="$1"
    shift
    if [ "$(shot_device "$target")" = "?" ]; then
      echo "::warning::Nieznany cel zrzutów: $target"
      shots_failed=1
      continue
    fi
    limit=$(( ${SHOTS_DEADLINE:-1020} - SECONDS ))
    if [ "$limit" -lt 120 ]; then
      echo "::warning::Brak czasu na zrzuty ekranu ($target)"
      shots_failed=1
      continue
    fi
    [ "$limit" -gt "${TARGET_LIMIT:-840}" ] && limit="${TARGET_LIMIT:-840}"
    case "$target" in
      *-landscape) orientation="landscape" ;;
      *) orientation="" ;;
    esac
    directory="$OUT/shots"
    [ "$target" = "iphone" ] || directory="$OUT/shots-$target"
    keep=0
    [ "$(shot_device "${1:-}")" = "$(shot_device "$target")" ] && keep=1
    echo "::group::Zrzuty ekranu ($target)"
    limited "$limit" env DEVICE_MATCH="$(shot_device "$target")" ORIENTATION="$orientation" KEEP_BOOTED="$keep" \
      bash ci/ios/screenshots.sh "$PRODUCTS/MyMultiParcels.app" "$BUNDLE_ID" "$directory"
    if [ "$?" -ne 0 ]; then
      echo "::warning::Nie udało się zrobić zrzutów ekranu ($target)"
      shots_failed=1
      # Przerwany skrypt mógł zostawić uruchomiony symulator, który spowalnia resztę zadania.
      xcrun simctl shutdown all >/dev/null 2>&1 || true
    fi
    echo "::endgroup::"
  done
  if [ "${AX_SCREENSHOTS:-0}" = 1 ] && [ "$shots_failed" = 1 ]; then
    echo "::error::Niepełny zestaw zrzutów dostępności"
    exit 1
  fi
  # Próba ekranu samochodu na atrapie (CarPlaySelfCheck) biegnie w aplikacji przy zrzucie „settings-carplay”.
  # Plik bez końcowej linii KONIEC oznacza, że próba wywróciła aplikację na ostatnim zapisanym kroku.
  if [ -f "$OUT/carplay-check.txt" ]; then
    echo "::group::Próba ekranu CarPlay"
    cat "$OUT/carplay-check.txt"
    echo
    echo "::endgroup::"
    if grep -q "^FAIL" "$OUT/carplay-check.txt" || [ "$(tail -n 1 "$OUT/carplay-check.txt")" != "KONIEC" ]; then
      echo "::error::Próba ekranu CarPlay w symulatorze nie przeszła — szczegóły w carplay-check.txt"
      echo "Próba ekranu CarPlay nie przeszła — szczegóły w carplay-check.txt" >> "$OUT/errors.txt"
      exit 1
    fi
    echo "::notice::Próba ekranu CarPlay w symulatorze: $(grep -c '^OK' "$OUT/carplay-check.txt") kroków bez błędu"
  fi
fi
exit 0
