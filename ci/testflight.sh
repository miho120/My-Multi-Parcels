#!/bin/bash
# Archiwum, podpis i wysyłka do TestFlight na runnerze macOS. Użycie: ci/testflight.sh
#
# Wymaga sekretów w zmiennych: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8 (klucz API App Store Connect z rolą Admin)
# oraz APPLE_TEAM_ID. Opcjonalnie APP_BUNDLE_ID i APP_GROUP_ID (własne identyfikatory zamiast domyślnych).
# Podpisywanie jest automatyczne: Xcode loguje się kluczem API, sam tworzy profile i podpisuje w chmurze,
# więc w sekretach nie ma certyfikatów. Instrukcja konfiguracji: README → „TestFlight z CI”.
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
OUT="$ROOT/build/testflight"
WORK="${RUNNER_TEMP:-$ROOT/build}/testflight-work"
DERIVED="$ROOT/build/dd-release"
ARCHIVE="$WORK/MyMultiParcels.xcarchive"
EXPORT="$WORK/export"
LOCAL_CONFIG="$ROOT/Config/Local.xcconfig"
GROUP_ID="${APP_GROUP_ID:-group.com.miho120.MyMultiParcels}"
CREATED_LOCAL_CONFIG=0
KEY=""

# Komunikat widoczny przy przebiegu w GitHub Actions. Komunikaty są jednowierszowe; znak % trzeba zakodować.
annotate() {
  local kind="$1" message
  message="$(printf '%s' "$2" | tr -d '\r\n' | sed -e 's/%/%25/g')"
  echo "::${kind}::${message}"
}

cleanup() {
  [ -n "$KEY" ] && rm -f "$KEY"
  [ "$CREATED_LOCAL_CONFIG" = "1" ] && rm -f "$LOCAL_CONFIG"
  return 0
}
trap cleanup EXIT

# Zamienia znane błędy Xcode na podpowiedzi po polsku, a potem pokazuje kilka pierwszych błędów z logu.
explain() {
  local log="$1"
  if grep -qiE "no devices from which to generate a provisioning profile|There are no devices registered" "$log"; then
    annotate error "Na koncie Apple nie ma zarejestrowanego urządzenia, a podpis deweloperski go wymaga. Dodaj iPhone'a: developer.apple.com → Devices → + (krok 2: README → „TestFlight z CI”)."
  fi
  if grep -qiE "No suitable application records were found|Unable to find an app record|There is no App Store Connect app|No app with bundle" "$log"; then
    annotate error "W App Store Connect nie ma aplikacji o tym identyfikatorze. Utwórz ją: Apps → + → New App (krok 3: README → „TestFlight z CI”)."
  fi
  if grep -qiE "cloud signing permission error|given access to cloud-managed" "$log"; then
    annotate error "Klucz API nie może podpisywać w chmurze. Utwórz klucz zespołu z rolą Admin (krok 4: README → „TestFlight z CI”)."
  fi
  if grep -qiE "Failed to log in|credentials are missing or invalid|NOT_AUTHORIZED|There are no accounts registered" "$log"; then
    annotate error "Xcode nie zalogował się kluczem API. Sprawdź sekrety ASC_KEY_ID, ASC_ISSUER_ID i ASC_KEY_P8 (kroki 4 i 6: README → „TestFlight z CI”)."
  fi
  if grep -qiE "requires a development team|No Team Found|is not a member of|No account for team" "$log"; then
    annotate error "Xcode nie rozpoznaje zespołu. Sprawdź sekret APPLE_TEAM_ID — to 10 znaków z developer.apple.com → Membership details (krok 5: README → „TestFlight z CI”)."
  fi
  if grep -qiE "required agreement is missing or has expired|agreement.*(must be|needs to be) (accepted|signed)" "$log"; then
    annotate error "Na koncie Apple czeka umowa do zaakceptowania. Zaloguj się na developer.apple.com i appstoreconnect.apple.com i zaakceptuj warunki, potem uruchom wysyłkę ponownie."
  fi
  if grep -qiE "(doesn't|does not) (include|support).*(application-groups|App Group)" "$log"; then
    annotate error "Profil nie obejmuje grupy aplikacji ${GROUP_ID}. Przypisz ją ręcznie do obu identyfikatorów (aplikacji i widżetu): developer.apple.com → Identifiers → App Groups (README → „Budowanie”)."
  fi
  if grep -qiE "maximum number of certificates|already have a current .* certificate|certificate.*limit" "$log"; then
    annotate error "Konto osiągnęło limit certyfikatów. Usuń stare certyfikaty „Created via API”: developer.apple.com → Certificates."
  fi
  if grep -qiE "bundle version must be higher|has already been used|Redundant Binary Upload|already been uploaded" "$log"; then
    annotate error "App Store Connect ma już build o tym numerze. Uruchom wysyłkę jeszcze raz — numer builda to znacznik czasu."
  fi
  if grep -qiE "identifier .* is not available|bundle identifier .* (is unavailable|cannot be registered)|App ID .* (is not available|cannot be registered)" "$log"; then
    annotate error "Identyfikator aplikacji jest zajęty na innym koncie. Ustaw własny w zmiennych repozytorium APP_BUNDLE_ID i APP_GROUP_ID (README → „TestFlight z CI”)."
  fi
  local count=0 line
  while IFS= read -r line; do
    annotate error "Xcode: ${line:0:600}"
    count=$((count + 1))
    [ "$count" -ge 8 ] && break
  done < <(grep -E "error: |\*\* (ARCHIVE|EXPORT) FAILED \*\*|Error Domain=" "$log" | sed -E 's/^[[:space:]]+//' | awk '!seen[$0]++')
}

