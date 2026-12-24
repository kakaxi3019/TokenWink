// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "TokenBar", platforms: [.macOS(.v13)],
  targets: [
    .target(name: "Core"),
    .executableTarget(name: "TokenBar", dependencies: ["Core"]),
    .executableTarget(name: "Watcher"),
    .testTarget(name: "CoreTests", dependencies: ["Core"]),
  ])
