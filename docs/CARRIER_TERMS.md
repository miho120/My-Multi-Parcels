# Potwierdzenie przy łączeniu konta

Wersja 1 oświadczenia w Multi Parcels z 14 grudnia 2026 r.

> Potwierdzam, że znam regulamin dostawcy i mam prawo korzystać z tego konta. Chcę połączyć je z Multi Parcels.

Na iOS i Androidzie użytkownik wybiera dostawcę i profil, może otworzyć regulamin, sam włącza potwierdzenie i wybiera „Przejdź do logowania”. Anulowanie zamyka ten ekran. Przy ponownym logowaniu do wcześniej połączonego konta aplikacja nie wymaga powtórzenia oświadczenia. Usunięcie konta i dodanie go od nowa wymaga nowego potwierdzenia.

Po udanym połączeniu lokalny magazyn sesji zawiera nazwę dostawcy, czas rozpoczęcia logowania według zegara urządzenia, wersję oświadczenia Multi Parcels i wskazany adres regulaminu. Odłączenie konta usuwa ten zapis. Eksport konfiguracji go pomija. Zapis nie dokumentuje otwarcia strony, treści dokumentu w danym dniu ani zgody dostawcy.

## Weryfikacja przed wydaniem

Oświadczenie dotyczy decyzji użytkownika. Przed udostępnieniem integracji warto potwierdzić z dostawcą i prawnikiem, czy zakres dostępu jest dopuszczony, w szczególności przy automatycznym odświeżaniu i zdalnym otwieraniu skrytek. Do sprawdzenia są m.in. [InPost Mobile, pkt 5.6–5.7](https://terms.inpost-group.com/terms), [myGLS, pkt 5.2](https://gls-group.com/PL/media/downloads/Regulamin_Aplikacji_PL_09112026.pdf#page=4) i [Allegro, art. 10.10–10.11](https://allegro.pl/regulamin#artykul-10-inne-obowiazki-uzytkownikow).

Obie aplikacje korzystają z [tej samej listy adresów](../shared/ParcelKit/Sources/ParcelAppCore/Refresh/CarrierConnectionNotice.swift). Część dostawców udostępnia katalogi dokumentów. W DPD należy odszukać „Regulamin aplikacji mobilnej DPD Mobile”, w ORLEN Paczce „Regulamin aplikacji mobilnej ORLEN Paczka”, a w myGLS link do regulaminu w stopce. DHL udostępnia dokumenty DHL eCommerce, w tym regulamin usług krajowych odnoszący się do Mój DHL. Przy weryfikacji nie znaleziono osobnego publicznego regulaminu aplikacji DHL.

Przy zmianie zakresu oświadczenia zaktualizuj numer wersji w `CarrierConnectionNotice`, treść obu ekranów, tłumaczenia i ten dokument. Sprawdź na obu platformach dodawanie konta w konfiguracji początkowej i z zakładki Konta, zmianę profilu, anulowanie oraz ponowne logowanie.
