#!/bin/bash
# Archiwum, podpis i wysyłka do TestFlight na runnerze macOS. Użycie: ci/ios/testflight.sh
#
# Wymaga sekretów w zmiennych: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_P8 (klucz API App Store Connect z rolą Admin)
# oraz APPLE_TEAM_ID. Opcjonalnie APP_BUNDLE_ID i APP_GROUP_ID (własne identyfikatory zamiast domyślnych).
#
# Podpisem nie zarządza Xcode. Certyfikat dystrybucyjny i profile App Store przygotowuje ci/ios/asc.py przez API
# App Store Connect, a Xcode tylko podpisuje nimi lokalnie — bez logowania do Apple. Certyfikat jest trwały
# (gałąź ci-signing, klucz zaszyfrowany; SIGNING_STORE=read), profile powstają na czas przebiegu.
# W sekretach nie ma więc certyfikatów. Instrukcja konfiguracji: README → „TestFlight z CI”.
#
# Skrypt wykonuje bash 3.2 z macOS — bez nowszych konstrukcji; pilnuje tego tools/check_shell.py.
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT="$PWD"
OUT="$ROOT/build/testflight"
WORK="${RUNNER_TEMP:-$ROOT/build}/testflight-work"
SIGNING="$WORK/signing"
DERIVED="$ROOT/build/dd-release"
ARCHIVE="$WORK/MyMultiParcels.xcarchive"
EXPORT="$WORK/export"
KEYCHAIN="$WORK/signing.keychain-db"
KEYS_DIR="$WORK/private_keys"
LOCAL_CONFIG="$ROOT/ios/Config/Local.xcconfig"
GROUP_ID="${APP_GROUP_ID:-group.com.miho120.MyMultiParcels}"
PROFILE_DIR_NEW="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
PROFILE_DIR_OLD="$HOME/Library/MobileDevice/Provisioning Profiles"
APP_ENTITLEMENTS="$ROOT/ios/Config/MyMultiParcels.entitlements"
ENTITLEMENTS_BACKUP=""
CREATED_LOCAL_CONFIG=0
APP_PROFILE_UUID=""
WIDGET_PROFILE_UUID=""

# Komunikat widoczny przy przebiegu w GitHub Actions. Komunikaty są jednowierszowe; znak % trzeba zakodować.
annotate() {
  local kind="$1" message
  message="$(printf '%s' "$2" | tr -d '\r\n' | sed -e 's/%/%25/g')"
  echo "::${kind}::${message}"
}

cleanup() {
  # Profile z tego przebiegu znikają z konta Apple (to samo powtarza krok „Sprzątanie” w workflow).
  # Trwały certyfikat zostaje; unieważniany jest tylko jednorazowy, gdyby przebieg musiał taki utworzyć.
  if [ -f "$SIGNING/state.json" ]; then
    python3 ci/ios/asc.py cleanup "$SIGNING" || true
  fi
  rm -rf "$KEYS_DIR"
  if [ -f "$KEYCHAIN" ]; then
    security delete-keychain "$KEYCHAIN" > /dev/null 2>&1 || rm -f "$KEYCHAIN"
  fi
  local uuid
  for uuid in "$APP_PROFILE_UUID" "$WIDGET_PROFILE_UUID"; do
    if [ -n "$uuid" ]; then
      rm -f "$PROFILE_DIR_NEW/$uuid.mobileprovision" "$PROFILE_DIR_OLD/$uuid.mobileprovision"
    fi
  done
  if [ "$CREATED_LOCAL_CONFIG" = "1" ]; then
    rm -f "$LOCAL_CONFIG"
  fi
  if [ -n "$ENTITLEMENTS_BACKUP" ] && [ -f "$ENTITLEMENTS_BACKUP" ]; then
    cp "$ENTITLEMENTS_BACKUP" "$APP_ENTITLEMENTS"
  fi
  return 0
}
trap cleanup EXIT

