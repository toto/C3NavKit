import Foundation

/// A walking route between two endpoints, ready to draw and to follow step by step.
public struct Route: Hashable, Sendable {
    public let origin: RouteEndpoint
    public let destination: RouteEndpoint
    /// The origin's title according to c3nav, e.g. "In Main Elevator 2" for a dropped pin.
    public let originTitle: String
    public let destinationTitle: String
    /// Length in meters.
    public let distance: Double
    public let duration: Duration
    /// The server's summary, e.g. "2 min 41 s (131 m)".
    public let summary: String
    /// The applied options in words, e.g. "fastest, avoid some path types".
    public let optionsSummary: String
    /// The options c3nav applied: the requested ones on top of the instance's defaults.
    public let options: RouteOptions
    /// Where to report a wrong route.
    public let reportIssueURL: URL?
    /// The route's line, split wherever it changes levels.
    public let segments: [RouteSegment]
    /// The route's steps, from the start to the arrival.
    public let steps: [RouteStep]
    /// The map version the route was computed for.
    public let mapVersion: String?
    public let computedAt: Date
    /// Whether the route was stored earlier and is shown because c3nav couldn't be
    /// reached. See ``computedAt`` for when it was computed.
    public internal(set) var isCached = false

    /// The levels the route passes through, in order. Intermediate levels (like stair
    /// landings) are reported as the level they're on top of.
    public var levelIDs: [Int] {
        var ids: [Int] = []
        for segment in segments where ids.last != segment.levelID {
            ids.append(segment.levelID)
        }
        return ids
    }

    /// The whole line, in order.
    public var path: [LevelPoint] {
        segments.flatMap { segment in segment.points.map { LevelPoint(levelID: segment.levelID, point: $0) } }
    }

    /// The area the route covers on a level, or `nil` if it doesn't pass through it.
    public func bounds(onLevel levelID: Int) -> MapRect? {
        MapRect(enclosing: segments.filter { $0.levelID == levelID }.flatMap(\.points))
    }

    /// Where the route leaves one level for another, e.g. at the top of stairs.
    public let levelChanges: [LevelChange]
}

/// A stretch of a route on one level.
public struct RouteSegment: Hashable, Sendable {
    /// The level to show the stretch on. Never an intermediate level.
    public let levelID: Int
    public let points: [MapPoint]
}

/// Where a route changes levels.
public struct LevelChange: Hashable, Sendable {
    public let fromLevelID: Int
    public let toLevelID: Int
    /// The last point on ``fromLevelID``.
    public let exit: MapPoint
    /// The first point on ``toLevelID``.
    public let entry: MapPoint
    /// How the level is changed, e.g. the stairs' way type, if known.
    public let wayTypeID: Int?
    /// The first step that takes place on ``toLevelID``.
    public let stepIndex: Int
}

/// One instruction to follow, and the stretch of the route it covers.
public struct RouteStep: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case start
        case instruction
        /// Leaving one level for another, e.g. on stairs.
        case levelChange(from: Int, to: Int)
        case arrival
    }

    public var id: Int { index }
    public let index: Int
    public internal(set) var kind: Kind
    /// What to do, usually one instruction.
    public let instructions: [RouteInstruction]
    /// Where the step's stretch ends: the point the instruction refers to.
    public let point: LevelPoint
    /// The stretch the step covers, ending at ``point``. Just the point for the start
    /// and, usually, the arrival.
    public let path: [LevelPoint]
    /// The stretch's length in meters.
    public let distance: Double
    /// The way type used on the stretch, e.g. stairs, if any.
    public let wayTypeID: Int?

    /// Makes a step, e.g. for previews and tests. Routes make their own.
    public init(index: Int, kind: Kind, instructions: [RouteInstruction], point: LevelPoint, path: [LevelPoint], distance: Double, wayTypeID: Int? = nil) {
        self.index = index
        self.kind = kind
        self.instructions = instructions
        self.point = point
        self.path = path
        self.distance = distance
        self.wayTypeID = wayTypeID
    }

    /// The level to show for the step.
    public var levelID: Int { point.levelID }

    /// All instructions in one text.
    public var text: String {
        instructions.map(\.text).joined(separator: " ")
    }

    /// The icon of the main instruction; see ``RouteInstruction/icon``.
    public var icon: String {
        instructions.first?.icon ?? ""
    }

    /// The area the step's stretch covers on its level.
    public var bounds: MapRect {
        MapRect(enclosing: path.filter { $0.levelID == levelID }.map(\.point))
            ?? MapRect(min: point.point, max: point.point)
    }
}

