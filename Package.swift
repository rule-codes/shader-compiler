// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "shader-compiler",
    platforms: [.macOS(.v27), .iOS(.v27), .tvOS(.v27), .watchOS(.v27), .visionOS(.v27)],
    products: [
        .library(name: "Shader Compiler", targets: ["Shader Compiler"]),
        .library(name: "Shader Compiler Package", targets: ["Shader Compiler Package"]),
    ],
    traits: [
        .trait(
            name: "Package",
            description: "Shader Compiler Package: compiles the kernels of a package's targets with a Swift toolchain and writes the generated files. Takes git, process, file-system and package."
        )
    ],
    dependencies: [
        .package(url: "https://github.com/rule-codes/shader", branch: "main"),
        .package(url: "https://github.com/rule-codes/apple-metal-shading-language", branch: "main"),
        .package(url: "https://github.com/rule-codes/w3c-webassembly", branch: "main"),
        .package(url: "https://github.com/rule-codes/w3c-wgsl", branch: "main"),
        .package(url: "https://github.com/rule-codes/binary", branch: "main"),
        .package(url: "https://github.com/rule-codes/byte", branch: "main"),
        .package(url: "https://github.com/rule-codes/either", branch: "main"),
        .package(url: "https://github.com/rule-codes/file-system", branch: "main"),
        .package(url: "https://github.com/rule-codes/git", branch: "main"),
        .package(url: "https://github.com/rule-codes/package", branch: "main"),
        .package(url: "https://github.com/rule-codes/process", branch: "main"),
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
        .target(
            name: "Shader Compiler Package",
            dependencies: [
                .target(name: "Shader Compiler"),
                .product(name: "Byte", package: "byte", condition: .when(traits: ["Package"])),
                .product(name: "Either", package: "either", condition: .when(traits: ["Package"])),
                .product(name: "File System", package: "file-system", condition: .when(traits: ["Package"])),
                .product(name: "Git", package: "git", condition: .when(traits: ["Package"])),
                .product(name: "Git Client", package: "git", condition: .when(traits: ["Package"])),
                .product(name: "Package", package: "package", condition: .when(traits: ["Package"])),
                .product(name: "Process", package: "process", condition: .when(traits: ["Package"])),
            ]
        ),
        .testTarget(
            name: "Shader Compiler Package Tests",
            dependencies: [
                .target(name: "Shader Compiler"),
                .target(name: "Shader Compiler Package"),
                .product(name: "File System", package: "file-system", condition: .when(traits: ["Package"])),
                .product(name: "Git", package: "git", condition: .when(traits: ["Package"])),
                .product(name: "Git Client", package: "git", condition: .when(traits: ["Package"])),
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
