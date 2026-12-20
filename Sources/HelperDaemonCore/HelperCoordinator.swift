import CRNDISBridge
import Darwin
import Dispatch
import Foundation
import SharedIPC
import SystemConfiguration

// MARK: - Pure Testable Cooldown & State Machine Helpers

public struct DeviceKey: Hashable, Sendable {
    public var serial: String
    public var locationID: UInt32

    public init(serial: String, locationID: UInt32) {
        self.serial = serial
        self.locationID = locationID
    }
}

public struct CooldownTracker: Sendable, Equatable {
    public let cooldownSeconds: TimeInterval
    private var lastDisconnectByDevice: [DeviceKey: Date] = [:]

    public init(cooldownSeconds: TimeInterval = 15.0) {
        self.cooldownSeconds = cooldownSeconds
    }

    public mutating func recordDisconnect(for key: DeviceKey, at date: Date = Date()) {
        lastDisconnectByDevice[key] = date
    }

    public func isInCooldown(for key: DeviceKey, at date: Date = Date()) -> Bool {
        guard let last = lastDisconnectByDevice[key] else {
            return false
        }
        let elapsed = date.timeIntervalSince(last)
        return elapsed >= 0 && elapsed < cooldownSeconds
    }

    public mutating func clear(for key: DeviceKey) {
        lastDisconnectByDevice.removeValue(forKey: key)
    }

    public mutating func clearAll() {
        lastDisconnectByDevice.removeAll()
    }
}

public enum StateMachineRules {
    /// Returns true if transitioning from `current` to `next` follows the
    /// state machine contract defined in docs/architecture.md §6.
    public static func isValidTransition(from current: ConnectionPhase, to next: ConnectionPhase) -> Bool {
        if current == next { return true }
        switch (current, next) {
        case (.idle, .deviceDetected),
             (.idle, .disconnecting):
            return true
        case (.deviceDetected, .negotiatingLink),
             (.deviceDetected, .waitingUserToggle),
             (.deviceDetected, .adbTriggering),
             (.deviceDetected, .disconnecting),
             (.deviceDetected, .idle):
            return true
        case (.adbTriggering, .negotiatingLink),
             (.adbTriggering, .waitingUserToggle),
             (.adbTriggering, .disconnecting),
             (.adbTriggering, .idle):
            return true
        case (.waitingUserToggle, .negotiatingLink),
             (.waitingUserToggle, .disconnecting),
             (.waitingUserToggle, .idle):
            return true
        case (.negotiatingLink, .configuringNetwork),
             (.negotiatingLink, .error),
             (.negotiatingLink, .disconnecting):
            return true
        case (.configuringNetwork, .connected),
             (.configuringNetwork, .error),
             (.configuringNetwork, .disconnecting):
            return true
        case (.connected, .disconnecting):
            return true
        case (.disconnecting, .idle):
            return true
        case (.error, .idle),
             (.error, .disconnecting):
            return true
        default:
            return false
        }
    }

    /// Vendor-agnostic candidate selection: prefers tethering-ready devices first, then ADB-only devices.
    public static func selectPreferredCandidateIndex(from candidates: [(vid: UInt16, hasTethering: Bool)]) -> Int? {
        guard !candidates.isEmpty else { return nil }
        if let anyTether = candidates.firstIndex(where: { $0.hasTethering }) {
            return anyTether
        }
        return 0
    }
}

// MARK: - HelperCoordinator Actor

