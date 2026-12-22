// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CoreAIVLMRecipeDemo",
    platforms: [.macOS("27.0")],
    products: [
        .executable(name: "coreai-vlm-recipe", targets: ["coreai-vlm-recipe"]),
    ],
    dependencies: [
        .package(
            url: "https://github.com/apple/coreai-models.git",
            revision: "3c4d33f5523b4163ad647cebf9922e472a9c374a"
        ),
    ],
    targets: [
        .executableTarget(
            name: "coreai-vlm-recipe",
            dependencies: [
                .product(name: "CoreAILM", package: "coreai-models"),
            ],
            path: "Sources/coreai-vlm-recipe"
        ),
    ]
)