/// A navigation instruction from c3nav.
public struct RouteInstruction: Hashable, Sendable {
    /// c3nav's icon for the instruction: a Material icon name (`more_vert`, `done`) or an
    /// SVG file name (`stairs-up.svg`). Synthesized starts use `start`.
    public let icon: String
    /// Localized text, e.g. "Take the stairs upwards to Level 1."
    public let text: String

    public init(icon: String, text: String) {
        self.icon = icon
        self.text = text
    }

    /// The icon c3nav uses for arriving.
    public static let arrivalIcon = "done"
    /// The icon used for the start of a route.
    public static let startIcon = "start"
}

extension MapRect {
    /// The smallest rectangle containing all points, or `nil` without points.
    init?(enclosing points: [MapPoint]) {
        guard let first = points.first else { return nil }
        var rect = MapRect(min: first, max: first)
        for point in points.dropFirst() {
            rect = rect.union(MapRect(min: point, max: point))
        }
        self = rect
    }
}

// MARK: - Building routes from API responses

/// The result of a route request.
public enum RouteResult: Sendable {
    case found(Route)
    /// c3nav couldn't find a route, for this reason.
    case notFound(reason: String)
}

/// A response of `/api/v2/routing/route/`.
struct RouteResponse: Decodable {
    let result: Result?
    let error: String?
    let options: RouteOptions?
    let reportIssueUrl: String?

    struct Result: Decodable {
        let origin: Endpoint?
        let destination: Endpoint?
        let distance: Double
        let duration: Double
        let summary: String
        let optionsSummary: String
        let items: [Item]
    }

    struct Endpoint: Decodable {
        let title: String?
    }

    struct Item: Decodable {
        let coordinates: [Double]
        let waytype: Reference?
        let level: Reference?
        let descriptions: [[String]]?
    }

    struct Reference: Decodable {
        let id: Int
    }
}

extension Route {
    /// Makes a route from c3nav's response.
    ///
    /// - Parameter levels: The instance's levels, to show intermediate levels on the level
    ///   they're on top of.
    init(
        response: RouteResponse.Result,
        options: RouteOptions,
        reportIssueURL: URL?,
        origin: RouteEndpoint,
        destination: RouteEndpoint,
        levels: [Level],
        mapVersion: String?,
        computedAt: Date
    ) {
        self.origin = origin
        self.destination = destination
        originTitle = response.origin?.title ?? origin.title
        destinationTitle = response.destination?.title ?? destination.title
        distance = response.distance
        duration = .seconds(response.duration)
        summary = response.summary
        optionsSummary = response.optionsSummary
        self.options = options
        self.reportIssueURL = reportIssueURL
        self.mapVersion = mapVersion
        self.computedAt = computedAt

        let baseLevel = Dictionary(levels.map { ($0.id, $0.onTopOf ?? $0.id) }, uniquingKeysWith: { first, _ in first })
        let items = Self.items(of: response.items, origin: origin, baseLevel: baseLevel)
        segments = Self.segments(of: items)
        var steps = Self.steps(of: items, originTitle: originTitle, destinationTitle: destinationTitle)
        levelChanges = Self.levelChanges(of: items, steps: &steps)
        self.steps = steps.map(\.step)
    }

    /// An item with its displayed level resolved.
    struct ProcessedItem {
        let point: LevelPoint
        let wayTypeID: Int?
        let instructions: [RouteInstruction]
    }

    static func items(of items: [RouteResponse.Item], origin: RouteEndpoint, baseLevel: [Int: Int]) -> [ProcessedItem] {
        // Items only name their level when it changes.
        var levelID = origin.levelPoint?.levelID ?? 0
        return items.compactMap { item in
            guard item.coordinates.count >= 2 else { return nil }
            if let level = item.level {
                levelID = baseLevel[level.id] ?? level.id
            }
            let instructions = (item.descriptions ?? []).compactMap { pair in
                pair.count == 2 ? RouteInstruction(icon: pair[0], text: pair[1]) : nil
            }
            return ProcessedItem(
                point: LevelPoint(levelID: levelID, point: MapPoint(x: item.coordinates[0], y: item.coordinates[1])),
                wayTypeID: item.waytype?.id,
                instructions: instructions
            )
        }
    }

