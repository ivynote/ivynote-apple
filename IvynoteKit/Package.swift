// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "IvynoteKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "IvynoteKit", targets: ["IvynoteKit"]),
        .library(name: "IvynoteRender", targets: ["IvynoteRender"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-markdown.git", from: "0.5.0"),
    ],
    targets: [
        .target(
            name: "IvynoteKit",
            dependencies: [
                .product(name: "Markdown", package: "swift-markdown"),
            ]
        ),
        .target(
            name: "IvynoteRender",
            dependencies: ["IvynoteKit"]
        ),
        .testTarget(
            name: "IvynoteKitTests",
            dependencies: ["IvynoteKit"]
        ),
        .testTarget(
            name: "IvynoteRenderTests",
            dependencies: ["IvynoteRender", "IvynoteKit"]
        ),
    ]
)
