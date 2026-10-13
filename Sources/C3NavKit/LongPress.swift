import SwiftUI
#if os(iOS)
import UIKit
#endif

extension View {
    /// Calls `action` with the location of a long press, as soon as the press is long
    /// enough, alongside the view's other gestures. Moving the finger cancels it.
    func onLongPress(isEnabled: Bool, perform action: @escaping (CGPoint) -> Void) -> some View {
        modifier(LongPressModifier(isEnabled: isEnabled, action: action))
    }
}

private struct LongPressModifier: ViewModifier {
    let isEnabled: Bool
    let action: (CGPoint) -> Void
    /// Whether the current press reported its location already.
    @State private var hasFired = false

    func body(content: Content) -> some View {
        #if os(iOS)
        // UIKit's recognizer knows where the press is without the finger moving.
        content.gesture(LongPressRecognizerGesture(isEnabled: isEnabled, action: action))
        #else
        content.simultaneousGesture(
            LongPressGesture(minimumDuration: 0.5)
                .sequenced(before: DragGesture(minimumDistance: 0))
                .onChanged { value in
                    if case .second(true, let drag?) = value, !hasFired {
                        hasFired = true
                        action(drag.startLocation)
                    }
                }
                .onEnded { _ in hasFired = false },
            isEnabled: isEnabled
        )
        #endif
    }
}

#if os(iOS)
private struct LongPressRecognizerGesture: UIGestureRecognizerRepresentable {
    let isEnabled: Bool
    let action: (CGPoint) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = 0.5
        recognizer.cancelsTouchesInView = false
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        if recognizer.state == .began {
            action(context.converter.localLocation)
        }
    }

    /// Lets panning and zooming go on alongside.
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }
    }
}
#endif
