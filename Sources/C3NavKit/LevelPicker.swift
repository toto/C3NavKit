import C3NavCore
import SwiftUI

/// A vertical floor switcher, like the one on the c3nav website.
struct LevelPicker: View {
    /// Top floor first.
    let levels: [Level]
    @Binding var selection: Int?
    /// Levels a route passes through, to mark them.
    var highlights: [Int: LevelHighlight] = [:]
    /// Called when the selected level is tapped again.
    var onReselect: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            ForEach(levels) { level in
                let isSelected = level.id == selection
                Button {
                    if isSelected {
                        onReselect()
                    } else {
                        selection = level.id
                    }
                } label: {
                    Text(level.shortLabel)
                        .font(.body.monospacedDigit().weight(isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                        .frame(width: 44, height: 44)
                        .background(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear))
                        .overlay(alignment: .leading) {
                            if let highlight = highlights[level.id] {
                                RouteLevelMark(highlight: highlight, isSelected: isSelected)
                                    .padding(.leading, 5)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(level.title)
                .accessibilityValue(highlights[level.id].map(RouteLevelMark.accessibilityValue) ?? Text(verbatim: ""))
                .accessibilityAddTraits(isSelected ? .isSelected : [])

                if level.id != levels.last?.id {
                    Divider()
                }
            }
        }
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .shadow(radius: 2)
        .fixedSize()
    }
}

/// Marks a level the route passes through: a dot, a ring where it starts, and a filled
/// dot with a ring where it ends.
private struct RouteLevelMark: View {
    let highlight: LevelHighlight
    let isSelected: Bool

    var body: some View {
        let color = isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.tint)
        Group {
            switch highlight {
            case .visited:
                Circle().fill(color).frame(width: 5, height: 5)
            case .origin:
                Circle().strokeBorder(color, lineWidth: 1.5).frame(width: 8, height: 8)
            case .destination:
                Circle().fill(color).frame(width: 4, height: 4)
                    .padding(2)
                    .overlay { Circle().strokeBorder(color, lineWidth: 1.5) }
            }
        }
        .frame(width: 8, height: 8)
    }

    static func accessibilityValue(_ highlight: LevelHighlight) -> Text {
        switch highlight {
        case .visited: Text("On the route", bundle: .module)
        case .origin: Text("Route starts here", bundle: .module)
        case .destination: Text("Route ends here", bundle: .module)
        }
    }
}

#Preview {
    LevelPicker(
        levels: [
            Level(id: 3, slug: "level-2", title: "Level 2", shortLabel: "2", levelIndex: "2", baseAltitude: 22.9),
            Level(id: 2, slug: "level-1", title: "Level 1", shortLabel: "1", levelIndex: "1", baseAltitude: 18.6),
            Level(id: 1, slug: "level-0", title: "Level 0", shortLabel: "0", levelIndex: "0", baseAltitude: 13.2),
        ],
        selection: .constant(2),
        highlights: [1: .origin, 2: .visited, 3: .destination]
    )
    .padding()
}

extension EnvironmentValues {
    @Entry var c3navShowsLevelPicker = true
    @Entry var c3navLevelPickerEdge: HorizontalEdge? = nil
}

extension View {
    /// Hides the level picker of ``C3NavMapView``s, e.g. for a small map that only shows
    /// where a location is. The map stays on its ``C3NavMapModel/selectedLevelID``.
    public func c3navLevelPickerHidden(_ hidden: Bool = true) -> some View {
        environment(\.c3navShowsLevelPicker, !hidden)
    }

    /// Puts the level picker of ``C3NavMapView``s on one side of the map, e.g. the leading one
    /// when the map is next to another pane. With `nil`, the default, it is on the trailing side,
    /// or on the leading one next to a fold.
    public func c3navLevelPickerEdge(_ edge: HorizontalEdge?) -> some View {
        environment(\.c3navLevelPickerEdge, edge)
    }
}
