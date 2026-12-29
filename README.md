# C3NavKit

A SwiftUI component that renders [c3nav](https://github.com/c3nav/c3nav) indoor maps
(e.g. [39c3.c3nav.de](https://39c3.c3nav.de)) on iOS, macOS and visionOS 26 and later.

```swift
import C3NavKit

struct MapScreen: View {
    @State private var model = C3NavMapModel(instance: URL(string: "https://39c3.c3nav.de")!)

    var body: some View {
        C3NavMapView(model: model)
    }
}
```

## Integrating into your app

### 1. Add the package
In Xcode: *File ▸ Add Package Dependencies…*, enter this repository's URL, and add the
**C3NavKit** product to your app target. In a `Package.swift`:

```swift
.package(url: "https://github.com/toto/C3NavKit", branch: "main"),
// …
.target(name: "MyApp", dependencies: [.product(name: "C3NavKit", package: "C3NavKit")]),
```

`import C3NavKit` gives you everything. Use the **C3NavCore** product instead where you
don't need UI (models, API client, store, search, categories, marker layout).

Requires iOS, macOS or visionOS 26.

### 2. Show a map
```swift
@State private var model = C3NavMapModel(instance: URL(string: "https://39c3.c3nav.de")!)

var body: some View {
    C3NavMapView(model: model)
}
```

Keep the model alive (`@State`, or your own observable state) for as long as the map is
shown; it holds the camera, selection, loaded data and downloads.

### 3. Configure your target

| What | When | How |
| --- | --- | --- |
| Outgoing network connections | macOS, sandboxed apps | *Signing & Capabilities ▸ App Sandbox ▸ Outgoing Connections (Client)*, or `com.apple.security.network.client` |
| `CFBundleLocalizations` containing `de` | To show the library's UI in German | Add German to your project's localizations, or list `en` and `de` in your Info.plist |
| `BGTaskSchedulerPermittedIdentifiers`: `<your bundle ID>.offline.*` | Offline downloads continuing in the background (iOS) | Info.plist; any prefix starting with your bundle ID works, it must end in `.*` |
| `UIBackgroundModes`: `processing` | Same | Info.plist, or *Signing & Capabilities ▸ Background Modes ▸ Background processing* |
| `NSLocationWhenInUseUsageDescription` | Only with positioning (`C3NavGPSPositioning`, `C3NavBeaconPositioning`) | Info.plist, e.g. "Finds where you are at the venue with GPS or its Bluetooth beacons." |
| `NSLocationTemporaryUsageDescriptionDictionary` | Same, to ask for precise location when people allowed approximate location only (`fullAccuracyPurposeKey`) | Info.plist: your purpose key and why, e.g. "Your position on the map can only be found with your precise location." |
| `com.apple.developer.networking.wifi-info` | Only with `C3NavGPSPositioning.usesWiFi` on iOS; Macs don't need it | *Signing & Capabilities ▸ Access Wi-Fi Information* |
| `com.apple.security.personal-information.location` | macOS and Mac Catalyst, sandboxed apps with positioning | *Signing & Capabilities ▸ App Sandbox ▸ Location* |

Nothing else is needed: c3nav is reached over HTTPS, and no location or other permissions
are requested unless you start positioning.

A complete Info.plist for background downloads in German and English:

```xml
<key>CFBundleLocalizations</key>
<array>
    <string>en</string>
    <string>de</string>
</array>
<key>BGTaskSchedulerPermittedIdentifiers</key>
<array>
    <string>com.example.MyApp.offline.*</string>
</array>
<key>UIBackgroundModes</key>
<array>
    <string>processing</string>
</array>
```

### 4. Languages
The library's UI (the offline map screen, the map's error view, the background download
title and error messages) is translated to English and German. Apple platforms pick a
library's language from the languages **your app** declares, so an app that only lists
English shows the library in English everywhere. c3nav's own content (location names, levels)
comes in the language of your app's requests, which follows the same app languages.

### 5. Offline maps
`model.offlineMap` downloads a whole venue; `C3NavOfflineMapView` is a ready-made screen
for it (status, progress, size, download/update/cancel/delete), localized in English
and German:

```swift
.sheet(isPresented: $showsOfflineMap) {
    NavigationStack {
        C3NavOfflineMapView(offlineMap: model.offlineMap, venueName: "39C3")
            .toolbar {
                Button("Done") { showsOfflineMap = false }
            }
    }
}
```

Or build your own UI on `OfflineMap`'s observable `state`, `fractionCompleted`, `info`,
`storedSize` and `isUpdateAvailable`.

### 6. Location details
Everything needed for a detail view of the selected location (`model.selectedLocation`):

| | |
| --- | --- |
| `model.details(for:)`, `model.storedDetails(for:)` | c3nav's details (translated rows, external link like "view in hub"), stored for offline use once viewed |
| `C3NavLocationIcon` | the round colored icon, exactly like the pin on the map; `model.marker(for:)` gives its data |
| `C3NavLocationHeader` | icon, title and subtitle (kind, whereabouts, level) |
| `C3NavLocationDetailRows` | the detail rows as `LabeledContent` for a `List`/`Form`; technical rows (ID, slug, …) hidden; linked locations call back when tapped |
| `C3NavLocationShareLink` | shares the location's page on the c3nav website (`model.shareURL(for:)`) |

When your UI covers part of the map, e.g. a bottom sheet with the details, tell the model,
so selections are centered and the venue is kept in the rest of the map:

```swift
.sheet(isPresented: $showsDetails) {
    LocationDetailSheet(location: location, model: model)
        .presentationDetents([.height(230), .medium, .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .onGeometryChange(for: CGFloat.self) { $0.size.height + $0.safeAreaInsets.bottom } action: { height in
            model.setContentInsets(EdgeInsets(top: 0, leading: 0, bottom: height, trailing: 0))
        }
}
.onChange(of: model.selectedLocationID) { model.revealSelectedLocation() }
```

The explorer's `LocationDetailSheet.swift` is a complete example: header, share and hub
buttons, all details, linked locations, in a native bottom sheet (an inspector on macOS).

### 7. Background downloads and the Live Activity (iOS)
With the Info.plist entries from step 3, register once, before starting downloads:

```swift
@main
struct MyApp: App {
    init() {
        C3NavBackgroundDownloads.register(identifierPrefix: "com.example.MyApp.offline")
    }
    // …
}
```

Downloads then run as iOS 26 continued processing tasks: when people leave your app
mid-download, it keeps going, and the **system** shows its progress as a Live Activity
(on the Lock Screen and in the Dynamic Island), titled "Downloading Map" with your
instance's host as subtitle. You don't need ActivityKit, a widget extension or
`NSSupportsLiveActivities` for this: the Live Activity belongs to the system.

People can stop the download from the Live Activity, and iOS may stop it when resources
run low; either way, what's downloaded is kept, and the next download resumes from there.
Without registering, downloads work the same but pause while your app is in the
background. On macOS, apps keep running in the background anyway; on visionOS, downloads
run while the app is open.

The Simulator doesn't run background tasks, so try this on a device. If submitting the
task fails, the reason is logged (subsystem `C3NavKit`, category `BackgroundDownloads`).

### 8. App extensions
Widgets, App Intents or other extensions can use **C3NavCore** (e.g. `C3NavClient`,
`C3NavCache`, `LocationCatalog.search`) or show a `C3NavMapView`. Each process has its
own store by default, in its own container. To share stored and downloaded data between
your app and its extensions, put the store in an App Group container:

```swift
let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: "group.com.example.MyApp")!
let model = C3NavMapModel(
    client: C3NavClient(baseURL: instance),
    storage: .file(group.appending(path: "C3NavKit/39c3.sqlite"))
)
```

Start offline downloads from the app, not from extensions: only the app can run them
as background tasks.

### 9. Storage
By default, data goes to Application Support (`C3NavKit/<host>.sqlite`, excluded from
iCloud backup). A browsed map takes a few MB, a downloaded venue 15–25 MB. Use
`model.offlineMap.storedSize` to show it, `model.offlineMap.delete()` to remove tiles,
`C3NavStore.deletePersistentData(for:)` to remove everything for an instance, or
`storage: .inMemory` / `.disabled` to not store anything.

### 10. Be nice to c3nav
c3nav runs on volunteer infrastructure and renders tiles on demand. The library sends a
`C3NavKit` user agent, re-checks stored data with cheap conditional requests, and
downloads with 4 requests at a time and backoff. Please still talk to the c3nav team
before shipping offline downloads to many people, ideally well before the event.

## Markers

The map shows c3nav's labelled locations (POIs, assemblies, hall names, …) as round
pins with labels, like Apple Maps. Markers never overlap and are strictly prioritized: a
marker is only hidden, or loses its label, because of markers ranked before it. Ranking,
in order: the selected location, `MapMarker.rank`, favorites,
lower `min_zoom`, higher group priority, larger font size, lower ID. See
`MarkerLayoutEngine` for the details and guarantees.

Tapping a marker sets `model.selectedLocationID` (tapping the map clears it), and
`model.selectedLocation` gives you the full `Location`.

```swift
// Choose which locations get markers, and rank some higher.
let model = C3NavMapModel(client: C3NavClient(baseURL: url)) { location, catalog in
    guard location.kind != .space, var marker = MapMarker(location: location, catalog: catalog) else { return nil }
    marker.rank = settings.highlightedGroupID.map(location.groupIDs.contains) == true ? 1 : 0
    return marker
}

// Change colors, icons or badges.
C3NavMapView(model: model)
    .c3navMarkerStyle(MarkerStyle(
        color: { $0.groupPriority >= 200 ? .red : MarkerStyle.standardColor(for: $0) },
        badge: { $0.isFavorite ? MarkerBadge(symbolName: "heart.fill", color: .pink) : nil }
    ))
```

The marker provider runs again by itself when observable state it reads changes (like
`settings` above, if it's `@Observable`), or when you set `model.markerProvider`. Only read
state that changes rarely: each change goes through all locations. For state that isn't
observable, call `model.invalidateMarkers()`.

## Favorites

The library shows favorites; your app keeps them. Location IDs belong to an instance
(39C3's and 38C3's differ), so store them per host, and hand them to the model:

```swift
model.favoriteLocationIDs = favorites.ids   // e.g. from UserDefaults or SwiftData

// "Show my favorites": only them on the map, framed like a category.
model.show(favoriteLocations)
```

Favorites get a pin at any zoom, also where c3nav doesn't label them (like most WCs),
come before other markers (after the selected one and higher ranks) and get a star badge
from the standard `MarkerStyle`, also on `C3NavLocationIcon`. `model.marker(for:)` and
markers have `isFavorite` for your own UI. The location filter still applies to them, and
IDs not in the loaded locations are ignored. The explorer's `Favorites.swift` is a complete
example.

## Directions

Walking directions from one place to another, like in Maps: an overview of the route,
then one step at a time. C3NavKit computes the route, draws it on the map and frames it;
your app composes the UI from building blocks. The explorer's `DirectionsSheet.swift` and
`ContentView.swift` are a complete example.

```swift
// "Directions" on a location: it's the destination; let people pick the start.
let directions = model.startDirections(to: .location(location), options: storedOptions)
directions.origin = .location(start)   // the route is calculated as soon as both are set

directions.start()       // step mode: the map shows the first step on its level
directions.nextStep()    // or let people swipe C3NavRouteStepPager
directions.showOverview()
model.endDirections()    // tapping the map doesn't end them
```

`C3NavDirections` is observable: `origin`, `destination` and `options` can be changed at
any time (the route is calculated again), `phase` says whether the route is being
calculated, was found, couldn't be found (with c3nav's reason) or failed, `mode` is the
overview or a step, and `wayTypes` are the instance's kinds of ways (stairs, escalators,
elevators, …) for the options.

| Building block | |
| --- | --- |
| `C3NavRouteEndpointsHeader` | "From" and "To" with a swap button; tapping one calls back so you can show your search |
| `C3NavRouteSummary` | walking time, distance, options, "saved route" note; room for your Go button |
| `C3NavRouteStepRow`, `C3NavRouteStepCard` | a step for lists, and large for step mode |
| `C3NavRouteStepPager` | swipeable step cards bound to the current step (arrow keys and buttons on Mac and Vision Pro) |
| `C3NavRouteStepIcon`, `RouteSymbols` | SF Symbols for c3nav's instruction icons; change them with `.c3navRouteSymbols(_:)` |
| `C3NavRouteOptionsForm` | fastest or shortest, walking speed, and "Avoid" toggles per way type, for a `Form` |
| `C3NavRouteStatusView` | missing start or destination, progress, no route, errors with Try Again |
| `C3NavMapPointPicker` | "Choose on Map": a pin in the middle of the map; read `model.centerPoint` when done |

The map draws the route on the selected level, beneath the markers, with badges where it
changes levels (tap to go there), and marks the route's levels in the level picker. Change
its color and width with `.c3navRouteStyle(_:)`. The step cards and the Choose on Map
prompt float over the map on `.regularMaterial`; change it with
`.c3navOverlayMaterial(_:)`, e.g. to `.thickMaterial`. The start and destination always get a
marker, whatever the `locationFilter`. Tell the model what your sheets and the step pager
cover (`setContentInsets`) so routes and steps are framed in the rest; call
`directions.frame()` to frame them again, e.g. after resizing a sheet.

**Dropped pins.** With `model.allowsDroppingPins = true`, a long press (secondary click on
the Mac) drops a pin: `model.droppedPin`, a `DroppedPoint` with its grid square and level,
usable as `RouteEndpoint.point(_:)`. Tapping the map or selecting a location removes it.

**Options and recents.** Keep `directions.options` (`RouteOptions` is `Codable`) and recent
start points (`RouteEndpoint.reference`, resolved with `catalog.endpoint(for:)`) in your
app, per instance: way type and location IDs differ between instances. Options are sent
with each request and applied on top of the instance's defaults (39C3 avoids elevators
unless asked otherwise); `route.options` has the ones c3nav applied.

