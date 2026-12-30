# Multi Parcels - Zásady ochrany soukromí

Poslední změna 2026-12-30

## Ve zkratce

Aplikace nemá vlastní server ani reklamy. Vývojář nemá k vašim zásilkám přístup. Platby zpracovává Apple a aplikace ověřuje přístup k Pro v zařízení přes StoreKit.

## Co zůstává v telefonu

Telefonní čísla, historie zásilek, nastavení i názvy a souřadnice uložených míst se ukládají do zařízení.

Relace dopravců a klíče API jsou v klíčence iOS. Do iCloudu a exportovaných souborů se přidají šifrovaně jen po zapnutí šifrované zálohy. Uschovejte heslo nebo klíč pro obnovení. Vývojář nemůže zálohu odemknout.

## iCloud

Pokud necháte synchronizaci zapnutou, čísla, jejich názvy, nastavení, seznam účtů a ručně přidané zásilky se ukládají na váš soukromý iCloud. Je to váš účet Apple - vývojář aplikace k němu nemá přístup. Synchronizaci vypnete v nastavení aplikace.

## Spojení s dopravci

Aby aplikace mohla zásilky zobrazit, připojuje se přímo ke službám dopravců, ke kterým se přihlásíte nebo jejichž číslo zásilky zadáte. Dostane se k nim totéž, co zadáváte v jejich vlastních aplikacích: telefonní číslo nebo e-mail, kód z SMS, čísla zásilek.

Každý dopravce zpracovává tyto údaje podle vlastních zásad ochrany soukromí.

## Poloha

Pro připomínky u výdejních a uložených míst povolte oznámení a přesnou polohu. Přístup „Vždy“ je volitelný. Systém rozpozná příchod v zařízení. Polohu vyžaduje i dálkové otevření schránky.

Výjimka: když otevíráte schránku na dálku, vaše poloha se odešle dopravci, protože to jeho služba vyžaduje.

## Mapy

Mapy Apple dostanou hledanou adresu nebo polohu špendlíku a názvy obcí na trase zásilky. Aplikace nepřikládá číslo zásilky ani vlastní název místa.

Když spustíte navigaci k výdejnímu místu, jeho adresa se předá mapové aplikaci, kterou vyberete.

## Oznámení a Face ID

Oznámení vznikají v telefonu - aplikace nemá server pro oznámení.

Face ID a Touch ID ověřuje systém iOS. Aplikace dostane jen odpověď: ano, nebo ne.

## Sdílení zásilky

Když zásilku sdílíte, je jen na vás, komu a jak ji pošlete. Zpráva obsahuje údaje jen o této jedné zásilce. Výdejní kód a vaše telefonní číslo se přiloží, jen když to zvolíte.

## Diagnostika

Diagnostické hlášení vzniká v telefonu a opustí ho, jen když ho někomu pošlete vy. Telefonní čísla a kódy jsou v něm skryté.

MetricKit poskytuje údaje o výkonu v zařízení. Pokud v systému povolíte sdílení analýz, Apple může vývojáři posílat statistiky využití a zprávy o pádech. Když nám napíšete, obdržíme vaši e-mailovou adresu a zprávu, abychom mohli odpovědět.

## Smazání dat

Smažte aplikaci a data z telefonu zmizí. Kopii na iCloudu smažete v nastavení iCloudu. Účty u dopravců jsou samostatné - ty se mažou u dopravce.

## Změny

Když se něco změní, objeví se na této stránce nová verze s novým datem.

## Kontakt

[hello@home-labs.pl](mailto:hello@home-labs.pl)

[Zásady ochrany soukromí](privacy.md) · [Podpora](support.md) · [Apple EULA](https://www.apple.com/legal/internet-services/itunes/dev/stdeula/)
