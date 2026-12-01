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
3. Add the **Push Notifications** capability (the `aps-environment` entitlement is
   already in `PairCompass.entitlements`). Without it 콕 찌르기 cannot be received;
   everything else still works.
4. In the CloudKit Console, no schema work is needed for development — the first
   `publish()` creates the `Beacon` record type automatically. `Poke` is the one
   exception: its `groupCode` and `toSlot` fields must be marked **Queryable**, or
   the subscription cannot be created. Deploy the schema to Production before shipping.
5. Turn **demo mode off** in the 그룹 tab. Every phone must be signed into iCloud.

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

Record type `Poke`, one record per direction per group, named
`poke-<CODE>-<from>-<to>`:

| field | type |
|---|---|
| `groupCode` | String (**queryable**) |
| `toSlot` | Int (**queryable**) |
| `fromSlot` | Int |
| `fromName` | String |
| `sentAt` | Date |

These two indexes are the only ones in the app, and they buy the push.

## How it works

```
CLLocationManager ──▶ LocationService ──┐
                       (fix + heading)  │
                                        ├─▶ AppModel ──▶ CompassScreen (arrows)
NISession (UWB) ──▶ NearbyRangingService┤      │        └▶ CloseRangeView (last metres)
CMAltimeter ──────▶ AltitudeService ────┘      │           (+ same floor or not)
                                               ├─▶ publish(my beacon)   ┐
                                               ├─▶ fetchGroup(4 seats)  ├─ BeaconSyncService
                                               └─▶ sendPoke(one member) ┘  (CloudKit | Demo)

APNs ──▶ PushService ──▶ AppModel      the only path that runs with the app closed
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

The dial is three concentric rings that never touch — ticks at .42 of the diameter,
`북 동 남 서` at .36, and the arrows starting at .30 and pointing outward. The letters
are counter-rotated so they stay upright on screen: a Latin compass rose can afford to
spin `N E S W` with the bezel, but a Korean one turns 동 into 「애」 and 남 into 「무」.

The arrows carry no numbers. Distance is already on the chips above the dial (every
member) and in the big readout below it (the focused one), and a third copy on the
needle itself only ever crossed the arrow it belonged to.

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

The first thing on the first screen is one switch — literally the top row of the
content, not a toolbar item. Both toolbars mangle it on iOS 26: `.bottomBar` shares its
strip with the floating tab bar and clipped the label down to a sliver of green, and a
navigation-bar item is clamped to a round glass capsule that truncated 「공유 중」 to
「공」. It sits above the grey-out rather than inside it, so it keeps its colour and its
words when everything else goes quiet.

On, the app is on the air and the row is green; off, publishing, fetching and UWB all
stop, my beacon is deleted, and the whole screen goes greyscale so the state is never
ambiguous.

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

Extended distance measurement (U2, iPhone 15 Pro and later) reaches far past the
standard range, but it buys that reach by reporting **distance only** — no direction
vector ever arrives. Left on up close it produces the worst possible failure: a
centimetre-accurate number beside an arrow that has quietly fallen back to the GPS
bearing, which is noise at that range. So the mode is chosen by distance:

| map distance | mode | what arrives |
|---|---|---|
| over 60 m | extended | distance only |
| under 40 m | standard | distance **and** direction |

Both phones have to pick the same mode, and they do it without negotiating: the mode is
a function of the gap between the two beacons, which both sides compute from the same
pair of coordinates. The thresholds are far apart so GPS noise cannot split the
decision, and if they disagree anyway the session invalidates and the retry runs in
standard mode — the safe direction to fail in.

Requirements for UWB: iPhone 11 or later on both sides, roughly 9 m range on U1, both
apps in the foreground. Direction only resolves while the peer is within roughly ±60°
of where the back of the phone points, so the app says "폰 뒷면을 상대 쪽으로 돌려
보세요" rather than drawing an arrow it cannot justify. Anything else falls back to GPS
and the app says which one it is using. It cannot be tested in the Simulator — demo
mode fakes the reading instead so the screen can still be reviewed.

The 그룹 tab carries a live per-peer panel — session state, which mode is running,
whether a direction has ever arrived, and the last error. None of that is visible on a
field test otherwise, and "왜 화살표가 안 뜨지" has no answer without it.

### 콕 찌르기, and the one thing polling cannot do

Everything above assumes both phones have the app open. The failure that actually ruins
a meetup is the other one: the person you are looking for has not opened it at all, and
no amount of arrow accuracy helps. So there is one button that reaches a closed app.

Distance is not a variable here. The poke is a message over the internet, not a signal
over a radio, so ten metres and ten kilometres cost exactly the same — it is the one
feature in the app that UWB, GPS and the barometer have nothing to do with.

It is the smallest possible use of push. No background modes, no silent wake-ups, no
location in the background:

* Sending writes one `Poke` record. The same record is reused for every poke in one
  direction, so it is an overwrite, and the public database never fills up with one
  row per tap.
* Receiving is a standing `CKQuerySubscription` — "tell this device whenever a Poke
  addressed to my seat in my group appears or changes". It fires on updates as well as
  creation, which is what makes a second poke ring as loudly as the first.
* CloudKit composes the alert itself, filling `%@` from the record's own `fromName`
  field via `alertLocalizationKey`. That is why the text lives in `en.lproj` rather
  than in a server: there is no server.
* Tapping the banner does not send a message back. It turns sharing on, pins the person
  who asked, and fetches at once — becoming findable *is* the reply.

What it cannot do, stated plainly because the 그룹 tab states it too:

* The recipient must have opened the app and joined the group at least once; the
  subscription is built while the app runs.
* It cannot break through 무음 or 집중 모드. `CKNotificationInfo` has no way to set an
  interruption level, so a Time Sensitive poke would mean running an APNs server —
  which would end the "no server of my own" design. Not worth it for a nudge.
* Delivery is best-effort. Usually seconds, never guaranteed. Fine for "우리 이제
  출발해", wrong for an emergency.
* One poke per person per minute. The group code is the only secret, so anyone holding
  it can ring a phone; the cooldown is the difference between a nudge and a doorbell
  prank.

Demo mode pokes *back* — a local notification three seconds later, as if an imaginary
member had answered — so the whole flow can be checked in the Simulator with no
CloudKit, no paid account and no second phone.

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
│   ├── Poke.swift              the nudge payload + CKRecord bridging
│   └── PairingCode.swift       code generation, sanitising, formatting
├── Services/
│   ├── LocationService.swift   CLLocationManager wrapper (fix + true heading)
│   ├── AltitudeService.swift   CMAltimeter wrapper (raw pressure)
│   ├── BeaconSyncService.swift transport protocol + error mapping
│   ├── PushService.swift       notification permission, APNs, tapped-poke routing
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
* **Polling for positions, push only for pokes.** Fetching every 4 s is simpler than a
  `CKQuerySubscription` on positions and is fine for a handful of people during a
  meetup. Push is spent on the one thing polling cannot do at all — reaching a phone
  whose app is closed — and on nothing else.
* **Four people, no more.** Fixed seats are what buy the index-free CloudKit design;
  a fifth member would need a real query.
* **The code is the secret.** Public-database records are readable by anyone who
  knows the record name, so codes are 8 characters from a 31-glyph alphabet
  (~40 bits) and can be rotated from the 그룹 tab at any time.
* **Compass accuracy** degrades near metal and indoors; `heading` falls back to
  magnetic north when true north is unavailable, and the dial reports staleness
  rather than pretending to be certain.
