// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "powertracker",
    platforms: [.macOS(.v13)],
    targets: [
        // Thin C layer over IOReport (private), the SMC, the IORegistry and libproc.
        .target(
            name: "CMacPower",
            path: "Sources/CMacPower",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("CoreFoundation"),
                .linkedLibrary("IOReport"),
            ]
        ),
        .executableTarget(
            name: "powertracker",
            dependencies: ["CMacPower"],
            path: "Sources/powertracker",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
    ]
)
