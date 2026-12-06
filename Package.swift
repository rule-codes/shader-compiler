// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "shader-compiler",
    platforms: [.macOS(.v27), .iOS(.v27), .tvOS(.v27), .watchOS(.v27), .visionOS(.v27)],
    products: [.library(name: "Shader Compiler", targets: ["Shader Compiler"])],
    dependencies: [
        .package(url: "https://github.com/rule-codes/shader", branch: "main"),
        .package(url: "https://github.com/rule-codes/apple-metal-shading-language", branch: "main"),
        .package(url: "https://github.com/rule-codes/w3c-webassembly", branch: "main"),
        .package(url: "https://github.com/rule-codes/w3c-wgsl", branch: "main"),
        .package(url: "https://github.com/rule-codes/binary", branch: "main"),
        .package(url: "https://github.com/rule-codes/byte", branch: "main"),
    ],
    targets: [
        .target(
            name: "Shader Compiler",
            dependencies: [
                .product(name: "Apple Metal Shading Language", package: "apple-metal-shading-language"),
                .product(name: "Shader", package: "shader"),
                .product(name: "W3C WebAssembly", package: "w3c-webassembly"),
                .product(name: "W3C WGSL", package: "w3c-wgsl"),
                .product(name: "Binary", package: "binary"),
                .product(name: "Byte", package: "byte"),
            ]
        ),
        .testTarget(
            name: "Shader Compiler Tests",
            dependencies: [
                .target(name: "Shader Compiler"),
                .product(name: "Byte", package: "byte"),
            ]
        ),
    ],
    swiftLanguageModes: [.v6]
)

for target in package.targets where ![.system, .binary, .plugin, .macro].contains(target.type) {
    target.swiftSettings =
        (target.swiftSettings ?? []) + [
            .strictMemorySafety(),
            .enableUpcomingFeature("ExistentialAny"),
            .enableUpcomingFeature("InternalImportsByDefault"),
            .enableUpcomingFeature("MemberImportVisibility"),
            .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
            .enableUpcomingFeature("InferIsolatedConformances"),
            .enableExperimentalFeature("Lifetimes"),
            .treatAllWarnings(as: .error),
        ]
}
