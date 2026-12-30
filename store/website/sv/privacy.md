# Multi Parcels - Integritetspolicy

Senast ändrad 2026-12-30

## Kort sagt

Appen har ingen egen server eller reklam. Utvecklaren har inte tillgång till dina paket. Apple hanterar betalningar och appen kontrollerar åtkomst till Pro på enheten via StoreKit.

## Det här stannar på telefonen

Enheten sparar telefonnummer, pakethistorik, inställningar samt namn och koordinater för sparade platser.

Sessioner och API-nycklar lagras i iOS-nyckelringen. De ingår krypterade i iCloud och exporterade filer bara om du aktiverar krypterad säkerhetskopiering. Spara lösenordet eller återställningsnyckeln. Utvecklaren kan inte låsa upp kopian.

## iCloud

Om du låter synkroniseringen vara på hamnar dina nummer, deras namn, inställningar, listan över konton och paket som du har lagt till manuellt i ditt privata iCloud. Det är ditt Apple-konto - appens utvecklare kommer inte åt det. Synkroniseringen stänger du av i appens inställningar.

## Anslutningar till transportörer

För att visa dina paket ansluter appen direkt till tjänsterna hos de transportörer som du loggar in hos eller vars spårningsnummer du anger. Dit skickas samma uppgifter som du anger i deras egna appar: telefonnummer eller e-postadress, koden från SMS och spårningsnummer.

Varje transportör behandlar uppgifterna enligt sin egen integritetspolicy.

## Plats

Tillåt notiser och exakt plats för påminnelser vid ombud och sparade platser. Åtkomsten ”Alltid” är valfri. Systemet upptäcker ankomsten på enheten. Fjärröppning av ett fack kräver också platsåtkomst.

Undantag: när du fjärröppnar en lucka skickas din position till transportören, eftersom transportörens tjänst kräver det.

## Kartor

Apple Kartor får den sökta adressen eller nålens position och ortsnamn längs paketets rutt. Appen skickar inte med spårningsnumret eller ditt namn på platsen.

När du startar navigering till ett utlämningsställe går dess adress till den kartapp du väljer.

## Notiser och Face ID

Notiserna skapas på telefonen - appen har ingen notisserver.

Face ID och Touch ID kontrolleras av iOS. Appen får bara svaret: ja eller nej.

## Dela paket

När du delar ett paket väljer du själv vem du skickar det till och hur. Meddelandet innehåller uppgifterna om just det paketet. Hämtkoden och ditt telefonnummer följer bara med om du markerar det.

## Diagnostik

Diagnostikrapporten skapas på telefonen och lämnar den bara om du själv skickar den till någon. Telefonnummer och koder är dolda i den.

MetricKit ger prestandadata på enheten. Om du tillåter delning av analysdata i systeminställningarna kan Apple dela användningsstatistik och kraschrapporter med utvecklaren. Om du skriver till oss får vi din e-postadress och ditt meddelande för att kunna svara.

## Radera data

Radera appen, så försvinner uppgifterna från telefonen. Kopian i iCloud raderar du i iCloud-inställningarna. Konton hos transportörer är fristående - dem raderar du hos transportören.

## Ändringar

När något ändras kommer en ny version med nytt datum på den här sidan.

## Kontakt

[hello@home-labs.pl](mailto:hello@home-labs.pl)

[Integritetspolicy](privacy.md) · [Hjälp](support.md) · [Apple EULA](https://www.apple.com/legal/internet-services/itunes/dev/stdeula/)
