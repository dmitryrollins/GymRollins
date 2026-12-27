import Testing
import UIKit
@testable import GymRollins

/// Which touches the exercise card's sideways drag takes from the page and the system.
@MainActor
@Suite struct SidewaysPanTests {
    private final class MovingPan: UIPanGestureRecognizer {
        var speed = CGPoint.zero
        override func velocity(in view: UIView?) -> CGPoint { speed }
    }

    private let coordinator = SidewaysPan.Coordinator()

    @Test func itBeatsAScrollAndTheSwipeBackFromAnywhere() {
        let pan = UIPanGestureRecognizer()
        #expect(coordinator.gestureRecognizer(pan, shouldBeRequiredToFailBy: UIScrollView().panGestureRecognizer))
        #expect(coordinator.gestureRecognizer(pan, shouldBeRequiredToFailBy: UIPanGestureRecognizer()))
    }

    @Test func itGivesWayToTheSwipeFromTheScreensEdge() {
        #expect(!coordinator.gestureRecognizer(UIPanGestureRecognizer(),
                                               shouldBeRequiredToFailBy: UIScreenEdgePanGestureRecognizer()))
    }

    @Test func itDoesNotHoldBackATap() {
        #expect(!coordinator.gestureRecognizer(UIPanGestureRecognizer(),
                                               shouldBeRequiredToFailBy: UITapGestureRecognizer()))
    }

    @Test(arguments: [
        (CGPoint.zero, false), (CGPoint(x: 80, y: 20), true), (CGPoint(x: -80, y: 20), true),
        (CGPoint(x: 20, y: -80), false), (CGPoint(x: 50, y: 50), false),
    ]) func itBeginsOnlyWhenMovingMoreSidewaysThanUpOrDown(speed: CGPoint, begins: Bool) {
        let pan = MovingPan()
        pan.speed = speed
        #expect(coordinator.gestureRecognizerShouldBegin(pan) == begins)
    }
}