    static func segments(of items: [ProcessedItem]) -> [RouteSegment] {
        var segments: [RouteSegment] = []
        var points: [MapPoint] = []
        var levelID: Int?
        for item in items {
            if let current = levelID, current != item.point.levelID {
                segments.append(RouteSegment(levelID: current, points: points))
                points = []
            }
            levelID = item.point.levelID
            points.append(item.point.point)
        }
        if let levelID, !points.isEmpty {
            segments.append(RouteSegment(levelID: levelID, points: points))
        }
        return segments
    }

    /// Splits the route into steps, each with the index of the item it ends at. c3nav
    /// attaches each instruction to the item where the instructed stretch ends, e.g. "Take
    /// the stairs upwards" to the top of the stairs.
    typealias IndexedStep = (step: RouteStep, startIndex: Int, endIndex: Int)

    static func steps(of items: [ProcessedItem], originTitle: String, destinationTitle: String) -> [IndexedStep] {
        guard !items.isEmpty else { return [] }
        var steps: [IndexedStep] = []

        func append(_ kind: RouteStep.Kind, _ instructions: [RouteInstruction], from start: Int, to end: Int) {
            let path = items[start...end]
            let points = path.map(\.point)
            let distance = zip(points, points.dropFirst()).reduce(0) { $0 + $1.0.point.distance(to: $1.1.point) }
            let step = RouteStep(
                index: steps.count,
                kind: kind,
                instructions: instructions,
                point: items[end].point,
                path: points,
                distance: distance,
                // The way leading to the step's point, e.g. the stairs just taken.
                wayTypeID: path.dropFirst().last { $0.wayTypeID != nil }?.wayTypeID
            )
            steps.append((step, start, end))
        }

        func isArrival(_ instruction: RouteInstruction) -> Bool {
            instruction.icon == RouteInstruction.arrivalIcon
        }

        // The start: c3nav's own first instruction (e.g. "58 m remaining"), or one of ours.
        let startInstructions = items[0].instructions.filter { !isArrival($0) }
        append(
            .start,
            startInstructions.isEmpty
                ? [RouteInstruction(icon: RouteInstruction.startIcon, text: String(localized: "Start at \(originTitle).", bundle: .module))]
                : startInstructions,
            from: 0, to: 0
        )

        var stepStart = 0
        var arrived = false
        for (index, item) in items.enumerated() where !item.instructions.isEmpty {
            let others = index == 0 ? [] : item.instructions.filter { !isArrival($0) }
            let arrival = item.instructions.filter(isArrival)
            if !others.isEmpty {
                append(.instruction, others, from: stepStart, to: index)
                stepStart = index
            }
            if !arrival.isEmpty {
                // Arriving covers the last stretch, unless another instruction already did.
                append(.arrival, arrival, from: stepStart, to: index)
                stepStart = index
                arrived = true
                break
            }
        }
        if !arrived {
            let text = String(localized: "Arrive at \(destinationTitle).", bundle: .module)
            append(.arrival, [RouteInstruction(icon: RouteInstruction.arrivalIcon, text: text)], from: stepStart, to: items.count - 1)
        }
        return steps
    }

    /// Finds where the route changes levels, and marks the steps that change them: the
    /// step ending where the old level is left (e.g. "Take the stairs upwards", which c3nav
    /// puts at the top of the stairs), or else the step during which it is left.
    static func levelChanges(of items: [ProcessedItem], steps: inout [IndexedStep]) -> [LevelChange] {
        zip(items.indices, items.indices.dropFirst()).compactMap { exitIndex, entryIndex in
            let exit = items[exitIndex], entry = items[entryIndex]
            guard exit.point.levelID != entry.point.levelID else { return nil }
            let changing = steps.firstIndex { $0.endIndex == exitIndex && $0.step.kind == .instruction }
                ?? steps.firstIndex { $0.startIndex < entryIndex && entryIndex <= $0.endIndex && $0.step.kind == .instruction }
            if let changing {
                steps[changing].step.kind = .levelChange(from: exit.point.levelID, to: entry.point.levelID)
            }
            return LevelChange(
                fromLevelID: exit.point.levelID,
                toLevelID: entry.point.levelID,
                exit: exit.point.point,
                entry: entry.point.point,
                // Stairs are named on the items along them; elevators on the item after.
                wayTypeID: exit.wayTypeID ?? entry.wayTypeID,
                stepIndex: steps.first { $0.endIndex >= entryIndex }?.step.index ?? steps.count - 1
            )
        }
    }
}