# Zamienia znane błędy Xcode i altool na podpowiedzi po polsku, a potem pokazuje kilka pierwszych błędów z logu.
explain() {
  local log="$1" tool="${2:-Xcode}"
  [ -f "$log" ] || return 0
  if grep -qiE "(doesn't|does not) (include|support|match).*(application-groups|App Group)" "$log"; then
    annotate error "Profil nie obejmuje grupy aplikacji ${GROUP_ID}. Przypisz ją do obu identyfikatorów (aplikacji i widżetu): developer.apple.com → Identifiers → App Groups → Configure (README → „TestFlight z CI”)."
  fi
  if grep -qiE "No signing certificate|doesn't include signing certificate|no identity found|errSecInternalComponent" "$log"; then
    annotate error "Xcode nie widzi certyfikatu dystrybucyjnego z tymczasowego pęku kluczy. To błąd po stronie skryptu CI, nie konfiguracji konta."
  fi
  if grep -qiE "requires a provisioning profile|No profile for team|No profiles for" "$log"; then
    annotate error "Któryś cel nie dostał profilu. Jeśli doszedł nowy cel (rozszerzenie), trzeba dla niego dodać profil w ci/ios/asc.py i ci/ios/testflight.sh."
  fi
  if grep -qiE "No suitable application records were found|Unable to find an app record|There is no App Store Connect app|No app with bundle" "$log"; then
    annotate error "W App Store Connect nie ma aplikacji o tym identyfikatorze. Utwórz ją: Apps → + → New App (krok 3: README → „TestFlight z CI”)."
  fi
  if grep -qiE "Failed to log in|credentials are missing or invalid|NOT_AUTHORIZED|Authentication failed|Unable to authenticate" "$log"; then
    annotate error "Apple odrzucił klucz API przy wysyłce. Sprawdź sekrety ASC_KEY_ID, ASC_ISSUER_ID i ASC_KEY_P8 (kroki 4 i 6: README → „TestFlight z CI”)."
  fi
  if grep -qiE "required agreement is missing or has expired|agreement.*(must be|needs to be) (accepted|signed)" "$log"; then
    annotate error "Na koncie Apple czeka umowa do zaakceptowania. Zaloguj się na developer.apple.com i appstoreconnect.apple.com i zaakceptuj warunki, potem uruchom wysyłkę ponownie."
  fi
  if grep -qiE "bundle version must be higher|has already been used|Redundant Binary Upload|already been uploaded" "$log"; then
    annotate error "App Store Connect ma już build o tym numerze — sprawdź TestFlight, build mógł dojść. Jeśli go nie ma, uruchom wysyłkę jeszcze raz (numer builda to znacznik czasu)."
  fi
  local count=0 line
  while IFS= read -r line; do
    annotate error "${tool}: ${line:0:600}"
    count=$((count + 1))
    [ "$count" -ge 8 ] && break
  done < <(grep -E "error: |\*\* (ARCHIVE|EXPORT) FAILED \*\*|Error Domain=|\*\*\* Error|ERROR[: ]" "$log" | sed -E 's/^[[:space:]]+//' | awk '!seen[$0]++')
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

# Sekret wklejony z końcem linii albo spacją działa w API, ale nie w argumentach narzędzi Apple.
ASC_KEY_ID="$(printf '%s' "$ASC_KEY_ID" | tr -d '[:space:]')"
ASC_ISSUER_ID="$(printf '%s' "$ASC_ISSUER_ID" | tr -d '[:space:]')"
APPLE_TEAM_ID="$(printf '%s' "$APPLE_TEAM_ID" | tr -d '[:space:]')"
export ASC_KEY_ID ASC_ISSUER_ID APPLE_TEAM_ID

if [ -e "$LOCAL_CONFIG" ]; then
  fail "ios/Config/Local.xcconfig już istnieje. Ten skrypt jest dla CI: sam tworzy ten plik (podpis ręczny) i na koniec go usuwa."
fi

rm -rf "$OUT" "$WORK"
mkdir -p "$OUT" "$WORK"
chmod 700 "$WORK"

for candidate in /Applications/Xcode_27.2.app /Applications/Xcode_27.1.app /Applications/Xcode_27.0.app; do
  if [ -d "$candidate" ]; then
    sudo xcode-select -s "$candidate"
    break
  fi
done
xcodebuild -version

# Numer builda: znacznik czasu UTC — rośnie sam, jest unikalny i taki sam dla aplikacji i widżetu.
BUILD_NUMBER="${BUILD_NUMBER:-$(date -u +%y%m%d%H%M)}"
export BUILD_NUMBER
echo "Numer builda: $BUILD_NUMBER"

# --- Certyfikat i profile (API App Store Connect) ------------------------------------------------------------

echo "::group::Certyfikat i profile"
python3 ci/ios/asc.py provision "$SIGNING"
PROVISION_STATUS=$?
echo "::endgroup::"
[ "$PROVISION_STATUS" -eq 0 ] || exit 1
# shellcheck disable=SC1091 — plik powstaje przed chwilą, w ci/ios/asc.py
. "$SIGNING/signing.env"
for name in APP_BUNDLE APP_PROFILE_NAME APP_PROFILE_UUID APP_PROFILE_FILE WIDGET_BUNDLE WIDGET_PROFILE_NAME WIDGET_PROFILE_UUID WIDGET_PROFILE_FILE CERT_FILE CERT_KEY; do
  [ -n "${!name:-}" ] || fail "ci/ios/asc.py provision nie zwrócił wartości $name."
done

# --- CarPlay ----------------------------------------------------------------------------------------------
# Uprawnienie CarPlay trafia do profilu dopiero po zaznaczeniu go przy identyfikatorze aplikacji w portalu Apple
# (API tego nie potrafi). Xcode odrzuca podpis z uprawnieniem spoza profilu, więc dopóki go tam nie ma, build
# powstaje bez niego: reszta aplikacji działa, tylko ikona nie pojawia się w samochodzie. Co kliknąć, mówi
# ostrzeżenie z ci/ios/asc.py; plik uprawnień wraca do pierwotnej postaci w cleanup.
CARPLAY_READY="${CARPLAY_READY:-}"
CARPLAY_MISSING="${CARPLAY_MISSING:-}"
if [ -n "$CARPLAY_MISSING" ]; then
  ENTITLEMENTS_BACKUP="$WORK/MyMultiParcels.entitlements.orig"
  cp "$APP_ENTITLEMENTS" "$ENTITLEMENTS_BACKUP" || fail "Nie udało się odłożyć kopii ios/Config/MyMultiParcels.entitlements."
  for key in $CARPLAY_MISSING; do
    /usr/libexec/PlistBuddy -c "Delete :$key" "$APP_ENTITLEMENTS" \
      || fail "Nie udało się pominąć uprawnienia $key w ios/Config/MyMultiParcels.entitlements."
  done
  echo "CarPlay: profil nie ma uprawnienia ($CARPLAY_MISSING) — build bez aplikacji na ekranie samochodu"
fi

# --- Pęk kluczy i profile na runnerze ----------------------------------------------------------------------

echo "::group::Pęk kluczy i profile"
KEYCHAIN_PASSWORD="$(openssl rand -hex 24)"
P12_PASSWORD="$(openssl rand -hex 16)"
export P12_PASSWORD
P12="$SIGNING/dist.p12"
openssl x509 -inform DER -in "$CERT_FILE" -out "$SIGNING/dist.pem" || fail "Certyfikat z API ma nieoczekiwaną postać."
# Pęk kluczy macOS czyta tylko .p12 ze starszym szyfrowaniem. Systemowy openssl (LibreSSL) robi takie domyślnie,
# OpenSSL 3 potrzebuje opcji -legacy.
P12_READY=0
case "$(/usr/bin/openssl version 2> /dev/null)" in
  LibreSSL*)
    /usr/bin/openssl pkcs12 -export -inkey "$CERT_KEY" -in "$SIGNING/dist.pem" -out "$P12" \
      -name "My Multi Parcels CI" -passout env:P12_PASSWORD 2> /dev/null && P12_READY=1
    ;;
