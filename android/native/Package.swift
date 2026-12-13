// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "ParcelBridge",
    products: [
        .library(name: "ParcelBridge", type: .dynamic, targets: ["ParcelBridge"]),
    ],
    dependencies: [.package(path: "../../Packages/ParcelKit")],
    targets: [
        .target(name: "ParcelBridge", dependencies: [
            .product(name: "ParcelAppCore", package: "ParcelKit"),
            .product(name: "ParcelKit", package: "ParcelKit"),
        ]),
        .testTarget(name: "ParcelBridgeTests", dependencies: [
            "ParcelBridge",
            .product(name: "ParcelAppCore", package: "ParcelKit"),
            .product(name: "ParcelKit", package: "ParcelKit"),
        ]),
    ],
    swiftLanguageModes: [.v5]
)