**Offline.** Routes are kept in the model's store. When c3nav can't be reached, the last
route with the same start, destination and options for the current map is shown, with
`route.isCached` and `computedAt`. Without one, `phase` is `.failed`. Routing needs the
server otherwise; there's no on-device routing.

**Language.** Instructions come from c3nav in the request's language, like location
details; the building blocks' own texts are English and German.

C3NavCore has everything without UI: `C3NavRouter` (or `C3NavClient.route(from:to:options:levels:mapVersion:)`)
returns a `Route` with per-level `segments`, `steps`, `levelChanges` and `bounds(onLevel:)`.

## Position (GPS)

Optional, and off unless you ask: `C3NavGPSPositioning` shows where the device is on
instances that say how their map relates to the real world (`map/projection/` in the API).
40C3 does; 39C3 and before don't. Check `positioning.isAvailable` (or `model.projection`)
to hide your button elsewhere.

```swift
@State private var positioning = C3NavGPSPositioning(model: model)

// Once: waits up to 10 seconds for a position within 15 m (`desiredPrecision`), or takes
// the best one. Throws C3NavGPSPositioning.Failure: access denied, outside the map, …
model.userPosition = try await positioning.requestPosition()
model.showUserPosition()

// Continuously, until stopped.
.task { positioning.start() }
.onDisappear { positioning.stop() }
.onChange(of: positioning.position) { model.userPosition = positioning.position }

// positioning.state: .waitingForAuthorization, .denied, .running, …
// positioning.failure: why there's no position, e.g. .outsideMap
```