esac
if [ "$P12_READY" = "0" ]; then
  openssl pkcs12 -export -legacy -inkey "$CERT_KEY" -in "$SIGNING/dist.pem" -out "$P12" \
      -name "My Multi Parcels CI" -passout env:P12_PASSWORD 2> /dev/null \
    || openssl pkcs12 -export -inkey "$CERT_KEY" -in "$SIGNING/dist.pem" -out "$P12" \
         -name "My Multi Parcels CI" -passout env:P12_PASSWORD \
    || fail "Nie udało się przygotować pliku .p12 z certyfikatem."
fi

security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN" || fail "Nie udało się utworzyć tymczasowego pęku kluczy."
security set-keychain-settings -lut 7200 "$KEYCHAIN"
security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
security import "$P12" -k "$KEYCHAIN" -f pkcs12 -P "$P12_PASSWORD" \
    -T /usr/bin/codesign -T /usr/bin/security -T /usr/bin/productbuild > /dev/null \
  || fail "Pęk kluczy nie przyjął certyfikatu (.p12)."
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" > /dev/null 2>&1 \
  || fail "Nie udało się dopuścić codesign do klucza w pęku kluczy."
rm -f "$P12" "$SIGNING/dist.pem"

# Xcode szuka tożsamości w pękach z listy użytkownika — dokładamy nasz na początek.
KEYCHAINS=("$KEYCHAIN")
while IFS= read -r line; do
  [ -n "$line" ] && KEYCHAINS+=("$line")
