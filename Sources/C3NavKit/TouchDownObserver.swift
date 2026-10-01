import SwiftUI
#if os(iOS)
import UIKit
import UIKit.UIGestureRecognizerSubclass
#elseif os(macOS)
import AppKit
#endif

extension View {
    /// Calls `action` as soon as a finger or mouse button goes down on the view, without
    /// getting in the way of its gestures. On iOS 17 and visionOS, does nothing.
    func onTouchDown(perform action: @escaping () -> Void) -> some View {
        modifier(TouchDownModifier(action: action))
    }
}

private struct TouchDownModifier: ViewModifier {
    let action: () -> Void

    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 18, *) {
            content.gesture(TouchDownGesture(action: action))
        } else {
            content
        }
        #elseif os(macOS)
        content.overlay {
            MouseDownObserver(action: action)
        }
        #else
        content
        #endif
    }
}

#if os(iOS)
@available(iOS 18, *)
private struct TouchDownGesture: UIGestureRecognizerRepresentable {
    let action: () -> Void

    func makeUIGestureRecognizer(context: Context) -> TouchDownRecognizer {
        let recognizer = TouchDownRecognizer()
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesBegan = false
        recognizer.delaysTouchesEnded = false
        recognizer.onTouchDown = action
        return recognizer
    }

    func updateUIGestureRecognizer(_ recognizer: TouchDownRecognizer, context: Context) {
        recognizer.onTouchDown = action
    }
}

/// Reports touches as they begin, then fails right away, so it never blocks other gestures.
private final class TouchDownRecognizer: UIGestureRecognizer {
    var onTouchDown: (() -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        onTouchDown?()
        state = .failed
    }
}
#endif

#if os(macOS)
/// A view that never takes events, but notices mouse-downs as AppKit looks for the view
/// to deliver them to.
private struct MouseDownObserver: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> ObserverView {
        ObserverView()
    }

    func updateNSView(_ view: ObserverView, context: Context) {
        view.action = action
    }

    final class ObserverView: NSView {
        var action: (() -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? {
            if frame.contains(point), NSApp.currentEvent?.type == .leftMouseDown {
                action?()
            }
            return nil
        }
    }
}
#endif
