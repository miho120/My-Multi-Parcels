// swift-tools-version: 6.2
import PackageDescription

// Cała logika aplikacji, kompilowana i testowana także na Linuksie.
// Tryb języka 5: Xcode kompiluje łagodnie, a ścisłą współbieżność wymuszają flagi w buildach linuksowych
// (`swift build -Xswiftc -strict-concurrency=complete -Xswiftc -warnings-as-errors`).
let package = Package(
    name: "ParcelKit",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "ParcelKit", targets: ["ParcelKit"]),
        .library(name: "ParcelAppCore", targets: ["ParcelAppCore"]),
    ],
    targets: [
        .target(name: "ParcelKit"),
        .target(name: "ParcelAppCore", dependencies: ["ParcelKit"]),
        .executableTarget(name: "parcelctl", dependencies: ["ParcelKit"]),
        .testTarget(name: "ParcelKitTests", dependencies: ["ParcelKit"]),
        .testTarget(name: "ParcelAppCoreTests", dependencies: ["ParcelAppCore", "ParcelKit"]),
    ],
    swiftLanguageModes: [.v5]
)