done < <(security list-keychains -d user | sed -e 's/^[[:space:]]*"//' -e 's/"[[:space:]]*$//')
security list-keychains -d user -s "${KEYCHAINS[@]}"

count_identities() {
  security find-identity -v -p codesigning "$KEYCHAIN" 2> /dev/null | grep -c "Apple Distribution"
}
if [ "$(count_identities)" = "0" ]; then
  # Bez pośredniego certyfikatu Apple (WWDR G3) tożsamość jest niezaufana. Obrazy GitHuba zwykle go mają.
  echo "Brak zaufanej tożsamości — dokładam pośredni certyfikat Apple WWDR G3"
  curl -fsSL -m 30 -o "$SIGNING/AppleWWDRCAG3.cer" https://www.apple.com/certificateauthority/AppleWWDRCAG3.cer \
    && security import "$SIGNING/AppleWWDRCAG3.cer" -k "$KEYCHAIN" > /dev/null 2>&1
fi
if [ "$(count_identities)" = "0" ]; then
  security find-identity -p codesigning "$KEYCHAIN" 2>&1 | tail -n 12
  fail "Certyfikat dystrybucyjny trafił do pęku kluczy, ale macOS nie uznaje go za ważną tożsamość do podpisu."
fi
echo "Tożsamość do podpisu: Apple Distribution — OK"

for directory in "$PROFILE_DIR_NEW" "$PROFILE_DIR_OLD"; do
  mkdir -p "$directory"
  cp "$APP_PROFILE_FILE" "$directory/$APP_PROFILE_UUID.mobileprovision"
  cp "$WIDGET_PROFILE_FILE" "$directory/$WIDGET_PROFILE_UUID.mobileprovision"
done
# Nazwa zmiennej tuż przed znakiem spoza ASCII musi być w klamrach: bash 3.2 dokleja do niej bajt znaku.
echo "Profile: „${APP_PROFILE_NAME}”, „${WIDGET_PROFILE_NAME}”"
echo "::endgroup::"

# Team ID, identyfikatory i podpis ręczny idą przez Local.xcconfig, a nie przez linię poleceń: ustawienia
# z linii poleceń objęłyby też cele pakietu Swift (a PRODUCT_BUNDLE_IDENTIFIER nadpisałby „$(inherited).Widget”).
{
  echo "DEVELOPMENT_TEAM = ${APPLE_TEAM_ID}"
  if [ -n "${APP_BUNDLE_ID:-}" ]; then echo "PRODUCT_BUNDLE_IDENTIFIER = ${APP_BUNDLE_ID}"; fi
  if [ -n "${APP_GROUP_ID:-}" ]; then echo "APP_GROUP_IDENTIFIER = ${APP_GROUP_ID}"; fi
  echo "CODE_SIGN_STYLE = Manual"
  echo "CODE_SIGN_IDENTITY = Apple Distribution"
  echo "CI_PROFILE_MyMultiParcels = ${APP_PROFILE_NAME}"
  echo "CI_PROFILE_MyMultiParcelsWidget = ${WIDGET_PROFILE_NAME}"
  echo 'PROVISIONING_PROFILE_SPECIFIER = $(CI_PROFILE_$(TARGET_NAME))'
} > "$LOCAL_CONFIG"
CREATED_LOCAL_CONFIG=1