**Accuracy.** GPS is for outdoors: inside halls it can be off by tens of meters. The map
shows that with the circle around the dot. Positions that may be off by more than 100 m
(`maximumPrecision`) or are outside the map are left out.

**Levels.** GPS can't tell levels apart, so positions are on the level the map shows, and
move along when people switch it. `position.isLevelAssumed` tells these from c3nav's.
Directions from "My Location" start on that level.

**Wi-Fi.** On iOS, macOS and Mac Catalyst, the access point the device is connected to can tell
the level:

```swift
positioning.usesWiFi = true  // before looking for the position
```

c3nav is then asked where that access point is. If it knows, positions are on the access
point's level, and at the access point itself while GPS is off by more than 30 m
(`accessPointPrecision`). That also works on instances without a projection. If c3nav doesn't
know it, or the device isn't on the venue's Wi-Fi, nothing changes. Neither does it if GPS
is sure that the device is elsewhere: devices stay connected for a while when they move away.
iOS tells the connected access point only, not the others around, and none in the
Simulator. To send access points you know from elsewhere, use
`client.locate(wifi: [WiFiMeasurement(…)])`.

**Wi-Fi only.** To leave GPS out, e.g. as a setting for people:

```swift
positioning.usesWiFi = true
positioning.usesGPS = false  // before looking for the position
```

