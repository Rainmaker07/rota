import SwiftUI
import UIKit

/// A sideways swipe that leaves up and down to the scroll view around it.
///
/// From iOS 18 on, a SwiftUI drag gesture stops a scroll view from scrolling when the finger
/// starts on it. A UIKit pan that refuses to begin on vertical movement does not.
struct SwipeAcross: ViewModifier {
    /// Called with where the swipe started and where the finger is now, across the view.
    let moved: (_ start: CGFloat, _ now: CGFloat) -> Void
    let ended: () -> Void

    @State private var isPainting = false
    /// Goes back to false by itself, also when something else takes the touch over.
    @GestureState private var isTouching = false

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.gesture(SidewaysPan(moved: moved, ended: ended))
        } else {
            content
                .simultaneousGesture(drag)
                .onChange(of: isTouching) { _, now in
                    if !now, isPainting { isPainting = false; ended() }
                }
        }
    }

    /// For iOS 17, where this gesture and scrolling get along.
    private var drag: some Gesture {
        DragGesture(minimumDistance: 14)
            .updating($isTouching) { _, state, _ in state = true }
            .onChanged { value in
                guard isPainting || abs(value.translation.width) > abs(value.translation.height) * 1.5 else { return }
                isPainting = true
                moved(value.startLocation.x, value.location.x)
            }
    }
}

@available(iOS 18.0, *)
private struct SidewaysPan: UIGestureRecognizerRepresentable {
    let moved: (CGFloat, CGFloat) -> Void
    let ended: () -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let speed = pan.velocity(in: pan.view)
            return abs(speed.x) > abs(speed.y) * 1.5
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        switch pan.state {
        case .began, .changed:
            let now = context.converter.localLocation.x
            moved(now - pan.translation(in: pan.view).x, now)
        case .ended, .cancelled, .failed:
            ended()
        default:
            break
        }
    }
}
