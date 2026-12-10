#!/bin/bash
# Budowanie aplikacji na runnerze macOS. Użycie: ci/ios.sh build | shots | device
#   build  — build symulatora (Debug) i testy pakietu,
#   shots  — to samo plus zrzuty ekranu w trybie demo,
#   device — build Release na urządzenie, bez podpisu: dokładnie to, co archiwizuje wysyłka do TestFlight
#            (ci/testflight.sh), tylko bez konta Apple — wyłapuje błędy kompilacji, zanim ruszy wysyłka.
# Wyniki (lista błędów, końcówka logu, zrzuty ekranu) trafiają do build/ci/ — publikuje je ci/publish.sh.
set -uo pipefail
MODE="${1:-build}"
cd "$(dirname "$0")/.."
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
xcodebuild -list -project MyMultiParcels.xcodeproj 2>&1 | tee -a "$OUT/project.txt"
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

echo "::group::Build ($CONFIGURATION, $DESTINATION)"
# shellcheck disable=SC2086 — ARCH_SETTINGS to celowo kilka osobnych argumentów albo nic
xcodebuild build \
  -project MyMultiParcels.xcodeproj \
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
python3 ci/annotate.py "$OUT/build.log" "$OUT" || true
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

if [ "$MODE" = "device" ]; then
  # Build na urządzenie sprawdza tylko kompilację wydania; testy i zrzuty robią pozostałe tryby.
  exit 0
fi

echo "::group::Testy pakietu na macOS"
if swift test --package-path Packages/ParcelKit > "$OUT/package-tests.log" 2>&1; then
  tail -n 3 "$OUT/package-tests.log"
else
  tail -n 60 "$OUT/package-tests.log"
  echo "::warning::Testy pakietu na macOS nie przeszły (szczegóły w package-tests.log)"
fi
echo "::endgroup::"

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
  # Cele zrzutów: iphone (domyślnie), ipad, duo oraz te same z dopiskiem -landscape.
  for target in ${SHOT_TARGETS:-iphone}; do
    case "$target" in
      iphone*) match="" ;;
      ipad*) match="iPad Pro 13" ;;
      duo*) match="Duo" ;;
      *) echo "::warning::Nieznany cel zrzutów: $target"; continue ;;
    esac
    case "$target" in
      *-landscape) orientation="landscape" ;;
      *) orientation="" ;;
    esac
    directory="$OUT/shots"
    [ "$target" = "iphone" ] || directory="$OUT/shots-$target"
    echo "::group::Zrzuty ekranu ($target)"
    DEVICE_MATCH="$match" ORIENTATION="$orientation" \
      bash ci/screenshots.sh "$PRODUCTS/MyMultiParcels.app" "$BUNDLE_ID" "$directory" || \
      echo "::warning::Nie udało się zrobić zrzutów ekranu ($target)"
    echo "::endgroup::"
  done
fi
exit 0