Positions then come from Wi-Fi alone, and `isAvailable` is `false` without Wi-Fi. CoreLocation
still runs, as location access is what lets the system tell the access point, but its
positions are ignored.

**Wi-Fi scans on Macs.** On macOS and Mac Catalyst, `usesWiFi` also scans for all access
points around with CoreWLAN, and c3nav finds a position between the strongest ones it knows.
That works without being connected to the venue's Wi-Fi. A scan takes several seconds, so
`requestPosition()` takes longer unless GPS and the connected access point are good enough;
while following the position, there are 10 seconds between scans. To use scans by themselves:

```swift
// Needs location access, which the scanner doesn't ask for.
let accessPoints = try await C3NavWiFiScanner.scan()
let position = try await model.client.locate(wifi: accessPoints)
```

Networks that are hidden or whose name ends in `_nomap` are left out. Apple's headers mark
CoreWLAN as unavailable on Mac Catalyst, though it works there, so C3NavKit looks up its public
classes at runtime. Keep that in mind for App Store review.

**Privacy.** Coordinates are converted on the device; c3nav isn't asked. Only directions
from or to the position send c3nav the point on its map, and `usesWiFi` (off by default) the
access point's address and network name; on Macs those of all access points around, with
their signal strengths, unless GPS is sure that the device is outside the map. The projection is stored with the
map, so GPS also works offline.

