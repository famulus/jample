// swift-tools-version:5.9
// Jample.app: a small native window around the release stack's web UI. Build with ./build.sh,
// which runs `swift build` and wraps the binary in Jample.app.
import PackageDescription

let package = Package(
    name: "Jample",
    platforms: [.macOS("15.0")],
    targets: [
        .executableTarget(name: "Jample", path: "Sources/Jample")
    ]
)
