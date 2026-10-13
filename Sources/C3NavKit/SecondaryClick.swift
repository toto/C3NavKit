import SwiftUI
#if os(macOS)
import AppKit
#endif

extension View {
    /// Calls `action` with the location of a secondary (right or control) click on the Mac.
    /// Does nothing elsewhere.
    func secondaryClick(isEnabled: Bool, perform action: @escaping (CGPoint) -> Void) -> some View {
        #if os(macOS)
        overlay {
            if isEnabled {
                SecondaryClickReceiver(onClick: action)
            }
        }
        #else
        self
        #endif
    }
}

#if os(macOS)
/// A transparent view that receives secondary clicks and lets everything else through to
/// the SwiftUI gestures underneath.
private struct SecondaryClickReceiver: NSViewRepresentable {
    let onClick: (CGPoint) -> Void

    func makeNSView(context: Context) -> ReceiverView {
        ReceiverView()
    }

    func updateNSView(_ view: ReceiverView, context: Context) {
        view.onClick = onClick
    }

    final class ReceiverView: NSView {
        var onClick: ((CGPoint) -> Void)?

        // Match SwiftUI's coordinates: origin at the top left.
        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent else { return nil }
            let isSecondary = event.type == .rightMouseDown
                || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
            return isSecondary ? super.hitTest(point) : nil
        }

        override func rightMouseDown(with event: NSEvent) {
            onClick?(convert(event.locationInWindow, from: nil))
        }

        override func mouseDown(with event: NSEvent) {
            onClick?(convert(event.locationInWindow, from: nil))
        }
    }
}
#endif
