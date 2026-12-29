# Upstream

The 3D exercise player is copied from [TalktoFit 3D exercises](https://github.com/cihataykas/talktofit-3d-exercises),
version 2.0.2, commit `bb23e63eb1ffb52d192842584e12abadb783ffe4`, folder `swift/Sources/ExercisePlayer`.
MIT licence, in [LICENSE](LICENSE).

It is a copy and not a remote package: a remote one would clone the whole repository (over 200 MB) and our builds
would break if it disappeared.

## Copied

`ExerciseLibrary.swift`, `ExerciseMesh.swift`, `ExercisePlayerView.swift`, `Studio.swift`.

## Left out

`ExercisePlayer.swift`, upstream's SwiftUI wrapper. Its type has the module's name, and it doesn't pass on the ready
and error callbacks, so the app wraps `ExercisePlayerView` itself.

## Our changes

`Package.swift` is ours. In `ExercisePlayerView.swift`, so the body can sit in a page that scrolls:

- A drag turns the body only when it starts sideways (`startsTurn`, `gestureRecognizerShouldBegin`); up and down
  still scrolls the page. Upstream takes every drag.
- That drag wins over any other pan, including the system's swipe back, but not the swipe from the screen's edge
  (`turnBeats`, `gestureRecognizer(_:shouldBeRequiredToFailBy:)`). Upstream wins over scroll views only.
- The slow rotation stops when a drag, pinch or tap is recognized (`orbit`, `pinch`, `tap`), so scrolling the page past
  the body leaves it turning. Upstream stops it on any touch, in `gestureRecognizer(_:shouldReceive:)`, which is gone.
