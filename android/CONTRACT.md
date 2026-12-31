# Android and ParcelBridge

`ParcelApplication.execute` in Kotlin serializes calls on an IO worker. Each call to
`NativeBridge.request` exchanges UTF-8 JSON bytes. Arguments go at the top level
alongside `op`, `lang` (language code) and `pro` (the entitlement from Play).
All timestamps are Unix milliseconds.

Each valid request returns a full snapshot and optional command-specific fields.
A command error sets `error` to a user-facing message. A Pro boundary also sets
`paywall`. If `fatal` is true the private data could not be restored or the
message could not be decoded. Keep the existing file intact and stop using the
session until initialization succeeds.

`state` contains opaque base64 including account secrets. When it appears, Kotlin
encrypts it with Android Keystore and writes it atomically under `noBackupFilesDir`
before exposing the snapshot. Never log bridge messages. Use `export` for the
separate configuration file compatible with iOS.

## Live refresh progress

While the parcel list, account list or carrier onboarding step is visible, Android
can read `NativeBridge.refreshProgress()` on a separate worker. It returns a tiny
UTF-8 object with `total`, `completed` and `accounts` (active account IDs), or
`{}` when idle. One unit is an integration or a manually tracked parcel. This
read uses an in-memory copy and does not send a request or consume alerts. It
remains available between WebView handoffs. Do not store or log its contents.

## Snapshot

Optional fields are marked with `?`. Arrays are marked with `[]`.

| Keys | Value |
|---|---|
| `demo`, `pro`, `canAddProfile`, `canAddPlace` | Boolean values |
| `lastRefresh?`, `badge`, `accountsBadge`, `hiddenCount` | Refresh time and counts |
| `settings`, `prefs`, `search` | [AppSettings and ListPreferences](../shared/ParcelKit/Sources/ParcelAppCore/Models/AppModels.swift), plus local `settings.boostBrightness` and search text |
| `configuredKeys` | Boolean fields `dhl`, `ups`, `fedex` for complete credentials |
| `savedKeyFields` | Boolean presence flags for each `apiKeys` field, including incomplete legacy pairs. Stored values stay private. |
| `profiles[]` | id, phone, alias, displayName, colorHex, isEnabled, notifications, canUse, canAddIntegration |
| `accounts[]` | id, carrier, profileID, login, isEnabled, state, statusText, count, canUse, lastError?, lastSuccess? |
| `places[]` | id, name, label?, lat, lon, radius, canUse |
| `log[]` | id, date, carrier?, title, message, isError, durationMs |
| `notifications[]` | Immediate alert with id, title, body, subtitle?, parcelID? |
| `reminders[]`, `regions[]` | Same alert fields with fireDate for deadlines or lat, lon, radius for geofences |
| `sections[]` | id, title, collapsed, rows[] containing parcel IDs |
| `scopeCounts`, `directionCounts` | Count by enum value |
| `parcels[]` | All parcels, including hidden and sent, each with fields listed below |
| `activeLockerID?` | Parcel ID whose remote opening still needs attention |

Each parcel includes id, carrier, carrierName, title, number, status, statusText,
direction, stage, manual, hidden, unread, urgent, notifications, profileID?,
timeText?, etaLabel?, deadline?, deadlineText?, countdownStart?, fraction?, heat?,
code?, qr?, barcode?, codeLabel, point?, address?, lat?, lon?, hint?, url?, canOpen,
needsCarrierSite and summary?. Nested lists are `tags` (id, name, colorHex),
`facts` (label, value), `timeline` (title, detail?, summary?, original?, status?, place?, day?, time?)
and `route` (name, lat, lon, role). The bridge localizes history on every snapshot.
`summary` selects an Android translation for a known carrier message (`received`,
`temporaryLocker`, `withCourier`). Show `original` only when the user expands
that event. One known stop is enough for the route map.

`barcode` is the exact Code 128 payload supplied by Pocztex for an active
recipient pickup. Render it separately from the six-digit `code`. Never derive
it from a PIN or present it as a QR code.

