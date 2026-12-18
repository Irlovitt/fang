// swift-tools-version:5.9
import PackageDescription

var targets: [Target] = [
    .target(name: "FangCore"),
    .executableTarget(name: "FangCheck", dependencies: ["FangCore"]),
]
#if os(macOS)
targets.append(.executableTarget(name: "Fang", dependencies: ["FangCore"]))
#endif

let package = Package(
    name: "Fang",
    platforms: [.macOS(.v13)],
    products: [.library(name: "FangCore", targets: ["FangCore"])],
    targets: targets
)
