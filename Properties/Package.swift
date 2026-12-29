// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "EditingProperties",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(name: "TextBuffer", path: ".."),
        .package(url: "https://github.com/x-sheep/swift-property-based.git", exact: "2.1.0"),
    ],
    targets: [
        .target(name: "EditingRules", dependencies: [
            .product(name: "TextBuffer", package: "TextBuffer"),
            .product(name: "TextRope", package: "TextBuffer"),
        ]),
        .testTarget(name: "EditingTests", dependencies: [
            "EditingRules",
            .product(name: "TextBuffer", package: "TextBuffer"),
            .product(name: "PropertyBased", package: "swift-property-based"),
        ]),
    ]
)