# --- Archiwum ---------------------------------------------------------------------------------------------

echo "::group::Archiwum (Release, urządzenie, podpis ręczny)"
xcodebuild archive \
  -project ios/MyMultiParcels.xcodeproj \
  -scheme MyMultiParcels \
  -configuration Release \
  -destination 'generic/platform=iOS' \
  -archivePath "$ARCHIVE" \
  -derivedDataPath "$DERIVED" \
  -skipPackagePluginValidation -skipMacroValidation \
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
# Bez sceny CarPlay w manifeście scen system zamyka aplikację przy otwarciu na ekranie samochodu.
python3 "$ROOT/tools/check_scene_manifest.py" "$APP/Info.plist" \
  || fail "Aplikacja w archiwum nie deklaruje sceny CarPlay w manifeście scen (Info.plist)."

entitlements() {
  codesign -d --xml --entitlements - "$1" 2> /dev/null || codesign -d --entitlements :- "$1" 2> /dev/null
}
entitlements "$APP" > "$OUT/app.entitlements"
entitlements "$APPEX" > "$OUT/widget.entitlements"
python3 - "$OUT/app.entitlements" store/website/.well-known/apple-app-site-association <<'PYTHON' || fail "Podpis aplikacji nie pasuje do domeny passkeys."
import json, plistlib, sys
with open(sys.argv[1], "rb") as f:
    signed = plistlib.load(f)
with open(sys.argv[2]) as f:
    apps = json.load(f)["webcredentials"]["apps"]
if signed.get("application-identifier") not in apps or "webcredentials:multiparcels.home-labs.pl" not in signed.get("com.apple.developer.associated-domains", []):
    raise SystemExit("Sprawdź identyfikator aplikacji i Associated Domains.")
print("Passkeys: podpis aplikacji zgodny z apple-app-site-association.")
PYTHON
grep -q "$GROUP_ID" "$OUT/app.entitlements" || fail "Aplikacja w archiwum nie ma uprawnienia do grupy ${GROUP_ID}."
grep -q "$GROUP_ID" "$OUT/widget.entitlements" || fail "Widżet w archiwum nie ma uprawnienia do grupy ${GROUP_ID}."
grep -q "com.apple.developer.ubiquity-kvstore-identifier" "$OUT/app.entitlements" || \
  fail "Aplikacja w archiwum nie ma uprawnienia iCloud (key-value storage)."
CARPLAY_NOTE="bez aplikacji CarPlay (uprawnienia nie ma jeszcze w profilu)"
for key in $CARPLAY_READY; do
  grep -q "$key" "$OUT/app.entitlements" || fail "Aplikacja w archiwum nie ma uprawnienia CarPlay ($key), choć profil je zawiera."
  CARPLAY_NOTE="z aplikacją CarPlay"
done
for key in $CARPLAY_MISSING; do
  if grep -q "$key" "$OUT/app.entitlements"; then
    fail "Aplikacja w archiwum ma uprawnienie CarPlay ($key), którego nie ma w profilu — Apple odrzuciłby taki build."
  fi
done
if [ -z "$CARPLAY_READY$CARPLAY_MISSING" ]; then
  CARPLAY_NOTE="bez aplikacji CarPlay (brak uprawnienia w ios/Config/MyMultiParcels.entitlements)"
fi
echo "Uprawnienia w archiwum: grupa aplikacji (aplikacja i widżet), iCloud KVS — OK; build $CARPLAY_NOTE"

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :ApplicationProperties:CFBundleShortVersionString' "$ARCHIVE/Info.plist" 2> /dev/null || echo '?')"
ARCHIVED_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :ApplicationProperties:CFBundleVersion' "$ARCHIVE/Info.plist" 2> /dev/null || echo "$BUILD_NUMBER")"

