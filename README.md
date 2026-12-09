# PairCompass (서로나침반)

An iOS app for people who are far apart and want to **face each other**.

1. An arrow points to where each group member is (great-circle bearing, so two
   people following their arrows really are facing each other across the globe).
2. When two people are turned toward each other at the same time, both phones
   respond: the dial lights up and the phone beats softly once a second.
3. A "마주보자" push reaches someone whose app is closed.

No account, no login. A group is one 8-character code, up to four people.

## Quick start

```
open PairCompass.xcodeproj
```

Xcode 16+, iOS 17+, iPhone only. On the first screen tap **혼자 먼저 체험해 보기**:
an imaginary partner about 1,150 km away looks away for 8 s, then faces you for
22 s, every 30 s. In the Simulator there is no magnetometer, so drag the dial to turn.

## How facing works

* Each phone decides locally whether it faces the focused member:
  within 10° counts as facing, it takes 18° to stop (hysteresis against a shaky hand).
* The decision rides on the beacon as `facingMemberID`. A facing phone republishes
  every 4 s, so a record older than 12 s no longer counts as facing.
* Mutual = I face them and their fresh record says they face me.
* Polling is 2 s while anyone faces anyone, 6 s otherwise.
* The days on which a mutual moment happened are counted on the device only
  (`FacingHistory`).

## Privacy by construction

* Positions are snapped to a ~500 m grid (`Geo.blurred`) before they leave the phone,
  and location is requested at 100 m accuracy. Only while another live member is within
  2 km do both sides switch to a ~25 m grid and a 10 m fix, so nearby people can still
  find each other. A receiver tells the grids apart by whether the point sits on the 500 m grid.
* Turning sharing off or leaving deletes the record.

## CloudKit

Public database, container `iCloud.$(PRODUCT_BUNDLE_IDENTIFIER)`.

Record type `Beacon`, one record per seat, named `beacon-<CODE>-<slot>`, so a group
is four `recordID` fetches with no index:

| field | type |
|---|---|
| `groupCode`, `memberID`, `displayName` | String |
| `slot` | Int (1…4) |
| `latitude` / `longitude` | Double (blurred) |
| `updatedAt` | Date |
| `facingMemberID` | String (optional) |

Record type `Poke`, named `poke-<CODE>-<from>-<to>` (`groupCode`, `toSlot` must be
**Queryable** for the subscription; `fromSlot`, `fromName`, `sentAt`). The alert text
comes from `POKE_TITLE` / `POKE_BODY` in `Localizable.xcstrings`.

**Before release, deploy the schema to Production in the CloudKit Console.**

## Store assets

* `scripts/capture_screenshots.sh <UDID> <App>` — launches with
  `-ScreenshotScene mutual|facingMe|aiming|group` in ko and en, saves to `docs/screenshots/raw/`.
* `scripts/make_marketing_screenshots.py` → `docs/screenshots/marketing/<lang>/`
* `scripts/make_creative_assets.py` → `docs/screenshots/creative/<locale>/`
* Support and privacy pages live in `docs/` (GitHub Pages).
