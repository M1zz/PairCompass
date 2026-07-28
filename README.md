# PairCompass (서로나침반)

A small iOS app for a group of **2 to 4 people** who are trying to find each other:

1. **Coloured arrows that point at each member**, with the distance to each one.
2. **Close-range finding** that switches from GPS to UWB for the last few metres.
3. **Sharing your own position**, gated behind a single toggle.

No routing, no map, no friend list, no login. A group is one 8-character code.

---

## Quick start

```
open PairCompass.xcodeproj
```

Requires **Xcode 16+** (the project uses file-system synchronized groups) and **iOS 17+**.

The app launches in **demo mode**, so it runs in the Simulator with no backend setup.
Tap **가상 그룹으로 먼저 체험하기** and an imaginary group appears: 지훈 (파랑) and
서연 (초록) move around you, each with their own arrow. On the Simulator,
set a location first (Features ▸ Location ▸ Custom Location) or the app falls back to
POSTECH, Pohang.

Things worth trying in the demo:

| | |
|---|---|
| **다이얼 드래그** | The Simulator has no magnetometer, so drag the dial left/right to "turn your body" and watch the arrows hold their targets. |
| **그룹 인원 2~4명** | 그룹 탭 ▸ 데모 ▸ 그룹 인원. Each extra member gets their own colour and their own motion. |
| **근거리 화면** | Pick the **다가오기** scenario. About 85 seconds in, that member closes to a few metres and the close-range finder takes over. |
| **멤버 고정** | Tap a member chip (or a row in 그룹 탭) to pin the readout to that person; unpinned, it follows whoever is closest. |
| **층 감지** | 지훈 is deliberately two floors up, so the chips, the member list and the close-range screen all say 「2개 층 위」 — the department-store case. |

## Switching on real sharing (CloudKit)

1. Select the target ▸ **Signing & Capabilities** ▸ set your Team and change
   `PRODUCT_BUNDLE_IDENTIFIER` to something you own.
2. The **iCloud / CloudKit** capability is already declared in `PairCompass.entitlements`
   with the container `iCloud.$(PRODUCT_BUNDLE_IDENTIFIER)`. Xcode will offer to create
   that container the first time you build; accept it.
3. In the CloudKit Console, no schema work is needed for development — the first
   `publish()` creates the `Beacon` record type automatically. Deploy the schema to
   Production before shipping.
4. Turn **demo mode off** in the 그룹 tab. Every phone must be signed into iCloud.

Record type `Beacon`, one record per seat:

| field | type |
|---|---|
| `groupCode` | String |
| `slot` | Int (1…4) |
| `memberID` | String |
| `displayName` | String |
| `latitude` / `longitude` | Double |
| `horizontalAccuracy` | Double |
| `updatedAt` | Date |
| `pressureKPa` | Double (barometer, for floor detection) |
| `niToken1`…`niToken4` | Bytes (UWB discovery tokens) |

The record name is `beacon-<CODE>-<slot>`, so reading a whole group is four
`recordID` fetches — no queryable index to configure.

## How it works

```
CLLocationManager ──▶ LocationService ──┐
                       (fix + heading)  │
                                        ├─▶ AppModel ──▶ CompassScreen (arrows)
NISession (UWB) ──▶ NearbyRangingService┤      │        └▶ CloseRangeView (last metres)
CMAltimeter ──────▶ AltitudeService ────┘      │           (+ same floor or not)
                                               ├─▶ publish(my beacon)   ┐
                                               └─▶ fetchGroup(4 seats)  ├─ BeaconSyncService
                                                                        ┘  (CloudKit | Demo)
```

### Groups and colours

A group is **four fixed seats**. Joining claims the first free seat (or reclaims your
own by `memberID`), and the seat number decides your colour — 1 주황, 2 파랑, 3 초록,
4 분홍 — so "파란 화살표가 지훈이" is true on everyone's screen without syncing anything.
A seat whose beacon has not been refreshed for 15 minutes is treated as abandoned and
can be reused.

### Pointing

* `Geo.bearing(from:to:)` gives the great-circle bearing to each member.
* `needleAngle = bearing − deviceHeading`, so each arrow is screen-relative.
* `Geo.shortestDelta` keeps the arrows from spinning the long way at the 359°→0° seam;
  the view accumulates an unwrapped angle per member instead of assigning the raw value.
* A haptic tap fires the moment the phone points within 6° of the focused member.

### Same floor or not

A department store breaks a flat compass completely: the person one floor above you
is two metres away on the map and unreachable. GPS altitude cannot help — its vertical
error is 10 to 50 m and it barely works indoors. The **barometer** can: it resolves
centimetres, and a floor is 3.5 m, which is 0.42 hPa.

The catch is that every barometer carries its own fixed offset, so two phones can
disagree by metres while sitting on the same table. Weather is not a problem — it moves
both phones together and cancels out of the difference — but the sensor offset does not.
So the app learns it:

* Each beacon carries `pressureKPa`, and the height gap is
  `8434.5 · ln(myPressure / theirPressure)` — about 8.3 m per hectopascal.
