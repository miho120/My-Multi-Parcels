# System wizualny

Wygląd aplikacji i widżetu opiera się na jednej zasadzie: **kolor niesie znaczenie, nie dekorację**.
Punktem wyjścia była analiza aplikacji mobilnej Linear (zrzuty ze sklepu App Store i arkusze stylów linear.app);
poniżej — co z niej wynika i jak przełożyło się na własny system, dopasowany do paczek.

Aplikacja w symulatorze (lista odbieranych, lista wysłanych, szczegóły paczki):

![Aplikacja — motyw ciemny](design/app-dark.png)
![Aplikacja — motyw jasny](design/app-light.png)

Makieta, od której zaczął się projekt:

![Makieta — motyw ciemny](design/mock-dark.png)
![Makieta — motyw jasny](design/mock-light.png)

*Makiety (HTML) użyte do sprawdzenia systemu w obu motywach przed przeniesieniem do SwiftUI.*

## Co widać w Linear

- **Prawie monochromatyczna baza.** Tło `#171718`, wypełnienia kontrolek `#242424–#282828`, tekst w czterech
  stopniach szarości (`#f1f1f1` → `#a2a2a2` → `#7e7e7e` → `#656565`). Jeden akcent (indygo `#7885fe`).
- **Kolor tylko dla znaczenia**: zielony, żółty i czerwony pojawiają się wyłącznie przy statusach.
- **Gęste, płaskie listy** bez kart: wiersz to ikona statusu, tytuł i drobne metadane; sekcje mają małe, szare
  nagłówki z licznikiem.
- **Zakładki tekstowe** z wypełnieniem dla zaznaczonej i licznikami; **chipy właściwości** zamiast tabel.
- **Drobna linia identyfikatora** (np. `ENG-123`) nad dużym tytułem na ekranie szczegółów.
- **Główny przycisk w odwróconym kontraście** (jasny na ciemnym tle), reszta kontrolek — ciche wypełnienia.
- Hierarchię buduje **grubość i kolor tekstu**, nie rozmiar; promienie 8–16 pt, linie włosowe.

## Własny system

System nie kopiuje Linear — bierze zasady i dopasowuje je do tego, co w paczkach ważne: *czy muszę coś zrobić*,
*kiedy przyjdzie* i *od kogo / którym przewoźnikiem*.

### Kolory

| Rola | Jasny | Ciemny |
|---|---|---|
| Tło ekranu | `#FFFFFF` | `#141415` |
| Wyniesiona powierzchnia (karta kodu, grupy ustawień) | `#F6F6F7` | `#1C1C1E` |
| Wypełnienie kontrolek | `#EFEFF1` | `#252527` |
| Tekst: główny / drugi / trzeci / czwarty | `#1A1B1E` `#54565D` `#7E8088` `#A3A5AC` | `#F3F3F4` `#A5A6AB` `#7B7C82` `#5F6066` |
| Akcent, „w drodze” | `#535ED6` | `#7C86FA` |
| „Wymaga działania” (odbierz / nadaj) | `#E9AE1F` | `#F0C04A` |
| Gotowe | `#1E9A5A` | `#4FB886` |
| Problem | `#D8434A` | `#EC5E5E` |

Definicje: `ios/Shared/Design/Tokens.swift` (`DS`, `DSFont`) — wspólne dla aplikacji i widżetu.

### Barwy przewoźników jako akcent

Jedynym mocnym kolorem w wierszu jest **znak przewoźnika**: prawdziwy znak marki w kwadracie o stałym rozmiarze
i zaokrągleniu (`CarrierIcon`, zasoby `icon-<przewoźnik>` z `tools/make_carrier_icons.py`) — sam znak graficzny
tam, gdzie marka go ma (InPost, DPD, UPS, Poczta, ORLEN), w pozostałych logotyp na jej tle (DHL, FedEx, GLS,
Allegro). Kwadrat jest równy dla wszystkich marek i czytelny w rozmiarze 18–46 pt, więc lista zostaje równa mimo
logotypów o różnych proporcjach. Ten sam znak jest na liście paczek, w szczegółach, w widżecie i w zakładce
„Konta”. Na ekranie szczegółów barwa marki wraca jeszcze w cienkiej kresce przy linii identyfikatora, a pełny,
szeroki logotyp zostaje tam, gdzie potwierdza tożsamość (pełnoekranowy kod odbioru).

Gdy zasobu brak („inny przewoźnik”), jego miejsce zajmuje kafelek w barwie marki z krótkim kodem albo symbolem
paczki (`CarrierTile`).

### Ikona aplikacji

Biała pinezka z wyciętą paczką na tle w kolorze akcentu i bursztynowa kropka w rogu. Znaczy to samo, co
aplikacja robi najlepiej: paczka czeka w punkcie po drodze i aplikacja o niej przypomina. Bursztyn jest tu
w swoim znaczeniu z listy (stan „do odbioru”). Źródło: `tools/assets/icon.svg`; ikonę i znak `AppMark` (ekran
blokady, samouczek, „O aplikacji”) renderuje `python3 tools/make_app_icon.py`. Grafiki do App Store i strona
biorą ikonę z tych samych plików.

Ikona ma trzy warianty, które iOS wybiera według ustawienia ikon na ekranie początkowym: podstawowy (tło
indygo), ciemny (grafitowe tło, ta sama biała pinezka i bursztynowa kropka) i tonowany (skala szarości, kolor
nadaje system). Rysunek jest jeden, warianty różnią się tylko kolorami z tabeli w `make_app_icon.py`.

### Znak statusu

Własny glif zamiast kolorowych pigułek: **pierścień wypełniany jak wykres postępu**.