It follows the device without a `CLLocationManager`, so it doesn't interfere with your
app's or with beacon positioning. `fullAccuracyPurposeKey` works as for beacons, below
(not on macOS).

C3NavCore has the conversion by itself: `client.projection()` returns a `MapProjection`, whose
`mapPoint(latitude:longitude:)` returns the `MapPoint`. It supports (universal) transverse
Mercator with offsets and rotations; for anything else it's `nil`, like without a projection.

To try it in the Simulator, choose *Features ▸ Location ▸ Custom Location…*, e.g. 53.5617,
9.9766 for 40C3, and GPS as the explorer's "Position Source".

## Position (iBeacons)

Optional, and off unless you ask: c3nav can locate the device from the iBeacons it sees.
`C3NavBeaconPositioning` ranges beacons with CoreLocation, asking for location access the
first time, and asks c3nav where they put the device.

**Once**, for a "Where am I?" button: scans for 2 seconds, asks c3nav, and stops.

```swift
@State private var positioning = C3NavBeaconPositioning(client: model.client)

Button("Where Am I?") {
    Task {
        do {
            if let position = try await positioning.requestPosition() {
                // position.levelPoint, .subtitle ("Hall H, B8, Level 0"), .precision (meters)
                model.userPosition = position
                model.showUserPosition()
            } else {
                // c3nav couldn't tell
            }
        } catch {
            // C3NavBeaconPositioning.Failure: access denied, no beacons in range, …
            // (localized), or c3nav couldn't be reached
        }
    }
}
```

**Continuously**, e.g. while a map screen is open: every 3 seconds (`interval`) until
stopped. `position` is kept for a minute when c3nav can't find a newer one
(`positionLifetime`).

```swift
.task { positioning.start() }
.onDisappear { positioning.stop() }
.onChange(of: positioning.position) { model.userPosition = positioning.position }

// positioning.state: .waitingForAuthorization, .denied, .running, …
```

