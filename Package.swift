// swift-tools-version: 6.0
import PackageDescription

// The interpreter's inner loop works on raw pointers. Exclusivity and bounds
// checks there cost more than the work itself, so release builds drop them.
let coreFlags: [SwiftSetting] = [
    .swiftLanguageMode(.v5),
    .unsafeFlags(["-Ounchecked", "-enforce-exclusivity=unchecked"], .when(configuration: .release)),
]

var products: [Product] = [
    .library(name: "IPodCore", targets: ["IPodCore"]),
    .executable(name: "ipodsim", targets: ["ipodsim"]),
]
var targets: [Target] = [
    .target(name: "IPodCore", swiftSettings: coreFlags),
    .executableTarget(name: "ipodsim", dependencies: ["IPodCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    .testTarget(name: "IPodCoreTests", dependencies: ["IPodCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
]

#if os(macOS)
products.append(.executable(name: "iPodSimulator", targets: ["iPodSimulator"]))
targets.append(.executableTarget(name: "iPodSimulator", dependencies: ["IPodCore"], path: "Sources/MacApp", swiftSettings: [.swiftLanguageMode(.v5)]))
#endif

let package = Package(
    name: "iPodSim",
    platforms: [.macOS(.v14)],
    products: products,
    targets: targets
)
