# C3NavMap

A SwiftUI component that renders [c3nav](https://github.com/c3nav/c3nav) indoor maps
(e.g. [39c3.c3nav.de](https://39c3.c3nav.de)) on iOS, macOS and visionOS.

```swift
import C3NavMap

struct MapScreen: View {
    @State private var model = C3NavMapModel(instance: URL(string: "https://39c3.c3nav.de")!)

    var body: some View {
        C3NavMapView(model: model)
    }
}
```

## Layout

| Path | What |
| --- | --- |
| `Sources/C3NavKit` | Models, API client and tile math. Foundation only. |
| `Sources/C3NavMap` | The SwiftUI map view (`C3NavMapView`) and its state (`C3NavMapModel`). |
| `Tests/C3NavKitTests` | Swift Testing unit tests. |
| `Example/C3NavExplorer.xcodeproj` | Multiplatform app for exploring the component. |

## Getting started

- **Explorer app:** open `Example/C3NavExplorer.xcodeproj` (it references the package
  locally, so you can edit both in one window), pick a destination and run. For a device,
  set your team under *Signing & Capabilities*.
- **Tests:** `swift test`. Add `C3NAV_LIVE_TESTS=1` to also run the test that talks to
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

## Roadmap

- [x] Tiles, pan/pinch zoom, level picker
- [ ] macOS scroll-wheel zoom and trackpad panning, double-tap to zoom, momentum
- [ ] Disk cache for tiles
- [ ] Locations: search, highlight, tap to select (`map/locations/`)
- [ ] Routing (`routing/route/`)
- [ ] User position (`positioning/locate/`)
- [ ] Map themes and the coordinate grid
