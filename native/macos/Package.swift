// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ZhijinhuaNativeCompare",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ZhijinhuaNativeCompare", targets: ["ZhijinhuaNativeCompareApp"]),
        .executable(name: "zhijinhua-native-compare", targets: ["ZhijinhuaNativeCompareCLI"]),
        .library(name: "NativeCompareCore", targets: ["NativeCompareCore"])
    ],
    targets: [
        .target(
            name: "NativeCompareCore",
            resources: [.process("Resources")]
        ),
        .executableTarget(
            name: "ZhijinhuaNativeCompareApp",
            dependencies: ["NativeCompareCore"]
        ),
        .executableTarget(
            name: "ZhijinhuaNativeCompareCLI",
            dependencies: ["NativeCompareCore"]
        ),
        .testTarget(
            name: "NativeCompareCoreTests",
            dependencies: ["NativeCompareCore"]
        )
    ]
)