public actor HelperCoordinator {
    public nonisolated let executor: DispatchQueueExecutor
    public nonisolated var unownedExecutor: UnownedSerialExecutor {
        executor.asUnownedSerialExecutor()
    }

    private let stateStore: StateStore
    private let networkManager: NetworkConfigManager
    private var ipcServer: HelperIPCServer?
    private var usbMonitor: USBDeviceMonitor?

    private var config: AppConfig = .default
    private var snapshot: ConnectionSnapshot = .idle
    private var persistedState: HelperPersistedState?
    private var cooldownTracker = CooldownTracker(cooldownSeconds: 15.0)
    private var priorityDriftBreaker = PriorityDriftBreaker(windowSeconds: 30.0, maxTriggers: 3)

    // Strictly isolated to this actor's serial DispatchQueueExecutor.
    private var activeBridge: OpaquePointer?
    private var activeDeviceKey: DeviceKey?
    private var statsTimer: DispatchSourceTimer?
    private var lastStats = rndis_bridge_stats_t()
    private var lastStatsDate: Date?
    private var dynamicStore: SCDynamicStore?
    private var pendingReorderWorkItem: DispatchWorkItem?
    private var isStarted = false

    public init(
        executor: DispatchQueueExecutor = DispatchQueueExecutor(),
        stateStore: StateStore = StateStore(),
        networkManager: NetworkConfigManager = NetworkConfigManager()
    ) {
        self.executor = executor
        self.stateStore = stateStore
        self.networkManager = networkManager
    }

    // MARK: - Lifecycle

    public func start() {
        guard !isStarted else { return }
        isStarted = true
        log("Starting HelperCoordinator")

        // 1. Startup orphan self-heal from state.json before accepting connections.
        performStartupSelfHeal()

        // 2. Start IPC server on the same serial controlQueue.
        let ipc = HelperIPCServer(
            queue: executor.queue,
            onCommand: { [weak self] clientFD, envelope in
                guard let self else { return }
                self.assumeIsolated { isolatedSelf in
                    isolatedSelf.handleCommand(envelope, from: clientFD)
                }
            },
            onClientConnected: { [weak self] clientFD in
                guard let self else { return }
                self.assumeIsolated { isolatedSelf in
                    isolatedSelf.ipcServer?.send(.stateChanged(isolatedSelf.snapshot), to: clientFD)
                }
            }
        )
        self.ipcServer = ipc
        let ipcStarted = ipc.start()
        log("IPC server started=\(ipcStarted)")

        // 3. Register SCDynamicStore watcher for ServiceOrder / PrimaryInterface drift.
        startDynamicStoreWatcher()

        // 4. Register USBDeviceMonitor + IORegisterForSystemPower on the same controlQueue.
        let monitor = USBDeviceMonitor(
            queue: executor.queue,
            callbacks: USBDeviceMonitorCallbacks(
                onTopologyChanged: { [weak self] in
                    guard let self else { return }
                    self.assumeIsolated { isolatedSelf in
                        isolatedSelf.handleTopologyChanged()
                    }
                },
                onSystemWillSleep: { [weak self] in
                    guard let self else { return }
                    self.assumeIsolated { isolatedSelf in
                        isolatedSelf.performAtomicTeardownSync(deviceUnplugged: false, recordCooldown: false)
                    }
                },
                onSystemHasPoweredOn: { [weak self] in
                    guard let self else { return }
                    self.assumeIsolated { isolatedSelf in
                        isolatedSelf.handleTopologyChanged()
                    }
                }
            )
        )
        self.usbMonitor = monitor
        monitor.start()
        log("USBDeviceMonitor started")

        // 5. Initial scan.
        handleTopologyChanged()
    }

    public func cleanupOnly() {
        performStartupSelfHeal()
        performAtomicTeardownSync(deviceUnplugged: false, recordCooldown: false)
    }

    // MARK: - Startup Self-Heal & Teardown

    private func performStartupSelfHeal() {
        guard let staleState = try? stateStore.load() else {
            return
        }
        rollbackPersistedState(staleState, deviceUnplugged: false)
        try? stateStore.clear()
        persistedState = nil
    }

    private func rollbackPersistedState(_ state: HelperPersistedState, deviceUnplugged: Bool) {
        // 1. Tear down pf sub-anchor (NEVER calls `pfctl -d`).
        networkManager.teardownPFAnchor(token: state.pfToken)

        // 2. Stop active RNDIS bridge cleanly if still running.
        if let bridgePtr = activeBridge {
            _ = rndis_bridge_stop(bridgePtr, deviceUnplugged ? 1 : 0)
            activeBridge = nil
        }

        // 3. Roll back / restore SCPreferences across BOTH registeredSetID and current Set.
        try? networkManager.cleanupService(
            registeredSetID: state.registeredSetID,
            ownership: state.serviceOwnership
        )

        // 4. Destroy virtual feth pair for RNDIS mode.
        if case .ownedVirtualService(_, let hostIf, let bpfIf) = state.serviceOwnership {
            _ = hostIf.withCString { hPtr in
                bpfIf.withCString { bPtr in
                    rndis_feth_destroy_pair(hPtr, bPtr)
                }
            }
        }

        // 5. Restore net.link.fake sysctls only if no other feth* interfaces remain.
        if let orig = state.originalFakeSysctls {
            var cOrig = orig.toCSnapshot
            _ = rndis_sysctls_restore_if_idle(&cOrig)
        }
    }

    private func performAtomicTeardownSync(deviceUnplugged: Bool, recordCooldown: Bool) {
        stopStatsPolling()
        pendingReorderWorkItem?.cancel()
        pendingReorderWorkItem = nil
        priorityDriftBreaker.reset()

        let previousPhase = snapshot.phase
        if previousPhase == .connected, recordCooldown, let key = activeDeviceKey {
            cooldownTracker.recordDisconnect(for: key, at: Date())
        }

        transition(to: .disconnecting)

        if let state = persistedState {
            rollbackPersistedState(state, deviceUnplugged: deviceUnplugged)
            persistedState = nil
            try? stateStore.clear()
        } else if let bridgePtr = activeBridge {
            _ = rndis_bridge_stop(bridgePtr, deviceUnplugged ? 1 : 0)
            activeBridge = nil
        }

        activeDeviceKey = nil
        log("Atomic teardown complete (unplugged=\(deviceUnplugged), recordCooldown=\(recordCooldown))")
        snapshot = ConnectionSnapshot(
            phase: .idle,
            primaryInterface: networkManager.readPrimaryInterface(),
            pfAnchorStatus: .inactive,
            activeTUNInterfaces: ConnectivityProbe.detectActiveTUNInterfaces(),
            updatedAt: Date()
        )
        broadcastState()
    }

    // MARK: - IPC Command Handling

    private func handleCommand(_ envelope: IPCCommandEnvelope, from clientFD: Int32) {
        switch envelope.command {
        case .setEnabled(let enabled):
            config.enabled = enabled
            if !enabled {
                performAtomicTeardownSync(deviceUnplugged: false, recordCooldown: false)
            } else {
                handleTopologyChanged()
            }
            ipcServer?.send(.commandAck(requestID: envelope.requestID, ok: true, errorMessage: nil), to: clientFD)

        case .updateConfig(let newConfig):
            let wasEnabled = config.enabled
            config = newConfig
            if !newConfig.enabled && wasEnabled {
                performAtomicTeardownSync(deviceUnplugged: false, recordCooldown: false)
            } else if newConfig.enabled && !wasEnabled {
                handleTopologyChanged()
            }
            ipcServer?.send(.commandAck(requestID: envelope.requestID, ok: true, errorMessage: nil), to: clientFD)

        case .adbTriggerCompleted(let outcome):
            handleADBTriggerOutcome(outcome)
            ipcServer?.send(.commandAck(requestID: envelope.requestID, ok: true, errorMessage: nil), to: clientFD)

        case .runDiagnostics:
            ipcServer?.send(.commandAck(requestID: envelope.requestID, ok: true, errorMessage: nil), to: clientFD)
            let iface = snapshot.interfaceName
            let gw = snapshot.gatewayAddress
            let primary = networkManager.readPrimaryInterface()
            let pfStatus = snapshot.pfAnchorStatus
            Task { [weak self] in
                let report = await ConnectivityProbe.runFullDiagnostics(
                    interfaceName: iface,
                    gatewayIP: gw,
                    primaryInterface: primary,
                    pfAnchorStatus: pfStatus
                )
                await self?.publishDiagnostics(report)
            }

        case .resetNetworkState:
            performAtomicTeardownSync(deviceUnplugged: false, recordCooldown: false)
            performStartupSelfHeal()
            ipcServer?.send(.commandAck(requestID: envelope.requestID, ok: true, errorMessage: nil), to: clientFD)

        case .requestSnapshot:
            snapshot.primaryInterface = networkManager.readPrimaryInterface()
            snapshot.activeTUNInterfaces = ConnectivityProbe.detectActiveTUNInterfaces(forceRefresh: true)
            snapshot.updatedAt = Date()
            ipcServer?.send(.stateChanged(snapshot), to: clientFD)
            ipcServer?.send(.commandAck(requestID: envelope.requestID, ok: true, errorMessage: nil), to: clientFD)
        }
    }

    private func publishDiagnostics(_ report: DiagnosticsReport) {
        snapshot.activeTUNInterfaces = report.activeTUNInterfaces
        snapshot.primaryInterface = report.primaryInterface
        ipcServer?.broadcast(.diagnosticsCompleted(report))
        for warning in report.warnings {
            ipcServer?.broadcast(.warningRaised(warning))
        }
    }

    private func handleADBTriggerOutcome(_ outcome: ADBTriggerOutcome) {
        guard snapshot.phase == .adbTriggering else { return }
        switch outcome {
        case .succeeded:
            handleTopologyChanged()
        case .unauthorized:
            transition(to: .waitingUserToggle)
            ipcServer?.broadcast(
                .warningRaised(
                    DiagnosticWarning(
                        kind: .manualToggleRequired,
                        message: "手机尚未授权「USB 调试」，无法自动开启",
                        suggestion: "请在手机上点击允许此 Mac 调试，或在手机手动开启「USB 网络共享」。"
                    )
                )
            )
        case .adbMissing:
            transition(to: .waitingUserToggle)
            ipcServer?.broadcast(
                .warningRaised(
                    DiagnosticWarning(
                        kind: .manualToggleRequired,
                        message: "未检测到 adb 工具，无法自动开启",
                        suggestion: "请在「设置 → 高级」配置 adb，或直接在手机手动开启「USB 网络共享」。"
                    )
                )
            )
        case .blockedFallbackSettings:
            transition(to: .waitingUserToggle)
            ipcServer?.broadcast(
                .warningRaised(
                    DiagnosticWarning(
                        kind: .manualToggleRequired,
                        message: "手机系统限制自动开启，已尝试打开设置页",
                        suggestion: "请在手机上手动开启「USB 网络共享」。"
                    )
                )
            )
        case .timedOut:
            transition(to: .waitingUserToggle)
            ipcServer?.broadcast(
                .warningRaised(
                    DiagnosticWarning(
                        kind: .manualToggleRequired,
                        message: "自动开启「USB 网络共享」超时",
                        suggestion: "请直接在手机通知栏或设置中手动开启「USB 网络共享」。"
                    )
                )
            )
        case .failed:
            transition(to: .waitingUserToggle)
            ipcServer?.broadcast(
                .warningRaised(
                    DiagnosticWarning(
                        kind: .manualToggleRequired,
                        message: "自动开启「USB 网络共享」失败",
                        suggestion: "请直接在手机通知栏或设置中手动开启「USB 网络共享」。"
                    )
                )
            )
        }
    }

    // MARK: - USB Scanning & Link Setup

    private func handleTopologyChanged() {
        guard config.enabled else { return }
        guard snapshot.phase != .negotiatingLink && snapshot.phase != .configuringNetwork else {
            return
        }

        var candidates = [rndis_usb_candidate_t](repeating: rndis_usb_candidate_t(), count: 16)
        var count: Int = 0
        let scanRC = candidates.withUnsafeMutableBufferPointer { buf in
            rndis_scan_candidates(buf.baseAddress, buf.count, &count)
        }

        guard scanRC == RNDIS_OK.rawValue, count > 0 else {
            if snapshot.phase == .connected || snapshot.phase == .waitingUserToggle || snapshot.phase == .adbTriggering {
                performAtomicTeardownSync(deviceUnplugged: true, recordCooldown: true)
            }
            return
        }

        let found = Array(candidates.prefix(count))
        let summary = found.map { (vid: $0.vid, hasTethering: $0.ctrl_interface >= 0 || $0.is_native_ncm_ecm != 0) }
        guard let preferredIdx = StateMachineRules.selectPreferredCandidateIndex(from: summary) else {
            return
        }

        let target = found[preferredIdx]
        let serial = cString(from: target.serial)
        let product = cString(from: target.product)
        let key = DeviceKey(serial: serial, locationID: target.location_id)
        log("Candidate detected: product=\(product) vid=\(String(format: "0x%04x", target.vid)) pid=\(String(format: "0x%04x", target.pid)) ctrl=\(target.ctrl_interface) ncm=\(target.is_native_ncm_ecm)")

        if snapshot.phase == .connected {
            return
        }

        snapshot.deviceName = product.isEmpty ? "Android USB Device" : product
        snapshot.usbSerial = serial
        snapshot.locationID = target.location_id
        transition(to: .deviceDetected)

        let hasTethering = target.ctrl_interface >= 0 || target.is_native_ncm_ecm != 0
        if !hasTethering {
            let inCooldown = cooldownTracker.isInCooldown(for: key, at: Date())
            if inCooldown || !config.enableADBAutoTrigger || !(ipcServer?.hasActiveClients ?? false) {
                transition(to: .waitingUserToggle)
            } else {
                transition(to: .adbTriggering)
                ipcServer?.broadcast(.adbTriggerRequested(usbSerial: serial, locationID: target.location_id))
            }
            return
        }

        activeDeviceKey = key
        if target.is_native_ncm_ecm != 0 || target.kernel_driver_active != 0 {
            startBorrowedNativeFlow(
                locationID: target.location_id,
                vendorID: target.vid,
                productID: target.pid,
                serial: serial
            )
        } else {
            startRNDISBridgeFlow(target: target)
        }
    }

    private func startBorrowedNativeFlow(
        locationID: UInt32,
        vendorID: UInt16,
        productID: UInt16,
        serial: String
    ) {
        snapshot.protocolMode = .cdcNcm
        transition(to: .negotiatingLink)

        Task { [weak self] in
            guard let bsdName = await USBDeviceMonitor.waitForNativeNetworkInterface(
                locationID: locationID,
                vendorID: vendorID,
                productID: productID,
                serial: serial,
                timeoutSeconds: 5.0
            ) else {
                await self?.handleSetupFailure("未能在 5 秒内检测到原生 CDC-NCM 网卡接口")
                return
            }
            await self?.configureBorrowedNativeService(bsdName: bsdName)
        }
    }

    private func configureBorrowedNativeService(bsdName: String) {
        transition(to: .configuringNetwork)
        do {
            let activeTUNs = ConnectivityProbe.detectActiveTUNInterfaces()
            let disableIPv6 = config.enablePFIPv6Protection || !activeTUNs.isEmpty
            let (setID, ownership) = try networkManager.borrowNativeService(
                bsdName: bsdName,
                dnsPolicy: config.dnsPolicy,
                disableIPv6: disableIPv6
            )
            let pfToken = applyPFProtectionIfNeeded()
            let state = HelperPersistedState(
                registeredSetID: setID,
                serviceOwnership: ownership,
                originalFakeSysctls: nil,
                pfToken: pfToken,
                protocolMode: .cdcNcm
            )
            persistedState = state
            try? stateStore.save(state)
            snapshot.interfaceName = bsdName
            awaitDHCPAndFinalize(ownership: ownership, interfaceName: bsdName)
        } catch {
            handleSetupFailure("借用原生网络服务失败: \(error)")
        }
    }

    private func startRNDISBridgeFlow(target: rndis_usb_candidate_t) {
        snapshot.protocolMode = .rndis
        transition(to: .negotiatingLink)

        var mutableTarget = target
        var outBridge: OpaquePointer?
        var outInfo = rndis_bridge_info_t()
        let userCtx = Unmanaged.passUnretained(self).toOpaque()

        let rc = rndis_bridge_start(
            &mutableTarget,
            rndisFatalErrorTrampoline,
            userCtx,
            &outBridge,
            &outInfo
        )
        guard rc == RNDIS_OK.rawValue, let bridge = outBridge else {
            handleSetupFailure("RNDIS 建链失败 (code \(rc))")
            return
        }

        activeBridge = bridge
        let hostIf = cString(from: outInfo.host_if)
        let bpfIf = cString(from: outInfo.bpf_if)
        let origSysctls = FakeSysctlSnapshot(cSnapshot: outInfo.original_sysctls)
        log("RNDIS bridge started: hostIf=\(hostIf) bpfIf=\(bpfIf)")

        transition(to: .configuringNetwork)
        do {
            let activeTUNs = ConnectivityProbe.detectActiveTUNInterfaces()
            let disableIPv6 = config.enablePFIPv6Protection || !activeTUNs.isEmpty
            let (setID, ownership) = try networkManager.registerOwnedVirtualService(
                hostIf: hostIf,
                bpfIf: bpfIf,
                dnsPolicy: config.dnsPolicy,
                disableIPv6: disableIPv6
            )
            let pfToken = applyPFProtectionIfNeeded()
            log("SCPreferences registered setID=\(setID) pfStatus=\(snapshot.pfAnchorStatus)")
            let state = HelperPersistedState(
                registeredSetID: setID,
                serviceOwnership: ownership,
                originalFakeSysctls: origSysctls,
                pfToken: pfToken,
                protocolMode: .rndis
            )
            persistedState = state
            try? stateStore.save(state)
            snapshot.interfaceName = hostIf
            awaitDHCPAndFinalize(ownership: ownership, interfaceName: hostIf)
        } catch {
            performAtomicTeardownSync(deviceUnplugged: false, recordCooldown: false)
            handleSetupFailure("注册 SCPreferences 虚拟网卡服务失败: \(error)")
        }
    }

    private func awaitDHCPAndFinalize(ownership: ServiceOwnership, interfaceName: String) {
        let uuid: String
        switch ownership {
        case .ownedVirtualService(let u, _, _): uuid = u
        case .borrowedNativeService(let u, _, _, _, _): uuid = u
        }

        Task { [weak self, networkManager] in
            do {
                let dhcp = try await networkManager.waitForDHCP(
                    serviceUUID: uuid,
                    interfaceName: interfaceName,
                    timeoutSeconds: NetworkConfigManager.defaultDHCPTimeoutSeconds
                )
                await self?.finishConnection(dhcp: dhcp, interfaceName: interfaceName)
            } catch {
                await self?.handleSetupFailure("等待 configd DHCP 超时: \(interfaceName)")
            }
        }
    }

    private func finishConnection(dhcp: DHCPState, interfaceName: String) {
        snapshot.ipv4Address = dhcp.ipv4Address
        snapshot.gatewayAddress = dhcp.gatewayAddress
        snapshot.dnsServers = config.dnsPolicy.resolvedAddresses.isEmpty
            ? dhcp.dnsServers
            : config.dnsPolicy.resolvedAddresses
        snapshot.primaryInterface = networkManager.readPrimaryInterface()
        snapshot.activeTUNInterfaces = ConnectivityProbe.detectActiveTUNInterfaces(forceRefresh: true)
        let tunDesc = snapshot.activeTUNInterfaces.isEmpty
            ? "none"
            : snapshot.activeTUNInterfaces.map(\.displayLabel).joined(separator: ",")
        log("Connected on \(interfaceName): ip=\(dhcp.ipv4Address) gw=\(dhcp.gatewayAddress ?? "nil") primary=\(snapshot.primaryInterface ?? "nil") tun=\(tunDesc)")
        transition(to: .connected)

        // Check subnet overlap against active physical interfaces.
        let activeInterfaces = NetworkConfigManager.readActiveIPv4Interfaces()
        let overlaps = NetworkConfigManager.findOverlappingInterfaces(
            targetName: interfaceName,
            interfaces: activeInterfaces
        )
        if !overlaps.isEmpty {
            let names = overlaps.map(\.name).joined(separator: ", ")
            ipcServer?.broadcast(
                .warningRaised(
                    DiagnosticWarning(
                        kind: .subnetOverlap,
                        message: "检测到与网卡 \(names) 网段重叠",
                        suggestion: "请在手机端关闭并重新打开一次「USB 网络共享」以重新分配网段"
                    )
                )
            )
        }

        startStatsPolling()
    }

    private func applyPFProtectionIfNeeded() -> String? {
        guard config.enablePFIPv6Protection else {
            snapshot.pfAnchorStatus = .inactive
            return nil
        }
        switch networkManager.enablePFAnchor() {
        case .success(let token):
            snapshot.pfAnchorStatus = .active
            return token
        case .failure:
            snapshot.pfAnchorStatus = .error
            return nil
        }
    }

    private func handleSetupFailure(_ message: String) {
        log("Setup failure: \(message)")
        snapshot.lastErrorMessage = message
        transition(to: .error)
        ipcServer?.broadcast(
            .warningRaised(
                DiagnosticWarning(kind: .usbError, message: message)
            )
        )
        performAtomicTeardownSync(deviceUnplugged: false, recordCooldown: false)
    }

    fileprivate func handleBridgeFatalError(code: Int32, reason: String) {
        log("Bridge fatal error (\(code)): \(reason)")
        ipcServer?.broadcast(
            .warningRaised(
                DiagnosticWarning(kind: .usbError, message: "RNDIS 数据面异常断开 (\(code)): \(reason)")
            )
        )
        performAtomicTeardownSync(deviceUnplugged: true, recordCooldown: true)
    }

    // MARK: - 1s Stats Polling

    private func startStatsPolling() {
        stopStatsPolling()
        lastStats = rndis_bridge_stats_t()
        lastStatsDate = Date()

        let timer = DispatchSource.makeTimerSource(queue: executor.queue)
        timer.schedule(deadline: .now() + .seconds(1), repeating: .seconds(1))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.assumeIsolated { isolatedSelf in
                isolatedSelf.pollStatsOnce()
            }
        }
        statsTimer = timer
        timer.resume()
    }

    private func stopStatsPolling() {
        statsTimer?.cancel()
        statsTimer = nil
        lastStatsDate = nil
    }

    private func pollStatsOnce() {
        guard snapshot.phase == .connected, let bridgePtr = activeBridge else {
            return
        }
        var current = rndis_bridge_stats_t()
        rndis_bridge_read_stats(bridgePtr, &current)

        let now = Date()
        let dt = max(now.timeIntervalSince(lastStatsDate ?? now), 0.1)
        let rxDelta = current.rx_bytes >= lastStats.rx_bytes ? current.rx_bytes - lastStats.rx_bytes : 0
        let txDelta = current.tx_bytes >= lastStats.tx_bytes ? current.tx_bytes - lastStats.tx_bytes : 0

        lastStats = current
        lastStatsDate = now

        let metrics = TrafficMetrics(
            rxBytesPerSecond: UInt64(Double(rxDelta) / dt),
            txBytesPerSecond: UInt64(Double(txDelta) / dt),
            totalRxBytes: current.rx_bytes,
            totalTxBytes: current.tx_bytes,
            rxPackets: current.rx_packets,
            txPackets: current.tx_packets,
            drops: current.drops,
            timestamp: now
        )
        ipcServer?.broadcast(.metricsUpdated(metrics))

        let newPrimary = networkManager.readPrimaryInterface()
        let newTUNs = ConnectivityProbe.detectActiveTUNInterfaces()
        if newPrimary != snapshot.primaryInterface || newTUNs != snapshot.activeTUNInterfaces {
            snapshot.primaryInterface = newPrimary
            snapshot.activeTUNInterfaces = newTUNs
            snapshot.updatedAt = now
            broadcastState()
        }
    }

    // MARK: - SCDynamicStore Priority Drift Watcher

    private func startDynamicStoreWatcher() {
        var context = SCDynamicStoreContext(
            version: 0,
            info: Unmanaged.passUnretained(self).toOpaque(),
            retain: nil,
            release: nil,
            copyDescription: nil
        )
        guard let store = SCDynamicStoreCreate(
            nil,
            "com.androidusbmac.helper.watch" as CFString,
            dynamicStoreChangedCallback,
            &context
        ) else {
            return
        }
        let keys = [
            "Setup:/Network/Global/IPv4",
            "State:/Network/Global/IPv4",
        ] as CFArray
        SCDynamicStoreSetNotificationKeys(store, keys, nil)
        SCDynamicStoreSetDispatchQueue(store, executor.queue)
        self.dynamicStore = store
    }

    fileprivate func handleDynamicStoreChanged() {
        let previousPrimary = snapshot.primaryInterface
        let previousTUNs = snapshot.activeTUNInterfaces
        let newPrimary = networkManager.readPrimaryInterface()
        let newTUNs = ConnectivityProbe.detectActiveTUNInterfaces(forceRefresh: true)

        snapshot.primaryInterface = newPrimary
        snapshot.activeTUNInterfaces = newTUNs
        if newPrimary != previousPrimary || newTUNs != previousTUNs {
            snapshot.updatedAt = Date()
            broadcastState()
        }

        guard snapshot.phase == .connected,
              config.keepHighestPriority,
              !priorityDriftBreaker.isPaused,
              let state = persistedState
        else {
            return
        }

        let targetUUID: String
        switch state.serviceOwnership {
        case .ownedVirtualService(let u, _, _): targetUUID = u
        case .borrowedNativeService(let u, _, _, _, _): targetUUID = u
        }

        guard let topUUID = networkManager.readServiceOrderTopUUID(), topUUID != targetUUID else {
            return
        }

        pendingReorderWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.assumeIsolated { isolatedSelf in
                let tripped = isolatedSelf.priorityDriftBreaker.recordReorder(at: Date())
                if tripped {
                    isolatedSelf.ipcServer?.broadcast(
                        .warningRaised(
                            DiagnosticWarning(
                                kind: .priorityDriftPaused,
                                message: "检测到网络优先级在 30 秒内连续变动 ≥ 3 次，已暂停自动置顶",
                                suggestion: "可能存在企业 VPN 客户端与本工具互抢优先级，请手动检查系统网络顺序"
                            )
                        )
                    )
                    return
                }
                try? isolatedSelf.networkManager.reorderServiceToTop(uuid: targetUUID)
            }
        }
        pendingReorderWorkItem = work
        executor.queue.asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    // MARK: - Helpers

    private func transition(to next: ConnectionPhase) {
        snapshot.phase = next
        snapshot.updatedAt = Date()
        broadcastState()
    }

    private func broadcastState() {
        ipcServer?.broadcast(.stateChanged(snapshot))
    }

    private func log(_ message: String) {
        fputs("[helper] \(message)\n", stderr)
        fflush(stderr)
    }
}

