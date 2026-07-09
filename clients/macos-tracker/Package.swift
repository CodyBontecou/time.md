// swift-tools-version: 5.9
import PackageDescription

let package = Package(
  name: "ScrollCostMacTracker",
  platforms: [.macOS(.v12)],
  products: [
    .executable(name: "ScrollCostMacTracker", targets: ["ScrollCostMacTracker"])
  ],
  targets: [
    .executableTarget(name: "ScrollCostMacTracker")
  ]
)
