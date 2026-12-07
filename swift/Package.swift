// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "LightCtl",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "TuyaKit", targets: ["TuyaKit"]),
        .executable(name: "lightctl", targets: ["lightctl"]),
        .executable(name: "LightMenu", targets: ["LightMenu"]),
    ],
    targets: [
        .target(name: "TuyaKit"),
        .executableTarget(name: "lightctl", dependencies: ["TuyaKit"]),
        .executableTarget(name: "LightMenu", dependencies: ["TuyaKit"]),
    ]
)
