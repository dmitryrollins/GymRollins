// swift-tools-version: 6.0
import PackageDescription

// A copy of an upstream player (see UPSTREAM.md). Swift 5 mode, as upstream builds it.
let package = Package(
  name: "ExercisePlayer",
  platforms: [.iOS(.v18)],
  products: [
    .library(name: "ExercisePlayer", targets: ["ExercisePlayer"])
  ],
  targets: [
    .target(name: "ExercisePlayer", swiftSettings: [.swiftLanguageMode(.v5)])
  ]
)