**On the map.** `model.userPosition` is drawn like in Maps: a dot, and a translucent
circle as large as the position's `precision` (how far off it may be), beneath the
markers. On other levels both are faded. New positions glide there. `showUserPosition()`
switches to its level and frames the circle. Change the color, dot size and opacities
with `.c3navUserPositionStyle(_:)`. Any position works, not only ones from beacons.
Set `model.onUserPositionTap` to make the dot tappable, e.g. to show details about the
position. `revealUserPosition()` moves the map only if the dot is covered or out of view.

**Precise location.** CoreLocation finds no beacons with approximate location. Set
`fullAccuracyPurposeKey` to a key of your Info.plist's
`NSLocationTemporaryUsageDescriptionDictionary`, and positioning asks for precise location
for the app session when people allowed approximate location only. Without it, or if they
decline, it fails with `Failure.preciseLocationOff` and `state` is `.reducedAccuracy`.

**Directions from or to the position.** `RouteEndpoint.userPosition(position)` is titled
"My Location" and routes from or to where c3nav put the device. It's a snapshot that
doesn't follow the device, and its `reference` is `nil`, so it isn't kept with recent
endpoints.

**Your own location manager.** If your app already has a `CLLocationManager`, e.g. for
its own location access flow, pass it:

```swift
let positioning = C3NavBeaconPositioning(client: model.client, locationManager: appLocationManager)
```

Positioning then becomes its delegate once used, and passes every callback on to the
delegate it had; set yours before, not after. Beacons your app already ranges with it
keep being ranged when positioning stops, and positioning ignores reports for beacons it
doesn't range.

Both range c3nav's own beacon UUID (`IBeaconMeasurement.c3navUUID`) unless you pass the
instance's `beaconUUIDs`. Beacons count for 10 s after they were last seen. Ranging needs
the app in the foreground and works on iOS only (Macs rarely can range beacons; visionOS
can't).

To try it without beacons, e.g. in the Simulator, use
`C3NavBeaconPositioning.simulated(client:)`: it reports three made-up c3nav beacons and
never asks for location access, and everything else works as with real beacons. The
explorer's "Simulate Beacons" debug switch uses it, and answers c3nav's request
itself (`PositioningSimulation.swift`) with a position walking around the venue.

To do the ranging yourself, send the measurements with C3NavCore:

```swift
var sightings = IBeaconSightings()
sightings.record(rangedBeacons.map { IBeaconMeasurement($0) })   // CLBeacons
let position = try await client.locate(ibeacons: sightings.measurements())
```

Each measurement says how far the device may have moved since (`movedSince`), assuming at
most 1.5 m/s; set `sightings.maximumSpeed` for something else. Newer instances (from 40C3
on) may also describe the precision as an ellipse (`precisionY`, `precisionRotation`) and
tell the vertical one (`precisionZ`). The map draws a circle with the larger radius.

Locating with iBeacons is experimental in c3nav: an instance only returns a position if
its locator uses iBeacons and knows where its beacons are (c3nav's own locator doesn't use
them yet, and returns `nil`). Instances that collect measurements for their editors may
store what's sent for signed-in users who allowed that.

## Dark map

The map is light or dark like the rest of the interface. c3nav instances only render
light tiles, so the dark map is made on the device: tiles are recolored once after
loading (outdoors darkest, floors a step lighter, group colors as muted mid-tones), and
labels turn light. Stored and downloaded tiles stay as served, so both looks work offline.

```swift
C3NavMapView(model: model)
    .c3navMapAppearance(.dark)  // or .light; .automatic is the default
```

## Grid and scale

Both are off by default:

```swift
model.showsGrid = true    // grid lines, column and row labels
model.showsScale = true   // a scale bar in the bottom leading corner

// Jump to a grid square, e.g. the one location details mention.
if let cell = model.grid?.cell(named: "B8") {
    model.show(cell)
}
```

`model.grid` is `nil` on instances without a grid. Its `columnBands`, `rowBands` and
`cells` are there for building a picker, and `cell(at:)` finds the square of a point.

Labels follow the instance's settings: which side they count from (`invert_x`,
`invert_y`), and whether columns are numbered and rows lettered (`swap_axes`), which names
squares "8B" instead of "B8". There's nothing to configure in your app.

