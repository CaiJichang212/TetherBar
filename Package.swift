// swift-tools-version: 6.1
import PackageDescription

let staticLibUSBLinkerSettings: [LinkerSetting] = [
    .unsafeFlags([
        "/opt/homebrew/lib/libusb-1.0.a",
        "-framework", "IOKit",
        "-framework", "CoreFoundation",
        "-framework", "SystemConfiguration",
        "-framework", "Security",
        "-lobjc",
    ])
]

let package = Package(
    name: "AndroidUSBMac",
    platforms: [
        .macOS(.v15)
    ],
    products: [
        .executable(name: "HelperDaemon", targets: ["HelperDaemon"]),
        .executable(name: "AndroidUSBMacApp", targets: ["AndroidUSBMacApp"]),
        .executable(name: "RNDISBridgeCLI", targets: ["RNDISBridgeCLI"]),
    ],
    targets: [
        .target(
            name: "CRNDISBridge",
            path: "Sources/CRNDISBridge",
            publicHeadersPath: "include",
            cSettings: [
                .unsafeFlags(["-I/opt/homebrew/include/libusb-1.0"]),
                .define("_DARWIN_C_SOURCE"),
            ]
        ),
        .target(
            name: "SharedIPC",
            path: "Sources/SharedIPC"
        ),
        .target(
            name: "HelperDaemonCore",
            dependencies: [
                "CRNDISBridge",
                "SharedIPC",
            ],
            path: "Sources/HelperDaemonCore",
            linkerSettings: staticLibUSBLinkerSettings
        ),
        .executableTarget(
            name: "HelperDaemon",
            dependencies: [
                "HelperDaemonCore",
            ],
            path: "Sources/HelperDaemon",
            linkerSettings: staticLibUSBLinkerSettings
        ),
        .executableTarget(
            name: "AndroidUSBMacApp",
            dependencies: [
                "SharedIPC",
            ],
            path: "Sources/AndroidUSBMacApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("UserNotifications"),
            ]
        ),
        .executableTarget(
            name: "RNDISBridgeCLI",
            dependencies: [
                "CRNDISBridge",
            ],
            path: "Sources/RNDISBridgeCLI",
            linkerSettings: staticLibUSBLinkerSettings
        ),
        .testTarget(
            name: "CRNDISBridgeTests",
            dependencies: [
                "CRNDISBridge",
            ],
            path: "Tests/CRNDISBridgeTests",
            linkerSettings: staticLibUSBLinkerSettings
        ),
        .testTarget(
            name: "SharedIPCTests",
            dependencies: [
                "SharedIPC",
            ],
            path: "Tests/SharedIPCTests"
        ),
        .testTarget(
            name: "HelperDaemonTests",
            dependencies: [
                "HelperDaemonCore",
                "SharedIPC",
                "CRNDISBridge",
            ],
            path: "Tests/HelperDaemonTests",
            linkerSettings: staticLibUSBLinkerSettings
        ),
    ],
    cLanguageStandard: .c17
)
