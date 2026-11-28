// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "SLSSMac",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "SLSSMac",
            path: "Sources/SLSSMac",
            resources: [
                // Vendor assets from the official SL-SS distribution:
                // the battery photo used for sensor positions, and the two
                // reference discharge curves the report compares against.
                .process("Resources")
            ]
        )
    ]
)
