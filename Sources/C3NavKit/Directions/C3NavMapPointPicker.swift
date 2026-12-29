import C3NavCore
import SwiftUI

/// Lets people pick a point by moving the map beneath a pin, like "Choose on Map" in Maps.
///
/// Put it over a ``C3NavMapView``, and read ``C3NavMapModel/centerPoint`` when the person
/// confirms, e.g. with a Done button in your toolbar:
///
/// ```swift
/// C3NavMapView(model: model)
///     .overlay {
///         if isChoosingStart {
///             C3NavMapPointPicker(model: model, prompt: Text("Move the map to set the start"))
///         }
///     }
/// ```
///
/// The pin stands in the middle of the part of the map not covered by your UI (see
/// ``C3NavMapModel/setContentInsets(_:animated:)``) or bars. While the picker is shown, the
/// map can be moved until the pin reaches the venue's edges.
public struct C3NavMapPointPicker: View {
    let model: C3NavMapModel
    let prompt: Text
    @Environment(\.c3navOverlayMaterial) private var material

    public init(model: C3NavMapModel, prompt: Text) {
        self.model = model
        self.prompt = prompt
    }

    public var body: some View {
        // Measured like the map: including what's beneath bars.
        GeometryReader { proxy in
            let insets = model.coveredInsets
            let center = CGPoint(
                x: insets.leading + (proxy.size.width - insets.leading - insets.trailing) / 2,
                y: insets.top + (proxy.size.height - insets.top - insets.bottom) / 2
            )
            ZStack {
                Circle()
                    .fill(.black.opacity(0.25))
                    .frame(width: 6, height: 6)
                    .position(center)
                DroppedPinView()
                    .position(center)
                    .offset(y: -DroppedPinView.height / 2)
            }
        }
        .ignoresSafeArea(.container)
        .allowsHitTesting(false)
        .overlay(alignment: .top) {
            prompt
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(material, in: Capsule())
                .shadow(radius: 2)
                .padding(.top, 8)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .combine)
        // Lets the map move far enough for the pin to reach the venue's edges.
        .onAppear { model.pointPickerDidAppear() }
        .onDisappear { model.pointPickerDidDisappear() }
    }
}