## Camera

Panning feels like a scroll view: drags glide on and slow down, the map rubber-bands at
the venue's edges (where locations are, plus a margin) and springs back, and touching the
map stops it. Animated moves (`zoom(by:animated:)`, `setViewport(_:animated:)`,
`show(_:animated:)`, `select(_:)`) are run by the model rather than SwiftUI, so gestures
can stop them wherever they are; `presentedViewport()` tells you what's on screen
mid-animation, and `deceleration` tunes flings.

## Storage and offline use

Map data is stored on disk (`C3NavStore`, one SQLite file per instance in Application
Support, excluded from backups). The map opens instantly from stored data, then refreshes
each part with a conditional request, which is a cheap `304 Not Modified` when nothing
changed. Offline, it keeps working from stored data; `model.refreshError` says why the
last refresh failed. Pass `storage: .inMemory` or `.disabled` to opt out, and use
`C3NavStore.deletePersistentData(for:)` to remove an instance's data.

Tiles are stored too, with the map version they were fetched at (`updates/fetch`'s
`last_map_update`, which changes when the c3nav editors publish map changes). Tiles from
the current version are used without a request; older ones are shown right away and
re-checked in the background, again with conditional requests.

### Offline download

`model.offlineMap` downloads the whole venue (every selectable level at zoom −2…5, plus
all locations) for offline use: about 15,600 tiles and 15–25 MB for 39C3. Downloading
again resumes an interrupted download or updates the map, skipping tiles that are still
current. See *Integrating into your app* for the ready-made screen and background
downloads.

## Search and selection

`model.searchLocations(_:)` searches all levels and ranks results like the c3nav website:
every word must appear in the title, subtitle, slug or extra search terms (e.g. German
names), case- and accent-insensitively, and titles starting with the query come first.
`model.select(_:)` highlights a location, switches to its level and animates the map to
it. It fits areas into view, zooms points to 3.5, and waits if the map isn't on screen yet.
The selected location is always shown, even where c3nav wouldn't label it.

```swift
let results = model.searchLocations("heaven help")
model.select(results[0])

// Center it in the part of the map your UI doesn't cover, e.g. above a sheet.
model.select(location, insets: EdgeInsets(top: 0, leading: 0, bottom: sheetHeight, trailing: 0))
```

## Categories

c3nav sorts locations into groups like "WC", "Bar" or "Assembly". They work as
categories: search for them, show only some, or hide some.

```swift
// Offer categories next to location results; without a query, list them all.
let groups = query.isEmpty ? model.filterGroups : model.searchGroups(query)

// "All WCs": show only that group and move the map to its locations.
model.show(group)

// Or set the filter yourself.
model.locationFilter = .only(group)          // just these, also ones c3nav doesn't label
model.locationFilter = .only(groupIDs: [wc.id], locationIDs: favorites.ids)  // WCs and favorites
model.locationFilter = .hiding(assemblies)   // everything else
model.locationFilter = .all

// A toggle per category.
Toggle(group.title, isOn: Binding {
    model.locationFilter.shows(group)
} set: {
    model.locationFilter = model.locationFilter.setting(group, shown: $0)
})
```

`model.filterGroups` are the instance's searchable groups that have locations on the map,
general groups first, most important first. Each event's editors make their own groups
(39C3 has 26 of these, down to security cameras), so to offer a short list, pick by slug:

```swift
let slugs = ["helpdesk", "lecture-hall", "assembly", "self-organized-sessions", "project",
             "catering", "bar", "wc", "wc-barrierfree"]
let categories = slugs.compactMap { model.locations?.group(slug: $0) }
```

`model.locations(in:)` lists a group's locations on all levels, and
`C3NavLocationIcon(group:)` is its icon, like its locations' pins.

- **Only:** every location in any of the groups, and every listed location, gets a pin,
  from any zoom, including ones c3nav doesn't label (most WCs) or your marker provider
  leaves out. Code that matches `case .only(let groupIDs)` now needs
  `case .only(let groupIDs, let locationIDs)`.
