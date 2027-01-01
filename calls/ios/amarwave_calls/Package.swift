// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "amarwave_calls",
    platforms: [
        .iOS("13.0")
    ],
    products: [
        .library(name: "amarwave-calls", targets: ["amarwave_calls"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework")
    ],
    targets: [
        .target(
            name: "amarwave_calls",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework")
            ],
            cSettings: [
                .headerSearchPath("include/amarwave_calls")
            ]
        )
    ]
)
