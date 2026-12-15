// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "dbvol",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "DBVolCore"),
        .executableTarget(name: "dbvol", dependencies: ["DBVolCore"]),
        .testTarget(name: "DBVolCoreTests", dependencies: ["DBVolCore"]),
    ]
)
