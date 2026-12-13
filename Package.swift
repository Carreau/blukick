// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Blukick",
    platforms: [.macOS(.v13)],
    targets: [
        // Pure logic (history, retry policy, formatting): no Bluetooth, testable in CI.
        .target(name: "BlukickCore"),
        .executableTarget(
            name: "Blukick",
            dependencies: ["BlukickCore"],
            linkerSettings: [
                .linkedFramework("IOBluetooth"),
                .linkedFramework("ServiceManagement"),
            ]
        ),
        .testTarget(name: "BlukickCoreTests", dependencies: ["BlukickCore"]),
    ],
    swiftLanguageModes: [.v5]
)
