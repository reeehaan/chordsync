// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "vocal_mix",
    platforms: [
        .iOS("13.0")
    ],
    products: [
        .library(name: "vocal-mix", targets: ["vocal_mix"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework")
    ],
    targets: [
        .target(
            name: "vocal_mix",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework")
            ]
        )
    ]
)