fail() {
  annotate error "$1"
  exit 1
}

# --- Wejście ----------------------------------------------------------------------------------------------

MISSING=""
for name in ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_P8 APPLE_TEAM_ID; do
  [ -z "${!name:-}" ] && MISSING="$MISSING $name"
done
[ -n "$MISSING" ] && fail "Brakuje sekretów repozytorium:$MISSING (krok 6: README → „TestFlight z CI”)."

rm -rf "$OUT" "$WORK"
mkdir -p "$OUT" "$WORK"

for candidate in /Applications/Xcode_27.2.app /Applications/Xcode_27.1.app /Applications/Xcode_27.0.app; do
  if [ -d "$candidate" ]; then
    sudo xcode-select -s "$candidate"
    break
  fi
done
xcodebuild -version

KEY="$WORK/AuthKey_${ASC_KEY_ID}.p8"
python3 ci/asc.py write-key "$KEY" || exit 1

# Team ID i ewentualne własne identyfikatory idą przez Local.xcconfig, a nie przez linię poleceń:
# PRODUCT_BUNDLE_IDENTIFIER podany w linii poleceń nadpisałby też widżet („$(inherited).Widget”).
if [ -e "$LOCAL_CONFIG" ]; then
  echo "Config/Local.xcconfig już istnieje — używam go bez zmian"
else
  {
    echo "DEVELOPMENT_TEAM = ${APPLE_TEAM_ID}"
    [ -n "${APP_BUNDLE_ID:-}" ] && echo "PRODUCT_BUNDLE_IDENTIFIER = ${APP_BUNDLE_ID}"
    [ -n "${APP_GROUP_ID:-}" ] && echo "APP_GROUP_IDENTIFIER = ${APP_GROUP_ID}"
  } > "$LOCAL_CONFIG"
  CREATED_LOCAL_CONFIG=1
fi

# Numer builda: znacznik czasu UTC — rośnie sam, jest unikalny i taki sam dla aplikacji i widżetu.
BUILD_NUMBER="${BUILD_NUMBER:-$(date -u +%y%m%d%H%M)}"
echo "Numer builda: $BUILD_NUMBER"

AUTH=(-allowProvisioningUpdates
      -authenticationKeyPath "$KEY"
      -authenticationKeyID "$ASC_KEY_ID"
      -authenticationKeyIssuerID "$ASC_ISSUER_ID")

# --- Archiwum ---------------------------------------------------------------------------------------------

echo "::group::Archiwum (Release, urządzenie)"
xcodebuild archive \
  -project MyMultiParcels.xcodeproj \
  -scheme MyMultiParcels \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE" \
  -derivedDataPath "$DERIVED" \
  -skipPackagePluginValidation -skipMacroValidation \
  "${AUTH[@]}" \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER" COMPILER_INDEX_STORE_ENABLE=NO \
  > "$OUT/archive.log" 2>&1
ARCHIVE_STATUS=$?
tail -n 60 "$OUT/archive.log"
echo "::endgroup::"
if [ "$ARCHIVE_STATUS" -ne 0 ] || [ ! -d "$ARCHIVE" ]; then
  explain "$OUT/archive.log"
  fail "Archiwizacja nie powiodła się — nic nie zostało wysłane."
