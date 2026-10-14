import SwiftUI

extension EnvironmentValues {
    @Entry var c3navOverlayMaterial = Material.regularMaterial
}

extension View {
    /// Sets the material behind what floats over the map like a notification: the step cards
    /// of ``C3NavRouteStepPager`` and the prompt of ``C3NavMapPointPicker``. Defaults to
    /// `.regularMaterial`; a thicker one keeps them legible over busy parts of the map.
    public func c3navOverlayMaterial(_ material: Material) -> some View {
        environment(\.c3navOverlayMaterial, material)
    }
}
