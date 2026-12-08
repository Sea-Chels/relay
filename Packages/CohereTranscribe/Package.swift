// swift-tools-version: 6.0
import PackageDescription

/// Cohere Transcribe 2 Nano on MLX Swift, behind the app's "Higher accuracy" speech setting
/// (see docs/cohere-prototype.md). `cohere-cli` runs it on the Mac for benchmarks.
let package = Package(
    name: "CohereTranscribe",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "CohereTranscribe", targets: ["CohereTranscribe"]),
        .executable(name: "cohere-cli", targets: ["cohere-cli"]),
    ],
    dependencies: [
        .package(url: "https://github.com/ml-explore/mlx-swift", exact: "0.33.0"),
    ],
    targets: [
        .target(
            name: "CohereTranscribe",
            dependencies: [
                .product(name: "MLX", package: "mlx-swift"),
                .product(name: "MLXNN", package: "mlx-swift"),
                .product(name: "MLXFFT", package: "mlx-swift"),
            ]
        ),
        .executableTarget(name: "cohere-cli", dependencies: ["CohereTranscribe"]),
    ]
)
