// swift-tools-version:5.9
// The app compiles Core/ directly (see project.yml). This package exists so the
// money logic can also be tested without a Mac: `swift test`.
import PackageDescription

let package = Package(
    name: "GlidepathCore",
    products: [.library(name: "GlidepathCore", targets: ["GlidepathCore"])],
    targets: [
        .target(name: "GlidepathCore", path: "Core/Sources"),
        .testTarget(name: "GlidepathCoreTests", dependencies: ["GlidepathCore"], path: "Core/Tests"),
    ]
)
