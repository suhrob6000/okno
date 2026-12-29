// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Okno",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "OknoCore", exclude: ["Guest"]),
        .executableTarget(name: "Okno", dependencies: ["OknoCore"]),
        .executableTarget(name: "OknoLauncher"),
        .executableTarget(name: "OknoStart"),
        .testTarget(name: "OknoCoreTests", dependencies: ["OknoCore", "Okno"]),
    ]
)
