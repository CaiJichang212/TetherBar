// swift-tools-version: 6.1
import Foundation
import PackageDescription

private func resolveLibUSBPaths() -> (includeDir: String, staticLib: String) {
    let fm = FileManager.default
    let env = ProcessInfo.processInfo.environment

    var candidatePrefixes: [String] = []
    if let explicit = env["LIBUSB_PREFIX"], !explicit.isEmpty {
        candidatePrefixes.append(explicit)
    }
    if let brewPrefix = env["HOMEBREW_PREFIX"], !brewPrefix.isEmpty {
        candidatePrefixes.append(brewPrefix)
        candidatePrefixes.append("\(brewPrefix)/opt/libusb")
    }
    candidatePrefixes.append(contentsOf: [
        "/opt/homebrew",
        "/opt/homebrew/opt/libusb",
        "/usr/local",
        "/usr/local/opt/libusb",
        "/opt/local",
    ])

    for prefix in candidatePrefixes {
        let trimmed = prefix.hasSuffix("/") ? String(prefix.dropLast()) : prefix
        let includeDir = "\(trimmed)/include/libusb-1.0"
        let headerFile = "\(includeDir)/libusb.h"
        let staticLib = "\(trimmed)/lib/libusb-1.0.a"
        if fm.fileExists(atPath: headerFile) && fm.fileExists(atPath: staticLib) {
            return (includeDir: includeDir, staticLib: staticLib)
        }
    }

    let fallbackPrefix = env["LIBUSB_PREFIX"] ?? env["HOMEBREW_PREFIX"] ?? "/opt/homebrew"
    let trimmedFallback = fallbackPrefix.hasSuffix("/") ? String(fallbackPrefix.dropLast()) : fallbackPrefix
    return (
        includeDir: "\(trimmedFallback)/include/libusb-1.0",
        staticLib: "\(trimmedFallback)/lib/libusb-1.0.a"
    )
}

let libUSBPaths = resolveLibUSBPaths()

let staticLibUSBLinkerSettings: [LinkerSetting] = [
    .unsafeFlags([
        libUSBPaths.staticLib,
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
                .unsafeFlags(["-I\(libUSBPaths.includeDir)"]),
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
