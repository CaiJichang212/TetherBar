import Dispatch
import Foundation
import IOKit
import IOKit.pwr_mgt
import IOKit.usb

public enum SystemPowerAction: Sendable, Equatable {
    case allowPowerChangeImmediately
    case teardownThenAllowPowerChange
    case scheduleBusRescan(delaySeconds: TimeInterval)
    case ignore
}

public enum SystemPowerContract {
    // IOKit power message constants (matching IOKit/IOMessage.h)
    public static let messageCanSystemSleep: UInt32 = 0xE000_0270
    public static let messageSystemWillSleep: UInt32 = 0xE000_0280
    public static let messageSystemWillNotSleep: UInt32 = 0xE000_0290
    public static let messageSystemHasPoweredOn: UInt32 = 0xE000_0300
    public static let messageSystemWillPowerOn: UInt32 = 0xE000_0320

    /// Exact response contract required by docs/architecture.md §6:
    /// - kIOMessageCanSystemSleep -> immediate IOAllowPowerChange
    /// - kIOMessageSystemWillSleep -> synchronous atomic teardown then IOAllowPowerChange
    /// - kIOMessageSystemHasPoweredOn -> 500ms delayed bus rescan (NO IOAllowPowerChange)
    /// - kIOMessageSystemWillPowerOn / kIOMessageSystemWillNotSleep -> NO IOAllowPowerChange
    public static func action(for messageType: UInt32) -> SystemPowerAction {
        switch messageType {
        case messageCanSystemSleep:
            return .allowPowerChangeImmediately
        case messageSystemWillSleep:
            return .teardownThenAllowPowerChange
        case messageSystemHasPoweredOn:
            return .scheduleBusRescan(delaySeconds: 0.5)
        case messageSystemWillPowerOn, messageSystemWillNotSleep:
            return .ignore
        default:
            return .ignore
        }
    }
}

public struct USBDeviceMonitorCallbacks: Sendable {
    public var onTopologyChanged: @Sendable () -> Void
    public var onSystemWillSleep: @Sendable () -> Void
    public var onSystemHasPoweredOn: @Sendable () -> Void

    public init(
        onTopologyChanged: @escaping @Sendable () -> Void,
        onSystemWillSleep: @escaping @Sendable () -> Void,
        onSystemHasPoweredOn: @escaping @Sendable () -> Void
    ) {
        self.onTopologyChanged = onTopologyChanged
        self.onSystemWillSleep = onSystemWillSleep
        self.onSystemHasPoweredOn = onSystemHasPoweredOn
    }
}

/// Monitors `IOUSBHostDevice` attach/detach events and system sleep/wake notifications.
///
/// All IOKit callbacks are dispatched onto the supplied serial `controlQueue`.
public final class USBDeviceMonitor: @unchecked Sendable {
    private let queue: DispatchQueue
    private let callbacks: USBDeviceMonitorCallbacks

    private var notifyPort: IONotificationPortRef?
    private var matchedIterator: io_iterator_t = 0
    private var terminatedIterator: io_iterator_t = 0

    private var powerNotifyPort: IONotificationPortRef?
    private var powerNotifier: io_object_t = 0
    private var rootPowerPort: io_connect_t = 0
    private var isStarted = false

    public init(queue: DispatchQueue, callbacks: USBDeviceMonitorCallbacks) {
        self.queue = queue
        self.callbacks = callbacks
    }

    deinit {
        stopLocked()
    }

    public func start() {
        dispatchPrecondition(condition: .onQueue(queue))
        guard !isStarted else { return }
        isStarted = true

        // 1. Register IOUSBHostDevice hot-plug notifications (never legacy IOUSBDevice).
        if let port = IONotificationPortCreate(kIOMainPortDefault) {
            self.notifyPort = port
            IONotificationPortSetDispatchQueue(port, queue)
            let context = Unmanaged.passUnretained(self).toOpaque()

            if let matchDict = IOServiceMatching("IOUSBHostDevice") {
                _ = IOServiceAddMatchingNotification(
                    port,
                    kIOFirstMatchNotification,
                    matchDict,
                    usbDeviceMatchedCallback,
                    context,
                    &matchedIterator
                )
                drainIterator(matchedIterator)
            }

            if let termDict = IOServiceMatching("IOUSBHostDevice") {
                _ = IOServiceAddMatchingNotification(
                    port,
                    kIOTerminatedNotification,
                    termDict,
                    usbDeviceTerminatedCallback,
                    context,
                    &terminatedIterator
                )
                drainIterator(terminatedIterator)
            }
        }

        // 2. Register system sleep/wake notifications.
        let context = Unmanaged.passUnretained(self).toOpaque()
        var pPort: IONotificationPortRef?
        let rootPort = IORegisterForSystemPower(
            context,
            &pPort,
            systemPowerCallback,
            &powerNotifier
        )
        if rootPort != 0, let pPort {
            self.rootPowerPort = rootPort
            self.powerNotifyPort = pPort
            IONotificationPortSetDispatchQueue(pPort, queue)
        }
    }

