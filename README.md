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

## Markers

The map shows c3nav's labelled locations (POIs, assemblies, hall names, …) as round
pins with labels, like Apple Maps. Markers never overlap and are strictly prioritized: a
marker is only hidden, or loses its label, because of markers ranked before it. Ranking,
in order: the selected location, `MapMarker.rank`, markers still within their zoom range,
lower `min_zoom`, higher group priority, larger font size, lower ID. See
`MarkerLayoutEngine` for the details and guarantees.

Tapping a marker sets `model.selectedLocationID` (tapping the map clears it), and
`model.selectedLocation` gives you the full `Location`.

```swift
// Choose which locations get markers, and favor some.
let model = C3NavMapModel(client: C3NavClient(baseURL: url)) { location, catalog in
    guard location.kind != .space, var marker = MapMarker(location: location, catalog: catalog) else { return nil }
    marker.rank = favorites.contains(location.id) ? 1 : 0
    return marker
}

// Change colors or icons.
C3NavMapView(model: model)
    .c3navMarkerStyle(MarkerStyle(color: { $0.groupPriority >= 200 ? .red : MarkerStyle.standardColor(for: $0) }))
```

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
all locations) for offline use: about 15,600 tiles and 15–25 MB for 39C3. It reports
`state` and progress, `info` about the last download, `storedSize`, and
`isUpdateAvailable` when the map changed since. Downloading again resumes an interrupted
download or updates the map, skipping tiles that are still current.

```swift
await model.offlineMap.download()
```

On iOS, downloads can continue in the background with a system Live Activity: add
`<bundle id>.offline.*` (any prefix starting with your bundle ID) to
`BGTaskSchedulerPermittedIdentifiers` and `processing` to `UIBackgroundModes` in your
Info.plist, and call `C3NavBackgroundDownloads.register(identifierPrefix:)` at launch.

c3nav runs on volunteer infrastructure and renders tiles on demand, so downloads use 4
requests at a time, back off on errors and identify themselves as `C3NavKit`. Please talk
to the c3nav team before shipping offline downloads to many attendees.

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
  header `X-API-Key: anonymous`.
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
- [ ] Location details (`map/locations/{id}/display/`), group search (e.g. all WCs)
- [ ] Routing (`routing/route/`)
- [ ] User position (`positioning/locate/`)
- [ ] Map themes and the coordinate grid
