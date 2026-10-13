import C3NavCore
import SwiftUI

/// A vertical floor switcher, like the one on the c3nav website.
struct LevelPicker: View {
    /// Top floor first.
    let levels: [Level]
    @Binding var selection: Int?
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
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(level.title)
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

#Preview {
    LevelPicker(
        levels: [
            Level(id: 3, slug: "level-2", title: "Level 2", shortLabel: "2", levelIndex: "2", baseAltitude: 22.9),
            Level(id: 2, slug: "level-1", title: "Level 1", shortLabel: "1", levelIndex: "1", baseAltitude: 18.6),
            Level(id: 1, slug: "level-0", title: "Level 0", shortLabel: "0", levelIndex: "0", baseAltitude: 13.2),
        ],
        selection: .constant(2)
    )
    .padding()
}