    public func stop() {
        dispatchPrecondition(condition: .onQueue(queue))
        stopLocked()
    }

    private func stopLocked() {
        guard isStarted else { return }
        isStarted = false

        if matchedIterator != 0 {
            IOObjectRelease(matchedIterator)
            matchedIterator = 0
        }
        if terminatedIterator != 0 {
            IOObjectRelease(terminatedIterator)
            terminatedIterator = 0
        }
        if let notifyPort {
            IONotificationPortDestroy(notifyPort)
            self.notifyPort = nil
        }

        if powerNotifier != 0 {
            IODeregisterForSystemPower(&powerNotifier)
            powerNotifier = 0
        }
        if let powerNotifyPort {
            IONotificationPortDestroy(powerNotifyPort)
            self.powerNotifyPort = nil
        }
        if rootPowerPort != 0 {
            IOServiceClose(rootPowerPort)
            rootPowerPort = 0
        }
    }

    fileprivate func handleMatchingNotification(_ iterator: io_iterator_t) {
        drainIterator(iterator)
        callbacks.onTopologyChanged()
    }

    fileprivate func handleTerminatedNotification(_ iterator: io_iterator_t) {
        drainIterator(iterator)
        callbacks.onTopologyChanged()
    }

    fileprivate func handlePowerMessage(messageType: UInt32, messageArgument: UnsafeMutableRawPointer?) {
        switch SystemPowerContract.action(for: messageType) {
        case .allowPowerChangeImmediately:
            if rootPowerPort != 0 {
                IOAllowPowerChange(rootPowerPort, Int(bitPattern: messageArgument))
            }

        case .teardownThenAllowPowerChange:
            callbacks.onSystemWillSleep()
            if rootPowerPort != 0 {
                IOAllowPowerChange(rootPowerPort, Int(bitPattern: messageArgument))
            }

        case .scheduleBusRescan(let delay):
            // NEVER call IOAllowPowerChange on wake messages.
            queue.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.callbacks.onSystemHasPoweredOn()
            }

        case .ignore:
            break
        }
    }

    private func drainIterator(_ iterator: io_iterator_t) {
        guard iterator != 0 else { return }
        while case let service = IOIteratorNext(iterator), service != 0 {
            IOObjectRelease(service)
        }
    }

    /// Asynchronously looks up the `BSD Name` (e.g. `en5`) of a native CDC-NCM/ECM
    /// `IONetworkInterface` whose ancestor matches `locationID` (with USB VID/PID/serial fallback),
    /// with 5s timeout backoff.
    public static func waitForNativeNetworkInterface(
        locationID: UInt32,
        vendorID: UInt16? = nil,
        productID: UInt16? = nil,
        serial: String? = nil,
        timeoutSeconds: TimeInterval = 5.0
    ) async -> String? {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {
            if let bsdName = findNativeNetworkInterface(
                locationID: locationID,
                vendorID: vendorID,
                productID: productID,
                serial: serial
            ) {
                return bsdName
            }
            try? await Task.sleep(for: .milliseconds(150))
        }
        return findNativeNetworkInterface(
            locationID: locationID,
            vendorID: vendorID,
            productID: productID,
            serial: serial
        )
    }

    public static func findNativeNetworkInterface(
        locationID: UInt32,
        vendorID: UInt16? = nil,
        productID: UInt16? = nil,
        serial: String? = nil
    ) -> String? {
        guard let matching = IOServiceMatching("IONetworkInterface") else {
            return nil
        }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return nil
        }
        defer { IOObjectRelease(iterator) }

        var fallbackMatch: String?
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let bsdNameRef = IORegistryEntryCreateCFProperty(
                service,
                "BSD Name" as CFString,
                kCFAllocatorDefault,
                0
            )?.takeRetainedValue() as? String,
                  !bsdNameRef.isEmpty
            else {
                continue
            }

            if hasAncestorWithLocationID(service: service, targetLocationID: locationID) {
                return bsdNameRef
            }

            if fallbackMatch == nil,
               let vendorID,
               let productID,
               hasAncestorMatchingUSBIdentity(
                   service: service,
                   vendorID: vendorID,
                   productID: productID,
                   serial: serial
               )
            {
                fallbackMatch = bsdNameRef
            }
        }
        return fallbackMatch
    }

    private static func hasAncestorMatchingUSBIdentity(
        service: io_registry_entry_t,
        vendorID: UInt16,
        productID: UInt16,
        serial: String?
    ) -> Bool {
        var current: io_registry_entry_t = service
        IOObjectRetain(current)

        let normalizedSerial = serial?.trimmingCharacters(in: .whitespacesAndNewlines)

        for _ in 0..<12 {
            let vid = (IORegistryEntryCreateCFProperty(
                current,
                "idVendor" as CFString,
                kCFAllocatorDefault,
                0
            )?.takeRetainedValue() as? NSNumber)?.uint16Value
            let pid = (IORegistryEntryCreateCFProperty(
                current,
                "idProduct" as CFString,
                kCFAllocatorDefault,
                0
            )?.takeRetainedValue() as? NSNumber)?.uint16Value

            if vid == vendorID && pid == productID {
                if let normalizedSerial, !normalizedSerial.isEmpty {
                    let entrySerial = IORegistryEntryCreateCFProperty(
                        current,
                        "USB Serial Number" as CFString,
                        kCFAllocatorDefault,
                        0
                    )?.takeRetainedValue() as? String
                    if entrySerial == normalizedSerial {
                        IOObjectRelease(current)
                        return true
                    }
                } else {
                    IOObjectRelease(current)
                    return true
                }
            }

            var parent: io_registry_entry_t = 0
            let rc = IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
            IOObjectRelease(current)
            guard rc == KERN_SUCCESS, parent != 0 else {
                return false
            }
            current = parent
        }
        IOObjectRelease(current)
        return false
    }

    private static func hasAncestorWithLocationID(service: io_registry_entry_t, targetLocationID: UInt32) -> Bool {
        var current: io_registry_entry_t = service
        IOObjectRetain(current)

        for _ in 0..<12 {
            if let locValue = IORegistryEntryCreateCFProperty(
                current,
                "locationID" as CFString,
                kCFAllocatorDefault,
                0
            )?.takeRetainedValue() as? NSNumber {
                if locValue.uint32Value == targetLocationID {
                    IOObjectRelease(current)
                    return true
                }
            }

            var parent: io_registry_entry_t = 0
            let rc = IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent)
            IOObjectRelease(current)
            guard rc == KERN_SUCCESS, parent != 0 else {
                return false
            }
            current = parent
        }
        IOObjectRelease(current)
        return false
    }
}

private func usbDeviceMatchedCallback(refCon: UnsafeMutableRawPointer?, iterator: io_iterator_t) {
    guard let refCon else { return }
    let monitor = Unmanaged<USBDeviceMonitor>.fromOpaque(refCon).takeUnretainedValue()
    monitor.handleMatchingNotification(iterator)
}

private func usbDeviceTerminatedCallback(refCon: UnsafeMutableRawPointer?, iterator: io_iterator_t) {
    guard let refCon else { return }
    let monitor = Unmanaged<USBDeviceMonitor>.fromOpaque(refCon).takeUnretainedValue()
    monitor.handleTerminatedNotification(iterator)
}

private func systemPowerCallback(
    refCon: UnsafeMutableRawPointer?,
    service: io_service_t,
    messageType: UInt32,
    messageArgument: UnsafeMutableRawPointer?
) {
    guard let refCon else { return }
    let monitor = Unmanaged<USBDeviceMonitor>.fromOpaque(refCon).takeUnretainedValue()
    monitor.handlePowerMessage(messageType: messageType, messageArgument: messageArgument)
}
