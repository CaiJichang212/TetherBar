import Foundation
import SharedIPC
import UserNotifications

actor ADBTriggerController {
    private var hasNotifiedForCurrentAttempt = false

    func detectADB(customPath: String?) -> ADBStatus {
        let fm = FileManager.default

        if let rawCustomPath = customPath?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawCustomPath.isEmpty {
            let expandedCustomPath = (rawCustomPath as NSString).expandingTildeInPath
            if fm.isExecutableFile(atPath: expandedCustomPath) {
                return ADBStatus(isAvailable: true, resolvedPath: expandedCustomPath)
            }
        }

        let androidSDKADB = fm.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Android/sdk/platform-tools/adb")
            .path
        let candidates = [
            "/opt/homebrew/bin/adb",
            "/usr/local/bin/adb",
            "/opt/local/bin/adb",
            androidSDKADB,
        ]
        for candidate in candidates where fm.isExecutableFile(atPath: candidate) {
            return ADBStatus(isAvailable: true, resolvedPath: candidate)
        }

        if let pathEnv = ProcessInfo.processInfo.environment["PATH"] {
            for directory in pathEnv.split(separator: ":") {
                let candidate = "\(directory)/adb"
                if fm.isExecutableFile(atPath: candidate) {
                    return ADBStatus(isAvailable: true, resolvedPath: candidate)
                }
            }
        }

        return .unavailable
    }

    func resetNotificationCooldown() {
        hasNotifiedForCurrentAttempt = false
    }

    func triggerRNDIS(targetSerial: String, customADBPath: String?) async -> ADBTriggerOutcome {
        let status = detectADB(customPath: customADBPath)
        guard let adbPath = status.resolvedPath else {
            await notifyManualToggleOnce()
            return .adbMissing
        }

        // Wait for macOS accessory approval and adb authorization before starting the command timer.
        let authorizedSerial: String
        switch await waitForAuthorizedDevice(adbPath: adbPath, preferredSerial: targetSerial) {
        case .authorized(let serial):
            authorizedSerial = serial
        case .unauthorized:
            await notifyManualToggleOnce()
            return .unauthorized
        case .timedOut:
            await notifyManualToggleOnce()
            return .timedOut
        }

        // Single function bit ONLY — never pass "rndis,adb" (throws IllegalArgumentException on Android 9-15).
        let setResult = await runCommand(
            executable: adbPath,
            arguments: ["-s", authorizedSerial, "shell", "svc", "usb", "setFunctions", "rndis"],
            timeout: .seconds(3)
        )

        if setResult.timedOut {
            await notifyManualToggleOnce()
            return .timedOut
        }

        let combinedOutput = "\(setResult.stdout)\n\(setResult.stderr)"
        if setResult.exitCode == 0 && !combinedOutput.contains("SecurityException") {
            return .succeeded
        }

        // Immediately stop retrying and attempt standard implicit tether settings intent fallback.
        let tetherIntent = await runCommand(
            executable: adbPath,
            arguments: ["-s", authorizedSerial, "shell", "am", "start", "-a", "android.settings.TETHER_SETTINGS"],
            timeout: .seconds(3)
        )
        if tetherIntent.exitCode != 0 {
            _ = await runCommand(
                executable: adbPath,
                arguments: ["-s", authorizedSerial, "shell", "am", "start", "-a", "android.settings.WIRELESS_SETTINGS"],
                timeout: .seconds(3)
            )
        }

        await notifyManualToggleOnce()
        if combinedOutput.contains("SecurityException") || setResult.exitCode != 0 {
            return .blockedFallbackSettings
        }
        return .failed(combinedOutput.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private enum DeviceWaitResult {
        case authorized(String)
        case unauthorized
        case timedOut
    }

    private func waitForAuthorizedDevice(adbPath: String, preferredSerial: String) async -> DeviceWaitResult {
        let deadline = ContinuousClock.now + .seconds(20)

        while ContinuousClock.now < deadline {
            if Task.isCancelled {
                return .timedOut
            }

            let devices = await runCommand(
                executable: adbPath,
                arguments: ["devices"],
                timeout: .seconds(3)
            )
            if devices.exitCode == 0 {
                let parsed = parseDevicesOutput(devices.stdout)
                if !preferredSerial.isEmpty, let state = parsed[preferredSerial] {
                    if state == "device" {
                        return .authorized(preferredSerial)
                    }
                    if state == "unauthorized" {
                        return .unauthorized
                    }
                }
                let physicalDevices = parsed.filter { !$0.key.hasPrefix("emulator-") }
                if let match = physicalDevices.first(where: { $0.value == "device" }) {
                    return .authorized(match.key)
                }
                if physicalDevices.values.contains("unauthorized") {
                    return .unauthorized
                }
            }

            try? await Task.sleep(for: .milliseconds(500))
        }

        return .timedOut
    }

    private func parseDevicesOutput(_ output: String) -> [String: String] {
        var result: [String: String] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.hasPrefix("List of devices") || trimmed.hasPrefix("*") {
                continue
            }
            let parts = trimmed.split(whereSeparator: \.isWhitespace)
            if parts.count >= 2 {
                result[String(parts[0])] = String(parts[1])
            }
        }
        return result
    }

    private struct CommandOutput: Sendable {
        let exitCode: Int32
        let stdout: String
        let stderr: String
        let timedOut: Bool
    }

    private func runCommand(
        executable: String,
        arguments: [String],
        timeout: Duration
    ) async -> CommandOutput {
        await withCheckedContinuation { continuation in
            let process = Process()
            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            let completionState = ContinuationGuard()

            let timeoutTask = Task {
                try? await Task.sleep(for: timeout)
                guard completionState.tryComplete() else { return }
                if process.isRunning {
                    process.terminate()
                }
                continuation.resume(returning: CommandOutput(exitCode: -1, stdout: "", stderr: "", timedOut: true))
            }

            process.terminationHandler = { finishedProcess in
                timeoutTask.cancel()
                guard completionState.tryComplete() else { return }
                let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                let stdout = String(data: outData, encoding: .utf8) ?? ""
                let stderr = String(data: errData, encoding: .utf8) ?? ""
                continuation.resume(returning: CommandOutput(
                    exitCode: finishedProcess.terminationStatus,
                    stdout: stdout,
                    stderr: stderr,
                    timedOut: false
                ))
            }

            do {
                try process.run()
            } catch {
                timeoutTask.cancel()
                if completionState.tryComplete() {
                    continuation.resume(returning: CommandOutput(
                        exitCode: -1,
                        stdout: "",
                        stderr: error.localizedDescription,
                        timedOut: false
                    ))
                }
            }
        }
    }

    private func notifyManualToggleOnce() async {
        guard !hasNotifiedForCurrentAttempt else { return }
        hasNotifiedForCurrentAttempt = true

        guard Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        let authorizationStatus: UNAuthorizationStatus = await withCheckedContinuation { continuation in
            center.getNotificationSettings { settings in
                continuation.resume(returning: settings.authorizationStatus)
            }
        }
        if authorizationStatus == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound])
        }

        let content = UNMutableNotificationContent()
        content.title = "Android-USB-Mac"
        content.body = "请在 Android 手机通知栏手动开启「USB 网络共享」"
        content.sound = .default

        let bundlePrefix = Bundle.main.bundleIdentifier ?? "com.androidusbmac"
        let request = UNNotificationRequest(
            identifier: "\(bundlePrefix).manual-toggle",
            content: content,
            trigger: nil
        )
        try? await center.add(request)
    }
}

private final class ContinuationGuard: @unchecked Sendable {
    private let lock = NSLock()
    private var completed = false

    func tryComplete() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if completed { return false }
        completed = true
        return true
    }
}
