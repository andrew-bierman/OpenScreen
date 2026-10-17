// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "OpenScreen", platforms: [.macOS(.v14), .iOS(.v18), .tvOS(.v18)], products: [.library(name: "CastCore", targets: ["CastCore"])], targets: [.target(name: "CastCore"), .testTarget(name: "CastCoreTests", dependencies: ["CastCore"])])
