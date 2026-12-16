# Szacowany termin odbioru w Polsce

Pierwszeństwo ma termin podany przez przewoźnika. Gdy go brakuje, iOS i Android
mogą pokazać szacowany termin dla przesyłki krajowej oczekującej na odbiór w punkcie
lub automacie. Na liście i w szczegółach paczki pasek pokazuje, ile czasu zostało.
Jeśli znamy tylko dzień, skala paska obejmuje cały ten dzień w Polsce. Punkt może
zamknąć się wcześniej. Po upływie szacunku pasek znika, a aplikacja podpowiada
„Sprawdź termin u przewoźnika”. Szacunek nie zmienia `pickupDeadline`, statusu paczki,
powiadomień ani dostępności zdalnego otwierania.

| Przewoźnik i źródło | Punkt obsługiwany przez pracownika | Automat |
| --- | --- | --- |
| [GLS, rozdz. VIII ust. 3](https://gls-group.com/PL/pl/regulamin/) | 7 dni kalendarzowych | 72 godz. |
| [DPD Pickup, FAQ](https://www.dpd.com/pl/pl/najczesciej-zadawane-pytania-faq/) | 2 dni robocze | 2 dni robocze |
| [DHL, § 12 ust. 4](https://www.dhl.com/content/dam/dhl/local/pl/dhl-ecommerce/documents/pdf/pl-ecommerce-polska-regulamin-swiadczenia-krajowych-uslug.pdf#page=4) | co najmniej 2 dni robocze, wliczając soboty | jak w punkcie |
| [ORLEN Paczka, § 6 ust. 3](https://www.orlenpaczka.pl/wp-content/uploads/2026/03/Regulamin-swiadczenia-klientom-indywidualnym-uslug-pocztowych-przez-ORLEN-Paczka-sp.zo_.o.-obowiazuje-od-16-marca-2026-r..pdf#page=9) | 3 dni robocze | 72 godz. |
| [InPost, § 9 ust. 2 i 4](https://inpost.pl/sites/default/files/docs/regulaminy/regulamin-uslugi-inpost-paczkomatr-247-obowiazujacy-od-10112026-2417206.pdf#page=13) | 72 godz. w POP | standardowo 48 godz. |
| [Pocztex, § 26 ust. 2–3 i § 27 ust. 2, 6](https://www.pocztex.pl/jowisz/uploads/2026/11/Regulamin-swiadczenia-uslugi-Pocztex-dla-klienta-detalicznego.pdf#page=18) | 3 dni kalendarzowe w punkcie partnerskim (PUDO), 7 w placówce pocztowej | 72 godz. |
| [Allegro One, zasady Allegro Delivery](https://allegro.pl/pomoc/dla-kupujacych/metody-dostawy/program-dostaw-allegro-delivery-informacje-dla-kupujacych-Bvw1bwrMmIz#ile-masz-czasu-na-odebranie-przesylki) | One Punkt – 2 dni robocze | One Box – 2 dni kalendarzowe |

[PickupEstimate](../shared/ParcelKit/Sources/ParcelAppCore/List/PickupEstimate.swift)
liczy czas od umieszczenia paczki w punkcie, a gdy tej daty brakuje, od pierwszego
zdarzenia w bieżącym okresie oczekiwania na odbiór lub od zmiany statusu. Dni liczymy
od następnego dnia w strefie `Europe/Warsaw`. Dni robocze pomijają polskie święta
i weekendy z wyjątkiem sobót w DHL. Godzinę pokazujemy tylko dla okresów podanych
w godzinach. W Allegro stosujemy regułę wyłącznie przy nazwie zawierającej „One Punkt”
lub „One Box”. Placówkę pocztową Pocztex rozpoznajemy po nazwie.

Termin w wiadomości przewoźnika może się różnić ze względu na czas wysłania
powiadomienia, godziny otwarcia, przedłużenie odbioru lub warunki konkretnej usługi.
Przykładowo InPost przewiduje 72 godziny dla automatów o ograniczonej dostępności.
