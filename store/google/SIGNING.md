# Jak utworzyć plik .p12 i podpisać aplikację na Androida

**Przy pierwszym wydaniu plik `multiparcels-upload.p12` tworzysz na swoim komputerze.** Służy do podpisywania pakietów AAB dla `pl.homelabs.multiparcels`. Ten sam plik wystarczy do kolejnych wydań. Jeśli chcesz tylko uruchomić testowy APK z `android-test`, możesz pominąć tę instrukcję.

GitHub Actions użyje Twojego klucza przesyłania do podpisania AAB. Po włączeniu **Play App Signing** Google podpisuje aplikację dostarczaną na urządzenia swoim kluczem. Konfiguracja Apple i TestFlight jest oddzielna.

## 1. Sprawdź, czy potrzebujesz nowego klucza

- **Pierwszy AAB, jeszcze bez klucza przesyłania** → przejdź do kroku 2.
- **Masz już podpisane wydania** → otwórz [Play Console](https://play.google.com/console), wybierz aplikację i przejdź do **Test and release → Setup → App signing**. Poszukaj **Upload key certificate**. Znajdź swój magazyn z kluczem prywatnym i w kroku 4 porównaj odcisk **SHA-256**. Użyj nazwy swojego pliku i aliasu we wszystkich poleceniach. Jeśli GitHub już generuje poprawnie podpisany pakiet, wystarczy krok 6.
- **Klucz był zarejestrowany, ale zaginął** → sprawdź kopie zapasowe. Z certyfikatu `.pem` lub `.der` pobranego z Google nie da się odzyskać klucza prywatnego. Właściciel konta może [zlecić reset klucza przesyłania](https://support.google.com/googleplay/android-developer/answer/9842756). Poczekaj na potwierdzenie rejestracji zamiennika przed zmianą sekretów.

## 2. Przygotuj narzędzia

Otwórz **Terminal** na Macu lub Linuksie albo **PowerShell** w Windows. Sprawdź, czy masz narzędzia z JDK oraz GitHub CLI.

```text
java -version
keytool -help
gh --version
```

Jeżeli narzędzi brakuje, zainstaluj [JDK 21](https://adoptium.net/temurin/releases/?version=21) i [GitHub CLI](https://cli.github.com/). Możesz skorzystać z instalatorów lub wybrać polecenia dla swojego systemu. Potem otwórz nowe okno terminala i powtórz kontrolę.

| System | JDK z narzędziem `keytool` | GitHub CLI |
| --- | --- | --- |
| macOS z [Homebrew](https://brew.sh/) | `brew install --cask temurin@21` | `brew install gh` |
| Windows z WinGet | `winget install --id EclipseAdoptium.Temurin.21.JDK --exact` | `winget install --id GitHub.cli --exact` |
| Ubuntu 24.04 | `sudo apt update`, następnie `sudo apt install openjdk-21-jdk` | `sudo apt install gh` |

## 3. Wygeneruj klucz na swoim komputerze

Ten krok wykonujesz **raz**. Pracuj poza repozytorium i poza folderem synchronizowanym publicznie. Jeśli katalog lub plik już istnieje, zatrzymaj się i sprawdź jego zawartość.

**macOS lub Linux** · utwórz prywatny katalog i wejdź do niego.

```bash
umask 077
mkdir "$HOME/multiparcels-signing" && cd "$HOME/multiparcels-signing"
```

**Windows** · w PowerShell wykonaj kolejno oba polecenia.

```powershell
New-Item -ItemType Directory -Path "$HOME\multiparcels-signing" -ErrorAction Stop
Set-Location "$HOME\multiparcels-signing"
```

**Na każdym systemie** uruchom poniższe polecenie w nowym katalogu. Parametr `-dname` wpisuje do publicznego certyfikatu nazwę Home Labs i kraj PL.

```text
keytool -genkeypair -v -keystore multiparcels-upload.p12 -storetype PKCS12 -alias upload -keyalg RSA -keysize 3072 -validity 10000 -dname "CN=Home Labs, O=Home Labs, C=PL"
```

1. Przy pytaniu **Enter keystore password** wklej długie, unikatowe hasło z menedżera haseł i naciśnij Enter. Podczas wpisywania terminal ukrywa znaki.
2. Przy **Re-enter new password** wpisz je ponownie. W tym formacie PKCS12 klucz i magazyn używają tego samego hasła.
3. W katalogu domowym w folderze `multiparcels-signing` znajdziesz **`multiparcels-upload.p12`**. Zapisz zaszyfrowaną kopię zapasową pliku poza komputerem. Zachowaj też alias `upload` i hasło w menedżerze haseł. GitHub nie pozwoli odczytać sekretu po jego zapisaniu.

## 4. Sprawdź plik i zapisz odcisk

W tym samym katalogu wykonaj polecenie i podaj hasło do magazynu.

```text
keytool -list -v -keystore multiparcels-upload.p12 -storetype PKCS12 -alias upload
```

Sprawdź, czy widzisz **`PrivateKeyEntry`**. Zapisz odcisk **SHA256** certyfikatu. Przy pierwszym wydaniu porównasz go z Play Console po wgraniu AAB. Przy aktualizacji musi już odpowiadać sekcji **Upload key certificate**. Sekcja **App signing key certificate** dotyczy klucza Google. Jeśli odciski klucza przesyłania się różnią, wstrzymaj zmianę sekretów.

Jeśli masz już własny plik `.p12`, a nie pamiętasz aliasu, pomiń `-alias upload` w tym poleceniu. Narzędzie wypisze wszystkie wpisy w magazynie. Wybierz ten z pasującym odciskiem i kluczem prywatnym.

## 5. Dodaj cztery sekrety w GitHub Actions

**Chroń plik, jego Base64 i hasło.** Base64 to odwracalny zapis pliku. Zachowaj te dane wyłącznie w prywatnym magazynie i w sekretach repozytorium. Poniższe polecenia przekazują plik bez wyświetlania jego treści. Do ustawienia sekretów potrzebujesz uprawnień do zarządzania nimi w tym repozytorium.

1. W tym samym terminalu zaloguj się przez przeglądarkę. Sprawdź konto i listę nazw już ustawionych sekretów. Polecenie `gh secret set` zastępuje istniejącą wartość.

   ```text
   gh auth login --hostname github.com --web --git-protocol https
   ```

   ```text
   gh auth status --hostname github.com
   gh secret list --repo miho120/My-Multi-Parcels
   ```

2. Ustaw alias i oba hasła. Pierwsze polecenie zapisze `upload`. Dwa kolejne uruchamiaj **pojedynczo**. Za każdym razem na pytanie o wartość wklej to samo hasło z kroku 3. Wpisywanie hasła w ukrytym polu chroni je przed zapisaniem w historii poleceń.

   ```text
   gh secret set ANDROID_UPLOAD_KEY_ALIAS --body upload --repo miho120/My-Multi-Parcels
   ```

   ```text
   gh secret set ANDROID_UPLOAD_STORE_PASSWORD --repo miho120/My-Multi-Parcels
   ```

   ```text
   gh secret set ANDROID_UPLOAD_KEY_PASSWORD --repo miho120/My-Multi-Parcels
   ```

3. Wyślij zawartość pliku jako czwarty sekret. Wybierz **jedno** polecenie odpowiednie dla systemu. GitHub Actions odtworzy z niego tymczasowy plik o nazwie `upload.p12`. Nazwa lokalnego pliku może być inna.

   **macOS lub Linux**

   ```bash
   test -s multiparcels-upload.p12 && base64 < multiparcels-upload.p12 | tr -d '\r\n' | gh secret set ANDROID_UPLOAD_KEYSTORE_BASE64 --repo miho120/My-Multi-Parcels
   ```

   **Windows PowerShell**

   ```powershell
   [Convert]::ToBase64String([IO.File]::ReadAllBytes((Resolve-Path .\multiparcels-upload.p12).Path)) | gh secret set ANDROID_UPLOAD_KEYSTORE_BASE64 --repo miho120/My-Multi-Parcels
   ```

4. Otwórz [Settings → Secrets and variables → Actions → Secrets](https://github.com/miho120/My-Multi-Parcels/settings/secrets/actions). Pod **Repository secrets** sprawdź cztery nazwy.

   | Sekret | Co zawiera |
   | --- | --- |
   | `ANDROID_UPLOAD_KEY_ALIAS` | Alias klucza, w tym przykładzie `upload` |
   | `ANDROID_UPLOAD_STORE_PASSWORD` | Hasło do magazynu |
   | `ANDROID_UPLOAD_KEY_PASSWORD` | Hasło do klucza, w tym przykładzie to samo hasło |
   | `ANDROID_UPLOAD_KEYSTORE_BASE64` | Zawartość całego pliku `.p12` w Base64 w jednej linii |

   Zmienna `ANDROID_UPLOAD_KEYSTORE` powstaje automatycznie na serwerze GitHub Actions. Dostęp do zmian w `main` i plikach workflow ogranicz do osób uprawnionych do wydawania aplikacji.

## 6. Sprawdź podpisany pakiet

1. Przy pierwszej konfiguracji pozostaw `GOOGLE_PLAY_ENABLED` wyłączone. W [Actions → Android](https://github.com/miho120/My-Multi-Parcels/actions/workflows/android.yml) wybierz **Run workflow → Branch: main → Run workflow**. Uruchom nowy przebieg po zapisaniu wszystkich sekretów.
2. Po sukcesie otwórz **Artifacts → android-release**, pobierz ZIP i rozpakuj. Znajdziesz w nim `app-release.aab`. Etap **Pakiet AAB** w [workflow](../../.github/workflows/android.yml) sprawdza podpis narzędziem `jarsigner`.
3. W terminalu w katalogu z rozpakowanym plikiem sprawdź podpis i porównaj odcisk certyfikatu **SHA256** z krokiem 4.

   ```text
   jarsigner -verify app-release.aab
   keytool -printcert -jarfile app-release.aab
   ```

   Oczekuj `jar verified.` oraz zgodnego odcisku certyfikatu. Ostrzeżenie o samopodpisanym certyfikacie jest typowe dla własnego klucza przesyłania.

4. Wróć do [kroku 3 konfiguracji Google Play](README.md#3-wgraj-pierwszy-pakiet). Po pierwszym wgraniu AAB sprawdź ponownie **Upload key certificate** w Play Console.

## Gdy coś nie działa

| Objaw | Co sprawdzić |
| --- | --- |
| Brak `keytool` | Zainstaluj pełny JDK, otwórz ponownie terminal i sprawdź, czy folder `bin` z JDK jest w `PATH`. |
| `Alias <upload> already exists` | W magazynie jest już taki klucz. Przejdź do kroku 4 i sprawdź odcisk. |
| `android-unsigned` | Sprawdź gałąź `main`, nazwę `ANDROID_UPLOAD_KEYSTORE_BASE64` i sekcję **Repository secrets**. Uruchom nowy przebieg. |
| `base64: invalid input` | Powtórz polecenie dla swojego systemu z katalogu, w którym jest plik. Do sekretu trafić ma pojedyncza linia Base64. |
| Błąd hasła lub aliasu | Sprawdź klucz poleceniem z kroku 4 i ponownie ustaw oba hasła oraz właściwy alias. |
| Google zgłasza błędny klucz | Porównaj odciski certyfikatów z kroków 4 i 6 z **Upload key certificate** dla `pl.homelabs.multiparcels`. |

[Dokumentacja podpisywania aplikacji na Androida](https://developer.android.com/studio/publish/app-signing) · [Sekrety GitHub Actions](https://docs.github.com/actions/security-guides/using-secrets-in-github-actions)
