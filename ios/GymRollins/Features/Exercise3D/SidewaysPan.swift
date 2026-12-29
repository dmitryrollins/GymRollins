import SwiftUI
import UIKit

/// A sideways drag on part of the exercise card. It follows the player's own two rules (the wrapper is the only file that
/// may import the player, so they are repeated here): it begins only when the finger moves more sideways than up or
/// down, so the page still scrolls, and it wins over scrolling and the system's swipe back, which starts anywhere on
/// the screen. The swipe from the screen's edge keeps priority, so there is always a way back.
struct SidewaysPan: UIGestureRecognizerRepresentable {
    /// Off, the touches go to the page as if this weren't there.
    var isEnabled = true
    /// How far the finger is from where it began.
    let onChange: (CGFloat) -> Void
    /// The distance at the end; nil when the system took the drag away.
    let onEnd: (CGFloat?) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        pan.maximumNumberOfTouches = 1
        pan.isEnabled = isEnabled
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        pan.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let dx = pan.translation(in: pan.view).x
        switch pan.state {
        case .began, .changed: onChange(dx)
        case .ended: onEnd(dx)
        case .cancelled, .failed: onEnd(nil)
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && !(other is UIScreenEdgePanGestureRecognizer)
        }
    }
}
