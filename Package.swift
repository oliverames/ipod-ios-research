// swift-tools-version: 6.0
import PackageDescription

// The interpreter's inner loop works on raw pointers. Exclusivity and bounds
// checks there cost more than the work itself, so release builds drop them.
let coreFlags: [SwiftSetting] = [
    .swiftLanguageMode(.v5),
    .unsafeFlags(["-Ounchecked", "-enforce-exclusivity=unchecked"], .when(configuration: .release)),
]

var products: [Product] = [
    .library(name: "IPodCore", targets: ["IPodCore", "IPodLibrary"]),
    .executable(name: "ipodsim", targets: ["ipodsim"]),
]
var targets: [Target] = [
    .target(name: "IPodCore", swiftSettings: coreFlags),
    .executableTarget(name: "ipodsim", dependencies: ["IPodCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    .target(name: "IPodLibrary", dependencies: ["IPodCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    .testTarget(name: "IPodCoreTests", dependencies: ["IPodCore", "IPodLibrary"], swiftSettings: [.swiftLanguageMode(.v5)]),
]

#if os(macOS)
products.append(.executable(name: "iPodSimulator", targets: ["iPodSimulator"]))
products.append(.executable(name: "ipodfiles", targets: ["ipodfiles"]))
targets.append(.target(name: "IPodImport", dependencies: ["IPodCore", "IPodLibrary"], swiftSettings: [.swiftLanguageMode(.v5)]))
targets.append(.executableTarget(name: "ipodfiles", dependencies: ["IPodCore", "IPodLibrary", "IPodImport"], swiftSettings: [.swiftLanguageMode(.v5)]))
targets.append(.executableTarget(name: "iPodSimulator", dependencies: ["IPodCore", "IPodLibrary", "IPodImport"], path: "Sources/MacApp", swiftSettings: [.swiftLanguageMode(.v5)]))
#endif

let package = Package(
    name: "iPodSim",
    platforms: [.macOS("27.0")],
    products: products,
    targets: targets
)