fi

# --- Kontrola archiwum ------------------------------------------------------------------------------------
# Bez grupy aplikacji widżet nie zobaczy paczek, a bez iCloud KVS nie zsynchronizuje się konfiguracja.
# Lepiej zatrzymać się tutaj, niż wysłać build, który wygląda dobrze i po cichu nie działa.

APP="$ARCHIVE/Products/Applications/MyMultiParcels.app"
APPEX="$APP/PlugIns/MyMultiParcelsWidget.appex"
[ -d "$APP" ] || fail "W archiwum nie ma aplikacji (Products/Applications/MyMultiParcels.app)."
[ -d "$APPEX" ] || fail "W archiwum nie ma rozszerzenia z widżetem (PlugIns/MyMultiParcelsWidget.appex)."

entitlements() {
  codesign -d --xml --entitlements - "$1" 2>/dev/null || codesign -d --entitlements :- "$1" 2>/dev/null
}
entitlements "$APP" > "$OUT/app.entitlements"
entitlements "$APPEX" > "$OUT/widget.entitlements"
grep -q "$GROUP_ID" "$OUT/app.entitlements" || fail "Aplikacja w archiwum nie ma uprawnienia do grupy ${GROUP_ID}."
grep -q "$GROUP_ID" "$OUT/widget.entitlements" || fail "Widżet w archiwum nie ma uprawnienia do grupy ${GROUP_ID}."
grep -q "com.apple.developer.ubiquity-kvstore-identifier" "$OUT/app.entitlements" || \
  fail "Aplikacja w archiwum nie ma uprawnienia iCloud (key-value storage)."
echo "Uprawnienia w archiwum: grupa aplikacji (aplikacja i widżet), iCloud KVS — OK"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :ApplicationProperties:CFBundleShortVersionString' "$ARCHIVE/Info.plist" 2>/dev/null || echo '?')"
ARCHIVED_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :ApplicationProperties:CFBundleVersion' "$ARCHIVE/Info.plist" 2>/dev/null || echo "$BUILD_NUMBER")"

# --- Eksport i wysyłka ------------------------------------------------------------------------------------

HELP="$(xcodebuild -help 2>&1)"
METHOD="app-store"
printf '%s' "$HELP" | grep -q "app-store-connect" && METHOD="app-store-connect"
INTERNAL_ONLY=""
if printf '%s' "$HELP" | grep -q "testFlightInternalTestingOnly"; then
  # Build tylko dla testerów wewnętrznych: nie da się go przez pomyłkę zgłosić do App Store ani do testów zewnętrznych.
  INTERNAL_ONLY="	<key>testFlightInternalTestingOnly</key>
	<true/>"
fi
PLIST="$WORK/ExportOptions.plist"
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>${METHOD}</string>
	<key>destination</key>
	<string>upload</string>
	<key>signingStyle</key>
	<string>automatic</string>
	<key>teamID</key>
	<string>${APPLE_TEAM_ID}</string>
	<key>manageAppVersionAndBuildNumber</key>
	<false/>
	<key>uploadSymbols</key>
	<true/>
${INTERNAL_ONLY}
</dict>
</plist>
EOF
plutil -lint "$PLIST" > /dev/null || fail "Wygenerowany plik ExportOptions.plist jest niepoprawny."

echo "::group::Podpis dystrybucyjny i wysyłka do App Store Connect"
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportPath "$EXPORT" \
  -exportOptionsPlist "$PLIST" \
  "${AUTH[@]}" \
  > "$OUT/export.log" 2>&1
EXPORT_STATUS=$?
tail -n 60 "$OUT/export.log"
echo "::endgroup::"
if [ "$EXPORT_STATUS" -ne 0 ]; then
  explain "$OUT/export.log"
  fail "Wysyłka do App Store Connect nie powiodła się (archiwum zbudowało się poprawnie)."
fi

SUMMARY="Wysłano do TestFlight: wersja ${VERSION}, build ${ARCHIVED_BUILD}. Przetwarzanie po stronie Apple trwa zwykle 5–15 minut."
echo "$SUMMARY"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  {
    echo "### TestFlight"
    echo ""
    echo "$SUMMARY"
    echo ""
    echo "Build pojawi się w App Store Connect → TestFlight. Testerzy z grupy z automatyczną dystrybucją dostaną go sami."
  } >> "$GITHUB_STEP_SUMMARY"
fi
annotate notice "$SUMMARY"
exit 0