| Stan | Znak |
|---|---|
| utworzona | przerywany pierścień |
| w drodze / w doręczeniu | pierścień z wycinkiem ⅓ / ⅔ (indygo) |
| do odbioru | pełne koło z strzałką w dół (bursztyn) — jedyny stan, który woła o działanie |
| doręczona | pełne koło z ptaszkiem (zieleń) |
| problem | pełne koło z wykrzyknikiem (czerwień) |
| zwrot / anulowana | szary pierścień z symbolem |

Dla paczek **wysłanych** znaczenie odwraca się tam, gdzie odwraca się rola: „do nadania” jest bursztynowe
(strzałka w górę — Twoja kolej), a „czeka na odbiorcę” to prawie pełny wycinek (już nie Twoja sprawa).

### Układ

- **Lista**: płaskie wiersze w dwóch liniach (nazwa + znacznik numeru; znak statusu, status · termin, kod),
  pogrupowane według statusu; zakładki tekstowe „Odbierane | Wysłane”, pod nimi chipy zakresu i numerów.
  Druga linia nie powtarza się: gdy termin mówi wszystko („Odbierz dziś do 12:57”, „Do nadania”,
  „Doręczona wczoraj”), nazwa statusu znika. Kod odbioru nigdy nie jest ucinany. Termin dostawy paczki w drodze
  stoi po prawej, w miejscu kodu, jako etykieta z ikoną kalendarza: wypełniona (`fill`) dla terminu od przewoźnika,
  z samym obrysem (`lineStrong`) i dopiskiem „Szac.” dla szacunku aplikacji; kod ma pierwszeństwo, a po wyłączeniu
  etykiety w ustawieniach termin wraca do linii statusu („status · termin”). Nieprzeczytana zmiana to
  znaczek na rogu znaku przewoźnika (nie kropka przy nazwie — ta należy do numeru telefonu).
- **Pasek czasu na odbiór**: paczka czekająca w punkcie z terminem ma pod drugą linią wiersza pasek
  o wysokości 3 pt na torze `fillStrong` (w szczegółach 4 pt, pod terminem na karcie odbioru). Wypełnienie to
  czas, który został, liczony od wstawienia paczki do terminu, więc pasek skraca się do zera. Kolor to płynna
  skala `green` → `amber` → `red` (`PickupCountdown.heat`): zielony tuż po wstawieniu, bursztynowy, gdy zostaje
  doba (wtedy termin obok robi się czerwony), czerwony przy samym terminie. Skala trzyma się zegara, a nie
  długości okna, więc czerwień zawsze znaczy „zostały godziny”. Mieszanie idzie w dwóch odcinkach, żeby środek
  był czystym bursztynem. Po terminie zostaje sam tor w przygaszonej czerwieni. Pasek przelicza się co minutę i jest ukryty przed VoiceOver, bo termin
  stoi obok słowami. Paczki nadane (czeka odbiorca) i paczki bez terminu paska nie mają.
- **Szczegóły**: linia identyfikatora (przewoźnik · numer, krój o stałej szerokości), znak z tytułem, chipy
  właściwości, karta kodu albo terminu na wyniesionej powierzchni, czteroodcinkowy pasek etapów, oś czasu,
  dane w wierszach „etykieta — wartość”.
- **Ustawienia i formularze**: grupy na wyniesionej powierzchni, spokojne ikony, przełączniki w kolorze akcentu.
- **Nawigacja**: natywne paski iOS 26 (szklane przyciski, pływający pasek zakładek) — bez własnych imitacji.
  Chrom jest neutralny: ikony pasków, „Anuluj”/„Zapisz” i wartości w menu mają kolor tekstu. Akcent zostaje
  dla znaczeń — „w drodze”, nieprzeczytana zmiana, włączony przełącznik.
- **Widżet**: te same klocki (znak przewoźnika, znak statusu, znacznik numeru) na tym samym tle.
- **Szerokie ekrany** (iPad, otwarty iPhone Duo): o układzie decyduje szerokość okna, nigdy rodzaj urządzenia
  ani orientacja (`ios/App/Design/Layout.swift`). Od 700 pt przy regularnej klasie szerokości lista i szczegóły
  stoją obok siebie w systemowym `NavigationSplitView` — zaznaczona paczka ma wypełnione tło wiersza, a gdy nic
  nie jest wybrane, po prawej jest spokojna podpowiedź. Ustawienia działają tak samo: menu po lewej, strona
  po prawej. Poniżej 700 pt (telefon, zamknięty Duo, wąskie okno iPada) zostaje układ telefonu z przejściem
  wiersz → szczegóły. Formularze i listy nie rozciągają się na całą szerokość: treść trzyma kolumnę 680 pt.
  Szczegóły paczki od 760 pt dzielą się na dwie kolumny — po lewej to, po co się przychodzi (kod, termin, etapy,
  działania), po prawej kontekst (mapa, historia, dane). Pełnoekranowy kod odbioru w poziomie układa kod QR
  i cyfry obok siebie. Paski zostają systemowe: na iPadzie pasek zakładek jest u góry. Na iPhonie Duo system
  stawia paski pionowo przy krawędzi (godzina, przyciski, pasek kart z samymi ikonami) - na ekranie zewnętrznym
  zawsze, na wewnętrznym w poziomie - więc treść ma tam o ok. 80 pt mniej szerokości niż ekran. Dlatego
  przyciski na karcie odbioru same rezygnują z ikon, gdy napisy by się nie zmieściły.

### Ruch

Zostały animacje, które coś tłumaczą: przejście wiersz → szczegóły, przetasowanie listy po zmianie filtrów,
liczniki, kaskada osi czasu, przelot kamery nad trasą, konfetti po doręczeniu. Zniknęły gradienty, poświaty
i barwione karty. „Ogranicz ruch” (systemowe albo z ustawień aplikacji) wyłącza wszystko.
