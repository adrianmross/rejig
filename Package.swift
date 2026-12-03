// swift-tools-version:5.9
import PackageDescription

let package = Package(
  name: "rejig",
  platforms: [.macOS(.v13)],
  dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle", from: "2.6.0")],
  targets: [
    .target(name: "TileCore"),
    .target(name: "CVirtualDisplay"),
    .executableTarget(name: "rejig", dependencies: ["TileCore", "CVirtualDisplay", .product(name: "Sparkle", package: "Sparkle")]),
    .executableTarget(name: "awkward"),
    .testTarget(name: "TileCoreTests", dependencies: ["TileCore"]),
    .testTarget(name: "RejigTests", dependencies: ["rejig"]),
  ]
)