# --- Eksport: plik .ipa podpisany do dystrybucji ---------------------------------------------------------------

# Dopasowanie wzorcem, a nie „… | grep -q”: przy pipefail grep kończy po pierwszym trafieniu, zanim printf
# wypisze resztę, i cały potok losowo uchodzi za nieudany.
HELP="$(xcodebuild -help 2>&1)"
METHOD="app-store"
case "$HELP" in
  *app-store-connect*) METHOD="app-store-connect" ;;
esac
INTERNAL_ONLY=""
case "$HELP" in
  *testFlightInternalTestingOnly*)
    # Tryb store i wydanie z [distribution] pozwalają przypisać archiwum do App Store.
    if [ "${STORE_BUILD:-false}" != true ]; then
      INTERNAL_ONLY="	<key>testFlightInternalTestingOnly</key>
	<true/>"
    fi
    ;;
esac

# Plik opcji eksportu; $1 = ścieżka, $2 = destination (export albo upload).
write_export_options() {
  cat > "$1" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key>
	<string>${METHOD}</string>
	<key>destination</key>
	<string>$2</string>
	<key>signingStyle</key>
	<string>manual</string>
	<key>teamID</key>
	<string>${APPLE_TEAM_ID}</string>
	<key>signingCertificate</key>
	<string>Apple Distribution</string>
	<key>provisioningProfiles</key>
	<dict>
		<key>${APP_BUNDLE}</key>
		<string>${APP_PROFILE_NAME}</string>
		<key>${WIDGET_BUNDLE}</key>
		<string>${WIDGET_PROFILE_NAME}</string>
	</dict>
	<key>manageAppVersionAndBuildNumber</key>
	<false/>
	<key>uploadSymbols</key>
	<true/>
${INTERNAL_ONLY}
</dict>
</plist>
EOF
  plutil -lint "$1" > /dev/null || fail "Wygenerowany plik ExportOptions.plist jest niepoprawny."
}

write_export_options "$WORK/ExportOptions.plist" export
echo "::group::Eksport (.ipa, podpis dystrybucyjny)"
xcodebuild -exportArchive \
  -archivePath "$ARCHIVE" \
  -exportPath "$EXPORT" \
  -exportOptionsPlist "$WORK/ExportOptions.plist" \
  > "$OUT/export.log" 2>&1
EXPORT_STATUS=$?
tail -n 40 "$OUT/export.log"
echo "::endgroup::"
IPA="$(find "$EXPORT" -maxdepth 1 -name '*.ipa' 2> /dev/null | head -n 1)"
if [ "$EXPORT_STATUS" -ne 0 ] || [ -z "$IPA" ]; then
  explain "$OUT/export.log"
  fail "Eksport pliku .ipa nie powiódł się (archiwum zbudowało się poprawnie) — nic nie zostało wysłane."
fi
echo "Plik do wysyłki: $(basename "$IPA") ($(du -h "$IPA" | cut -f1 | tr -d ' '))"

# --- Wysyłka ----------------------------------------------------------------------------------------------

KEY="$KEYS_DIR/AuthKey_${ASC_KEY_ID}.p8"
python3 ci/ios/asc.py write-key "$KEY" || exit 1

# altool: osobne narzędzie Apple do wysyłki. Zwraca 0 = wysłane, 1 = błąd, 2 = narzędzia nie ma w tym Xcode.
upload_with_altool() {
  xcrun --find altool > /dev/null 2>&1 || return 2
  API_PRIVATE_KEYS_DIR="$KEYS_DIR" xcrun altool --upload-app -f "$IPA" -t ios \
    --apiKey "$ASC_KEY_ID" --apiIssuer "$ASC_ISSUER_ID" > "$OUT/upload-altool.log" 2>&1
  local status=$?
  tail -n 30 "$OUT/upload-altool.log"
  # O wyniku decyduje podsumowanie altool, a nie kod wyjścia ani pojedyncze linie: udana wysyłka ma w logu
  # linie „ERROR:” (np. o pliku wznowienia), a starsze wersje kończyły się kodem 0 mimo błędu.
  if grep -q "UPLOAD SUCCEEDED" "$OUT/upload-altool.log"; then
    return 0
  fi
  if grep -qE "UPLOAD FAILED|\*\*\* Error|Failed to upload|Unable to upload|ERROR ITMS-" "$OUT/upload-altool.log"; then
    return 1
  fi
  if [ "$status" -eq 0 ] && grep -q "No errors uploading" "$OUT/upload-altool.log"; then
    return 0
  fi
  # Wynik niejasny: rozstrzygnie druga droga — albo wyśle build, albo Apple odpowie, że już go ma.
  return 1
}