`compartmentLabel` gives the localized total for an InPost compartment with several
parcels. When present, `startsCompartment` and `endsCompartment` mark the visible
group boundaries in section order. A filtered group can have both on one row.
The total still covers the entire compartment.

`routeQueries` contains up to 12 pending city and country names when the route map
is enabled outside demo mode. Resolve only the open parcel's queries using the
system geocoder. The bridge checks answers against the current parcel before
saving them. Omit failed requests so a later lookup can retry.

Use the raw enum values from [Carrier](../shared/ParcelKit/Sources/ParcelKit/Models/Carrier.swift)
and [Parcel](../shared/ParcelKit/Sources/ParcelKit/Models/Parcel.swift).
Notification overrides are `inherit`, `on` or `off`.

## Commands

Each command below starts with the `op` value, followed by any other root keys.
When an item is created, its ID is returned in `resultID`.

| Area | Requests |
|---|---|
| Lifecycle | `init state?` once at process start, `snapshot`, `demo`, `exitDemo`, `erase` |
| Data | `export` returns the JSON string `config`, `import config`, `clearLog` |
| Options | `settings`, `prefs`, `apiKeys` accept only the fields to change at the root. API key names are dhlAPIKey, upsClientID, upsClientSecret, fedexClientID, fedexClientSecret |
| Route | `routePlaces id results` with an array of `{query, name, lat, lon}` or `{query, missing: true}` |
| Places | `savePlace id? name label? lat lon radius`, `removePlace id` |
| Profiles | `addProfile phone alias colorHex? notifications?`, `editProfile id phone? alias? colorHex? notifications?`, `enableProfile id enabled`, `deleteProfile id` |
| Integrations | `enableAccount id enabled`, `removeAccount id`, `refreshAccount id` |
| Refresh | `refresh reason?` with manual, appOpened, background, foreground or shortcut, `refreshParcel id` |
| Add | `detect number` returns `candidates[]`, `addParcel carrier number direction name? profileID?` |
| Edit | `removeParcel id`, `assign id profileID?`, `rename id name`, `hide id hidden`, `parcelNotifications id notifications` |
| List | `search text`, `toggleSection id`, `clearFilters`, `seen id`, `seenAll` |

### Sign-in and tracking

`loginBegin profileID carrier accountID?` returns `login` with an ephemeral id,
startURL?, callbackPrefix?, cookieName? and cookieDomain?. Pass this attempt ID
to `loginSMS id`, `loginConfirm id code`, `loginWeb id url`, `loginCookie id cookie`
(raw value) or `loginCancel id`. Successful completion returns `accountID`.
Refresh the account separately.

`webCapture` in a snapshot requests foreground WebView tracking. It contains id,
pageURL, responseMarker and timeout in seconds. Call `webResult id status body`
with the UTF-8 response text or `webResult id unavailable` with unavailable set
to true. The response can contain the next request.

### Sharing

`share id includesPickupCode includesPhone` returns link, text, file (UTF-8
.mmparcel string), fileName, hasCode, hasQR and hasPhone. The carrier QR can
itself contain the phone number, so it requires both opt-ins. `previewParcel text`
returns `preview` with carrier, number, name? and phone?. `importParcel text`
accepts the same link, message or file contents after confirmation.

### Reminders and remote opening

At a geofence event, match the request ID against the latest snapshot. Android
hashes the region kind, coordinates and radius so the same place still matches
when the language, date or list of waiting parcels has changed.
`due date id?` revalidates the current pickup reminders at the original planned
time and returns `due[]`. Display only these fresh notifications.

`openLocker id confirmed lat lon accuracy date` requires explicit confirmation
and a fresh device location. `reopenLocker id confirmed lat lon accuracy date`
requires the same checks, the original session and carrier permission.
`closeLocker id` checks the door after the user closes it. `lockerStatus id`
reads the latest state from the automatic door watcher. These commands return
`locker` with phase (open, checkingClosed, notClosed, finished or failed),
canReopen, message?, position? and name?. `leaveLocker id` releases only a
matching notClosed, finished or failed session and omits `locker`. All locker
commands are disabled in demo mode.
