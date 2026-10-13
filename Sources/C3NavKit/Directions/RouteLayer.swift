import C3NavCore
import SwiftUI

/// How ``C3NavMapView`` draws routes. Set it with `.c3navRouteStyle(_:)`.
public struct C3NavRouteStyle: Sendable {
    /// The line's color. `nil` uses the tint.
    public var color: Color?
    /// The line's width in points, at zoom 2 (about 4 points per meter). It scales with
    /// the zoom within ``widthRange``.
    public var width: CGFloat
    public var widthRange: ClosedRange<CGFloat>
    /// How visible the rest of the route is while a step is shown.
    public var inactiveOpacity: Double

    public init(color: Color? = nil, width: CGFloat = 6, widthRange: ClosedRange<CGFloat> = 4...10, inactiveOpacity: Double = 0.35) {
        self.color = color
        self.width = width
        self.widthRange = widthRange
        self.inactiveOpacity = inactiveOpacity
    }

    public static let standard = C3NavRouteStyle()

    func width(atZoom zoom: Double) -> CGFloat {
        let scaled = width * pow(2, (zoom - 2) / 3)
        return min(max(scaled, widthRange.lowerBound), widthRange.upperBound)
    }
}

extension EnvironmentValues {
    @Entry var c3navRouteStyle = C3NavRouteStyle.standard
}

extension View {
    /// Sets how ``C3NavMapView`` draws routes.
    public func c3navRouteStyle(_ style: C3NavRouteStyle) -> some View {
        environment(\.c3navRouteStyle, style)
    }
}

/// The route's line on a level, beneath the markers.
struct RouteLine: View, Animatable {
    var viewport: MapViewport
    let route: Route
    let currentStep: RouteStep?
    let levelID: Int

    @Environment(\.c3navRouteStyle) private var style
    @Environment(\.colorScheme) private var colorScheme

    nonisolated var animatableData: MapViewport.AnimatableData {
        get { viewport.animatableData }
        set { viewport.animatableData = newValue }
    }

    var body: some View {
        let color = style.color ?? Color.accentColor
        let width = style.width(atZoom: viewport.zoom)
        let casing = colorScheme == .dark ? Color.black.opacity(0.6) : Color.black.opacity(0.35)
        let segments = route.segments.filter { $0.levelID == levelID }.map(\.points)
        let stepPath = currentStep.map { step in
            Self.pieces(of: step.path, onLevel: levelID)
        } ?? []
        let isStepMode = currentStep != nil

        Canvas { context, size in
            let routePath = path(segments, in: size)
            let stroke = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round)
            let casingStroke = StrokeStyle(lineWidth: width + 3, lineCap: .round, lineJoin: .round)

            var routeContext = context
            routeContext.opacity = isStepMode ? style.inactiveOpacity : 1
            routeContext.stroke(routePath, with: .color(casing), style: casingStroke)
            routeContext.stroke(routePath, with: .color(color), style: stroke)

            if isStepMode {
                let highlighted = path(stepPath, in: size)
                context.stroke(highlighted, with: .color(casing), style: casingStroke)
                context.stroke(highlighted, with: .color(color), style: stroke)
            }
        }
        .allowsHitTesting(false)
    }

    private func path(_ lines: [[MapPoint]], in size: CGSize) -> Path {
        var path = Path()
        for line in lines {
            guard let first = line.first else { continue }
            path.move(to: viewport.screenPoint(for: first, in: size))
            if line.count == 1 {
                // A dot, e.g. a step that's just a point.
                path.addLine(to: viewport.screenPoint(for: first, in: size))
            }
            for point in line.dropFirst() {
                path.addLine(to: viewport.screenPoint(for: point, in: size))
            }
        }
        return path
    }

    /// The runs of a path on one level.
    static func pieces(of path: [LevelPoint], onLevel levelID: Int) -> [[MapPoint]] {
        var pieces: [[MapPoint]] = []
        var current: [MapPoint] = []
        for point in path {
            if point.levelID == levelID {
                current.append(point.point)
            } else if !current.isEmpty {
                pieces.append(current)
                current = []
            }
        }
        if !current.isEmpty {
            pieces.append(current)
        }
        return pieces
    }
}

