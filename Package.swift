// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AchaI",
    platforms: [.macOS("14.4")],
    products: [
        .library(name: "AchaiCore", targets: ["AchaiCore"]),
        .executable(name: "acha", targets: ["acha"]),
        .executable(name: "AchaI", targets: ["AchaI"]),
    ],
    targets: [
        .target(name: "AchaiCore"),
        // Command-line front end: the same engine the app uses, for checking results against `find`.
        .executableTarget(name: "acha", dependencies: ["AchaiCore"]),
        // The window. `scripts/montar-app.sh` wraps it into Acha.i.app.
        .executableTarget(name: "AchaI", dependencies: ["AchaiCore"]),
        .testTarget(name: "AchaiCoreTests", dependencies: ["AchaiCore"]),
    ]
)