private func rndisFatalErrorTrampoline(
    errorCode: Int32,
    reason: UnsafePointer<CChar>?,
    userCtx: UnsafeMutableRawPointer?
) {
    guard let userCtx else { return }
    let coordinator = Unmanaged<HelperCoordinator>.fromOpaque(userCtx).takeUnretainedValue()
    let message = reason.map { String(cString: $0) } ?? "unknown"
    coordinator.executor.schedule {
        coordinator.assumeIsolated { isolatedSelf in
            isolatedSelf.handleBridgeFatalError(code: errorCode, reason: message)
        }
    }
}

private func dynamicStoreChangedCallback(
    _ store: SCDynamicStore,
    _ changedKeys: CFArray,
    _ info: UnsafeMutableRawPointer?
) {
    guard let info else { return }
    let coordinator = Unmanaged<HelperCoordinator>.fromOpaque(info).takeUnretainedValue()
    coordinator.assumeIsolated { isolatedSelf in
        isolatedSelf.handleDynamicStoreChanged()
    }
}

private func cString<T>(from tuple: T) -> String {
    withUnsafeBytes(of: tuple) { raw in
        guard let base = raw.baseAddress?.assumingMemoryBound(to: CChar.self) else {
            return ""
        }
        let length = strnlen(base, raw.count)
        let bytes = UnsafeRawBufferPointer(start: base, count: length)
        return String(decoding: bytes, as: UTF8.self)
    }
}