/// The route's start and end, level changes, and the dropped pin: above the markers, so
/// they stay visible and tappable.
struct RouteAnnotations: View, Animatable {
    var viewport: MapViewport
    let model: C3NavMapModel
    let levelID: Int
    let size: CGSize

    @Environment(\.c3navRouteSymbols) private var symbols
    @Environment(\.c3navRouteStyle) private var style

    nonisolated var animatableData: MapViewport.AnimatableData {
        get { viewport.animatableData }
        set { viewport.animatableData = newValue }
    }

    var body: some View {
        let color = style.color ?? Color.accentColor
        ZStack(alignment: .topLeading) {
            if let directions = model.directions, let route = directions.route {
                ForEach(Array(route.levelChanges.enumerated()), id: \.offset) { _, change in
                    if change.fromLevelID == levelID || change.toLevelID == levelID {
                        let leaves = change.fromLevelID == levelID
                        let otherLevelID = leaves ? change.toLevelID : change.fromLevelID
                        let point = leaves ? change.exit : change.entry
                        LevelChangeBadge(
                            symbolName: symbols.symbolName(forWayType: change.wayTypeID, in: route),
                            label: level(otherLevelID)?.shortLabel ?? "",
                            levelTitle: level(otherLevelID)?.title ?? "",
                            color: color
                        ) {
                            if leaves {
                                directions.follow(change)
                            } else {
                                model.selectedLevelID = otherLevelID
                            }
                        }
                        .position(viewport.screenPoint(for: point, in: size))
                    }
                }

                if let start = route.segments.first, start.levelID == levelID, let point = start.points.first {
                    OriginDot(color: color)
                        .position(viewport.screenPoint(for: point, in: size))
                        .allowsHitTesting(false)
                }
                if case .point = route.destination, let end = route.segments.last, end.levelID == levelID, let point = end.points.last {
                    DroppedPinView(color: .red)
                        .position(viewport.screenPoint(for: point, in: size))
                        .offset(y: -DroppedPinView.height / 2)
                        .allowsHitTesting(false)
                }
            }

            if let pin = model.droppedPin, pin.levelID == levelID {
                DroppedPinView(color: .red)
                    .position(viewport.screenPoint(for: pin.point, in: size))
                    .offset(y: -DroppedPinView.height / 2)
                    .transition(.scale(scale: 0.3, anchor: .bottom).combined(with: .opacity))
                    .accessibilityLabel(pin.title)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .animation(.spring(duration: 0.3, bounce: 0.4), value: model.droppedPin)
    }

    private func level(_ id: Int) -> Level? {
        model.manifest?.levels.first { $0.id == id }
    }
}

/// Where the route starts: a white dot with a ring in the route's color, like Maps.
struct OriginDot: View {
    let color: Color

    var body: some View {
        Circle()
            .fill(.white)
            .overlay { Circle().strokeBorder(color, lineWidth: 4) }
            .frame(width: 18, height: 18)
            .shadow(color: .black.opacity(0.3), radius: 1.5, y: 0.5)
    }
}

/// Where the route changes levels, and to which level. Tapping it goes there.
struct LevelChangeBadge: View {
    let symbolName: String
    let label: String
    let levelTitle: String
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: symbolName)
                    .font(.system(size: 12, weight: .semibold))
                Text(label)
                    .font(.system(size: 13, weight: .bold).monospacedDigit())
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(Capsule().fill(color))
            .overlay { Capsule().strokeBorder(.white, lineWidth: 2) }
            .shadow(color: .black.opacity(0.3), radius: 1.5, y: 0.5)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Continue on \(levelTitle)", bundle: .module))
    }
}

/// A red pin standing on a point, like Maps' dropped pins.
public struct DroppedPinView: View {
    let color: Color

    static let height: CGFloat = 36

    public init(color: Color = .red) {
        self.color = color
    }

    public var body: some View {
        VStack(spacing: 0) {
            Circle()
                .fill(color)
                .overlay { Circle().fill(.white).frame(width: 8, height: 8) }
                .overlay { Circle().strokeBorder(.white, lineWidth: 2) }
                .frame(width: 24, height: 24)
            Rectangle()
                .fill(color)
                .frame(width: 3, height: Self.height - 24)
        }
        .frame(height: Self.height)
        .shadow(color: .black.opacity(0.3), radius: 1.5, y: 0.5)
    }
}