- **Hiding:** a location in several groups stays until all of them are hidden (hiding
  "WC for Men" keeps WCs that are also for all genders). Locations in no category, like
  hall names, are never hidden.
- The selected location is always shown.

## Layout

| Path | What |
| --- | --- |
| `Sources/C3NavKit` | The SwiftUI map view (`C3NavMapView`), its state (`C3NavMapModel`) and marker rendering. Re-exports C3NavCore. |
| `Sources/C3NavCore` | Models, API client, tile math, search and marker layout. No UI. |
| `Tests/C3NavCoreTests` | Unit tests for models and layout, including property tests. |
| `Tests/C3NavKitTests` | Unit tests for the model, marker metrics and styles. |
| `Example/C3NavExplorer.xcodeproj` | Multiplatform app for exploring the component. |

## Getting started

- **In your app:** add this package and depend on the `C3NavKit` product; `import C3NavKit`
  gives you everything. `C3NavCore` is the same without UI, e.g. for widgets or servers.

- **Explorer app:** open `Example/C3NavExplorer.xcodeproj` (it references the package
  locally, so you can edit both in one window), pick a destination and run. For a device,
  set your team under *Signing & Capabilities*.
- **Tests:** `swift test`. Add `C3NAV_LIVE_TESTS=1` to also run the tests that talk to
  the real server.

## How c3nav maps work

- **API:** `https://<instance>/api/v2/`, docs at the same URL. Guest access uses the
  header `X-API-Key: anonymous`, which can only read: `positioning/locate/` needs a session
  key from `auth/session/`, which `C3NavClient` gets by itself.
- **Coordinates:** meters in a flat, per-instance system, with `y` pointing up.
- **Tiles:** Leaflet `CRS.Simple`. At zoom `z` one meter is `2^z` pixels; tiles are 256 px
  (served as 257 px, overlapping by one pixel), rows count downwards from `y = 0`, and
  zooms `-2...5` are rendered. URL: `<tile_server>/<level>/<z>/<x>/<y>.png`, or
  `<level>/<z>/<x>/<y>/<theme>.webp` on newer instances.
- **Startup data:** `map/bounds/`, `map/settings/` (initial view, tile server, grid) and
  `mapdata/levels/`.
- **Venue extent:** `bounds` often include lots of empty space (39C3: a 1.1 km square
  around a 400 m venue), and guests get `null` geometry for buildings and spaces. The
  best available venue frame is `initial_bounds`, which the minimum zoom is based on.
- **Locations:** `map/locations/full/` returns all locations and groups in one array
  (about 800 KB on 39C3). Labelled ones have `point` (`[level, x, y]`) and
  `effective_label_settings` (`min_zoom`, `max_zoom`, `font_size`, in the same zoom units as
  the map). Icons are [Material Symbols](https://fonts.google.com/icons) names; group
  colors are pastels for filling areas. Many slugs are `null`; `effective_slug` isn't.

## Roadmap

- [x] Tiles, pan/pinch zoom, level picker
- [x] Minimum zoom, keeping the venue framed on resize
- [x] Mouse wheel zoom, trackpad scroll panning (macOS, iPadOS)
- [x] Double-tap to zoom
- [x] Location markers: zoom-dependent, strictly prioritized, no overlaps, tap to select
- [x] Momentum after drags, rubber-banding at the venue's edges, interruptible animations
- [x] Stored map data and locations: instant start, offline start
- [x] Disk cache for tiles, re-checked when the map version changes
- [x] Offline download, continuing in the background on iOS
- [x] Location search across levels, select to fly there
- [x] Location details and building blocks for detail views
- [x] Group search (e.g. all WCs), show or hide categories
- [x] Routing (`routing/route/`): walking directions with overview and step mode, dropped pins
- [x] User position from iBeacons (`positioning/locate/`), opt-in
- [x] Showing the user position on the map, with its accuracy circle
- [x] Dark map
- [x] Coordinate grid, scale bar, jump to a grid square
- [ ] Server-side map themes

## License

C3NavKit is available under the [MIT license](LICENSE).
