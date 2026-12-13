// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Blukick",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "Blukick",
            linkerSettings: [
                .linkedFramework("IOBluetooth"),
                .linkedFramework("ServiceManagement"),
            ]
        )
    ]
)
