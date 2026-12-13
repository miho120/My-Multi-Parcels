# ParcelBridge

Aplikacja Android używa tych samych bibliotek Swift `ParcelKit` i `ParcelAppCore` co iOS. Pakiet w tym katalogu dodaje do nich interfejs [poleceń JSON](../CONTRACT.md). Każde wywołanie `NativeBridge.request` w Kotlinie przekazuje bajty UTF-8 do `parcel_jni.c`. Wątek roboczy czeka na odpowiedź Swift. Nie wolno wywoływać tej metody z wątku interfejsu ani logować przesyłanych danych. Pamięć trwałą szyfruje aplikacja Android.

## Budowanie

Kompilacja wymaga systemu Linux x86_64, JDK 17+, `curl`, `unzip`, `tar`, Pythona 3 i kompilatora C. W CI używamy Ubuntu 24.04. Oba polecenia uruchom z katalogu głównego repozytorium.

```bash
bash android/native/build.sh test
bash android/native/build.sh
```

Pierwsze polecenie uruchamia testy Swift i sprawdza połączenie JVM z kodem Swift, w tym zapis profilu ze znakami Unicode i odseparowanie danych demonstracyjnych. Drugie buduje biblioteki urządzeń i emulatorów Androida 9+ w `android/app/src/main/jniLibs`. Skrypt sprawdza wymagane zależności i wyrównanie segmentów ELF do 16 KiB. Gradle pakuje biblioteki razem z aplikacją. Po zmianach w pakiecie Swift lub w tym katalogu ponownie uruchom budowanie bibliotek przed kompilacją w Gradle.

* Przy pierwszym uruchomieniu skrypt pobiera brakujące narzędzia z serwerów Swift i Google, sprawdza SHA-256 pobranych archiwów i rozpakowuje je w pamięci podręcznej. Wymaga około 9 GB wolnego miejsca oprócz Android SDK i Gradle.
* Skrypt używa Swift 6.4.3, [Swift SDK for Android](https://www.swift.org/documentation/articles/swift-sdk-for-android-getting-started.html) w tej samej wersji i [Android NDK r30](https://developer.android.com/ndk/downloads). Uwzględnia zgodne instalacje Swift w `PATH` oraz NDK w `ANDROID_NDK_HOME`. Lokalizację pamięci podręcznej można ustawić w `PARCEL_SWIFT_HOME`.
* Domyślnie budowane są `arm64-v8a` i `x86_64`. Do testu na samym emulatorze wystarczy `ANDROID_ABIS=x86_64 bash android/native/build.sh`. Wersja dla Google Play wymaga obu architektur.

## Kontrola APK i sieci

Po `assembleDebug` można sprawdzić również gotowy pakiet. Test obejmuje biblioteki dostarczone przez pozostałe zależności Gradle.

```bash
python3 android/native/verify_apk.py android/app/build/outputs/apk/debug/app-debug.apk
```

Android nie wymusza ustawienia `usesCleartextTraffic` dla wszystkich natywnych stosów HTTP. Dlatego `AndroidHTTPS` sprawdza każdą próbę wysłania żądania, w tym przekierowania. Dopuszcza wyłącznie HTTPS. [FoundationNetworking 6.4.3](https://github.com/swiftlang/swift-corelibs-foundation/blob/swift-6.4.3-RELEASE/Sources/FoundationNetworking/URLSession/libcurl/EasyHandle.swift) szuka certyfikatów systemowych w `/apex/com.android.conscrypt/cacerts`, następnie w `/system/etc/security/cacerts`. Wywołania z wymuszoną przez środowisko zmianą magazynu certyfikatów są odrzucane.

Testy w `RuntimeTest.kt` sprawdzają na urządzeniu dostęp do katalogu certyfikatów i zgodność czasu odbioru z warszawską strefą czasową Androida. Testy są lokalne. Potwierdzenie działania sesji HTTPS u przewoźnika wymaga próby na urządzeniu z siecią.