* The offset is measured **only from a UWB reading under 2.5 m**. That is the one
  piece of evidence that actually proves "same height": UWB measures the straight line
  through the building, and floors are 3.5 m apart, so at 2.5 m nobody can be a floor
  away. A map distance proves nothing here, which is the whole point.
* Without UWB there is a manual **높이 맞추기** (swipe a member row) for use while
  standing shoulder to shoulder.
* Until then the readings still work, just with a wider "same floor" band (5 m instead
  of 2 m) and a **보정 전** tag on every number.

Floors are reported as a count at an assumed 3.7 m each, always next to the raw metres,
because atriums and mezzanines make any fixed floor height a guess. The close-range
screen swaps its advice too: "2개 층 올라간 뒤 화살표를 따라가세요" instead of pointing at
a spot on the wrong floor.

### The master switch, and what it costs

The first thing on the first screen is one switch. On, the app is on the air and the
card pulses green; off, publishing, fetching and UWB all stop, my beacon is deleted,
and the whole screen goes greyscale so the state is never ambiguous.

Sharing goes through iCloud, which means the internet — cellular when there is no
Wi-Fi. The polling rate therefore adapts instead of hammering every 4 seconds:

| situation | interval |
|---|---|
| someone within 300 m | 4 s |
| within 2 km | 8 s |
| further | 15 s |
| UWB has a lock (local radio, no data) | 10 s |

A publish additionally waits until you have moved >10 m or 30 s have passed. The 그룹
tab shows the live interval and a rough MB/hour estimate; demo mode uses no network
at all.

### The last few metres

GPS is the wrong tool up close: a ±10 m fix means the bearing to someone 15 m away can
be 40° wrong, and the arrow starts lying exactly when you need it. So:

* Beyond ~15 m the arrow is the GPS bearing, and the readout says
  **"GPS 오차 범위예요"** once the distance drops inside twice the reported accuracy.
* Inside ~15 m `NearbyRangingService` takes over with **NearbyInteraction (UWB)**:
  centimetre-scale distance and a direction vector measured against the phone itself,
  so it needs no compass and no heading correction.
* Discovery tokens ride along in the beacon records. A token identifies one `NISession`,
  so each device publishes one token *per peer seat* (`niToken1`…`niToken4`) and picks up
  the one addressed to its own seat.
* `CloseRangeView` then shows the big arrow, a 0.1 m readout and a haptic tap per metre.
  When UWB reports distance but no direction (the peer is outside the direction cone),
  it says so instead of drawing an arrow it cannot justify.

Requirements for UWB: iPhone 11 or later on both sides, roughly 9 m range, both apps in
the foreground. Anything else falls back to GPS and the app says which one it is using.
It cannot be tested in the Simulator — demo mode fakes the reading instead so the screen
can still be reviewed.

## File map

```
PairCompass/
├── PairCompassApp.swift        app entry, scene-phase start/stop
├── AppModel.swift              group membership, polling loop, derived per-member values
├── Core/
│   ├── Geo.swift               bearing, distance, offset, angle wrapping, labels
│   ├── GroupSlot.swift         the four seats and their colours
│   ├── HeightRelation.swift    barometric floor difference + wording
│   ├── BeaconSnapshot.swift    the shared payload + CKRecord bridging
│   └── PairingCode.swift       code generation, sanitising, formatting
├── Services/
│   ├── LocationService.swift   CLLocationManager wrapper (fix + true heading)
│   ├── AltitudeService.swift   CMAltimeter wrapper (raw pressure)
│   ├── BeaconSyncService.swift transport protocol + error mapping
│   ├── CloudKitSyncService.swift
│   ├── DemoSyncService.swift   imaginary members for the Simulator
│   └── NearbyRangingService.swift  UWB ranging, one NISession per peer seat
└── Views/
    ├── RootView.swift          two tabs, nothing more
    ├── CompassScreen.swift     dial, member chips, readout, status footer
    ├── CompassDial.swift       bezel, ticks, one arrow per member (pure presentation)
    ├── CloseRangeView.swift    the last few metres
    └── GroupScreen.swift       create/join, members, sharing, demo controls
```

## Deliberate limits

* **Foreground only.** No `Always` authorization and no background modes, so the
  arrows update while the app is open. Adding background updates means requesting
  `authorizedAlways` and enabling the Location updates background mode.
* **Polling, not push.** Fetching every 4 s is simpler than a `CKQuerySubscription`
  on a public database and is fine for a handful of people during a meetup.
* **Four people, no more.** Fixed seats are what buy the index-free CloudKit design;
  a fifth member would need a real query.
* **The code is the secret.** Public-database records are readable by anyone who
  knows the record name, so codes are 8 characters from a 31-glyph alphabet
  (~40 bits) and can be rotated from the 그룹 tab at any time.
* **Compass accuracy** degrades near metal and indoors; `heading` falls back to
  magnetic north when true north is unavailable, and the dial reports staleness
  rather than pretending to be certain.
