// swift-tools-version: 6.0
import PackageDescription
let package = Package(name: "Wasla", platforms: [.macOS(.v15)], products: [.library(name: "WaslaCore", targets: ["WaslaCore"]), .executable(name: "WaslaMac", targets: ["WaslaMac"]), .executable(name: "wasla-devserver", targets: ["wasla-devserver"])], targets: [.target(name: "WaslaCore"), .executableTarget(name: "WaslaMac", dependencies: ["WaslaCore"]), .executableTarget(name: "wasla-camera"), .executableTarget(name: "wasla-devserver", dependencies: ["WaslaCore"]), .testTarget(name: "WaslaCoreTests", dependencies: ["WaslaCore"])])
