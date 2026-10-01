import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

extension View {
    /// Mouse wheel zooms around the pointer, and two-finger trackpad scrolling pans
    /// (on macOS, ⌘ + scrolling zooms instead). Does nothing where no pointer device
    /// scrolling is available.
    func scrollWheelNavigation(model: C3NavMapModel) -> some View {
        modifier(ScrollWheelNavigation(model: model))
    }
}

private struct ScrollWheelNavigation: ViewModifier {
    let model: C3NavMapModel

    /// Zoom levels per line scrolled with a (non-precise) mouse wheel.
    static let zoomPerLine = 0.5
    /// Zoom levels per point scrolled with a precise device, e.g. a trackpad.
    static let zoomPerPoint = 0.01

    func body(content: Content) -> some View {
        #if os(macOS)
        content.overlay {
            ScrollWheelReceiver { event, location in
                handle(event, at: location)
            }
        }
        #elseif os(iOS)
        if #available(iOS 18, *) {
            content
                .gesture(PointerScrollGesture(scrollTypes: .discrete) { translation, location in
                    model.zoom(by: translation.height * Self.zoomPerPoint, around: location)
                })
                .gesture(PointerScrollGesture(scrollTypes: .continuous) { translation, _ in
                    model.pan(by: translation)
                } onEnd: { velocity in
                    model.fling(velocity: velocity)
                })
        } else {
            content
        }
        #else
        content
        #endif
    }

    #if os(macOS)
    private func handle(_ event: NSEvent, at location: CGPoint) {
        if event.hasPreciseScrollingDeltas && !event.modifierFlags.contains(.command) {
            model.pan(by: CGSize(width: event.scrollingDeltaX, height: event.scrollingDeltaY))
        } else {
            let zoomPerUnit = event.hasPreciseScrollingDeltas ? Self.zoomPerPoint : Self.zoomPerLine
            model.zoom(by: event.scrollingDeltaY * zoomPerUnit, around: location)
        }
    }
    #endif
}

#if os(macOS)
/// A transparent view that receives scroll events and lets everything else through to
/// the SwiftUI gestures underneath.
private struct ScrollWheelReceiver: NSViewRepresentable {
    let onScroll: (NSEvent, CGPoint) -> Void

    func makeNSView(context: Context) -> ReceiverView {
        ReceiverView()
    }

    func updateNSView(_ view: ReceiverView, context: Context) {
        view.onScroll = onScroll
    }

    final class ReceiverView: NSView {
        var onScroll: ((NSEvent, CGPoint) -> Void)?

        // Match SwiftUI's coordinates: origin at the top left.
        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            NSApp.currentEvent?.type == .scrollWheel ? super.hitTest(point) : nil
        }

        override func scrollWheel(with event: NSEvent) {
            onScroll?(event, convert(event.locationInWindow, from: nil))
        }
    }
}
#endif

#if os(iOS)
/// Reports scrolling from a mouse wheel (`.discrete`) or trackpad (`.continuous`) as
/// translation deltas, and the velocity when the fingers lift. Ignores touches.
@available(iOS 18, *)
private struct PointerScrollGesture: UIGestureRecognizerRepresentable {
    let scrollTypes: UIScrollTypeMask
    let onScroll: (CGSize, CGPoint) -> Void
    var onEnd: ((CGSize) -> Void)? = nil

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.allowedScrollTypesMask = scrollTypes
        recognizer.allowedTouchTypes = []
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        if recognizer.state == .ended {
            let velocity = recognizer.velocity(in: recognizer.view)
            onEnd?(CGSize(width: velocity.x, height: velocity.y))
        }
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        let translation = recognizer.translation(in: recognizer.view)
        recognizer.setTranslation(.zero, in: recognizer.view)
        onScroll(CGSize(width: translation.x, height: translation.y), context.converter.localLocation)
    }
}
#endif