upload_with_xcodebuild() {
  write_export_options "$WORK/UploadOptions.plist" upload
  xcodebuild -exportArchive \
    -archivePath "$ARCHIVE" \
    -exportPath "$WORK/export-upload" \
    -exportOptionsPlist "$WORK/UploadOptions.plist" \
    -authenticationKeyPath "$KEY" \
    -authenticationKeyID "$ASC_KEY_ID" \
    -authenticationKeyIssuerID "$ASC_ISSUER_ID" \
    > "$OUT/upload-xcodebuild.log" 2>&1
  local status=$?
  tail -n 40 "$OUT/upload-xcodebuild.log"
  return "$status"
}

echo "::group::Wysyłka do App Store Connect"
upload_with_altool
UPLOAD_STATUS=$?
UPLOADED_BY="altool"
if [ "$UPLOAD_STATUS" -ne 0 ]; then
  if [ "$UPLOAD_STATUS" -eq 2 ]; then
    echo "Ten Xcode nie ma altool — wysyłam przez xcodebuild"
  else
    annotate warning "altool nie potwierdził wysyłki — próbuję drugą drogą (xcodebuild)."
  fi
  UPLOADED_BY="xcodebuild"
  upload_with_xcodebuild
  XCODE_UPLOAD_STATUS=$?
  if [ "$XCODE_UPLOAD_STATUS" -ne 0 ] && [ "$UPLOAD_STATUS" -ne 2 ] \
      && grep -qE "Redundant Binary Upload|already uploaded a build with build number" "$OUT/upload-xcodebuild.log"; then
    # Numer builda to znacznik czasu tego przebiegu. Skoro Apple ma już build o tym numerze, dostarczył go altool.
    echo "App Store Connect ma już build ${ARCHIVED_BUILD} — dostarczył go altool"
    XCODE_UPLOAD_STATUS=0
    UPLOADED_BY="altool, potwierdzone przez App Store Connect"
  fi
  UPLOAD_STATUS="$XCODE_UPLOAD_STATUS"
fi
echo "::endgroup::"
if [ "$UPLOAD_STATUS" -ne 0 ]; then
  explain "$OUT/upload-altool.log" altool
  explain "$OUT/upload-xcodebuild.log"
  # Podpisany plik trafia do artefaktów przebiegu (razem z logami): poprawkę wysyłki da się sprawdzić bez budowania.
  cp "$IPA" "$OUT/" 2> /dev/null || true
  fail "Wysyłka do App Store Connect nie powiodła się (archiwum i podpis są poprawne)."
fi

SUMMARY="Wysłano do TestFlight: wersja ${VERSION}, build ${ARCHIVED_BUILD}, ${CARPLAY_NOTE}. Przetwarzanie po stronie Apple trwa zwykle 5–15 minut."
echo "$SUMMARY (wysyłka: $UPLOADED_BY)"
if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then
  {
    echo "### TestFlight"
    echo ""
    echo "$SUMMARY"
    echo ""
    echo "Build pojawi się w App Store Connect → TestFlight. Testerzy z grupy z automatyczną dystrybucją dostaną go sami."
  } >> "$GITHUB_STEP_SUMMARY"
fi
if [ -n "${GITHUB_OUTPUT:-}" ]; then
  printf 'version=%s\nbuild=%s\n' "$VERSION" "$ARCHIVED_BUILD" >> "$GITHUB_OUTPUT"
fi
annotate notice "$SUMMARY"
exit 0
