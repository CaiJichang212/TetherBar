import CRNDISBridge
import Darwin
import Foundation
import SharedIPC

public struct FakeSysctlSnapshot: Codable, Sendable, Equatable {
    public var hwcsum: Int32
    public var bsdMode: Int32
    public var nxattach: Int32
    public var tsoSupport: Int32
    public var fcs: Int32
    public var trailerLength: Int32
    public var presentMask: UInt32

    public init(
        hwcsum: Int32,
        bsdMode: Int32,
        nxattach: Int32,
        tsoSupport: Int32,
        fcs: Int32,
        trailerLength: Int32,
        presentMask: UInt32 = RNDIS_SYSCTL_MASK_ALL
    ) {
        self.hwcsum = hwcsum
        self.bsdMode = bsdMode
        self.nxattach = nxattach
        self.tsoSupport = tsoSupport
        self.fcs = fcs
        self.trailerLength = trailerLength
        self.presentMask = presentMask
    }

    public init?(cSnapshot: rndis_fake_sysctls_t) {
        guard cSnapshot.valid != 0 else { return nil }
        self.hwcsum = cSnapshot.hwcsum
        self.bsdMode = cSnapshot.bsd_mode
        self.nxattach = cSnapshot.nxattach
        self.tsoSupport = cSnapshot.tso_support
        self.fcs = cSnapshot.fcs
        self.trailerLength = cSnapshot.trailer_length
        self.presentMask = cSnapshot.present_mask != 0 ? cSnapshot.present_mask : RNDIS_SYSCTL_MASK_ALL
    }

    private enum CodingKeys: String, CodingKey {
        case hwcsum
        case bsdMode
        case nxattach
        case tsoSupport
        case fcs
        case trailerLength
        case presentMask
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.hwcsum = try container.decode(Int32.self, forKey: .hwcsum)
        self.bsdMode = try container.decode(Int32.self, forKey: .bsdMode)
        self.nxattach = try container.decode(Int32.self, forKey: .nxattach)
        self.tsoSupport = try container.decode(Int32.self, forKey: .tsoSupport)
        self.fcs = try container.decode(Int32.self, forKey: .fcs)
        self.trailerLength = try container.decode(Int32.self, forKey: .trailerLength)
        self.presentMask = try container.decodeIfPresent(UInt32.self, forKey: .presentMask) ?? RNDIS_SYSCTL_MASK_ALL
    }

    public var toCSnapshot: rndis_fake_sysctls_t {
        rndis_fake_sysctls_t(
            hwcsum: hwcsum,
            bsd_mode: bsdMode,
            nxattach: nxattach,
            tso_support: tsoSupport,
            fcs: fcs,
            trailer_length: trailerLength,
            valid: 1,
            present_mask: presentMask
        )
    }
}

public enum ServiceOwnership: Codable, Sendable, Equatable {
    case ownedVirtualService(uuid: String, hostIf: String, bpfIf: String)
    case borrowedNativeService(
        uuid: String,
        bsdName: String,
        previousOrderIndex: Int,
        previousDNS: [String]?,
        previousIPv6: [String: String]?
    )
}

public struct HelperPersistedState: Codable, Sendable, Equatable {
    public var registeredSetID: String
    public var serviceOwnership: ServiceOwnership
    public var originalFakeSysctls: FakeSysctlSnapshot?
    public var pfToken: String?
    public var protocolMode: USBProtocolMode

    public init(
        registeredSetID: String,
        serviceOwnership: ServiceOwnership,
        originalFakeSysctls: FakeSysctlSnapshot? = nil,
        pfToken: String? = nil,
        protocolMode: USBProtocolMode
    ) {
        self.registeredSetID = registeredSetID
        self.serviceOwnership = serviceOwnership
        self.originalFakeSysctls = originalFakeSysctls
        self.pfToken = pfToken
        self.protocolMode = protocolMode
    }
}

public enum StateStoreError: Error, Sendable, Equatable {
    case encodingFailed(String)
    case decodingFailed(String)
    case ioFailed(String)
}

public final class StateStore: Sendable {
    public static let defaultURL = URL(fileURLWithPath: "/var/db/android-usb-mac/state.json")

    public let fileURL: URL

    public init(fileURL: URL = StateStore.defaultURL) {
        self.fileURL = fileURL
    }

    public func load() throws -> HelperPersistedState? {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: fileURL.path) else {
            return nil
        }

        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            throw StateStoreError.ioFailed(error.localizedDescription)
        }

        do {
            let decoder = JSONDecoder()
            return try decoder.decode(HelperPersistedState.self, from: data)
        } catch {
            throw StateStoreError.decodingFailed(error.localizedDescription)
        }
    }

    public func save(_ state: HelperPersistedState) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        let data: Data
        do {
            data = try encoder.encode(state)
        } catch {
            throw StateStoreError.encodingFailed(error.localizedDescription)
        }

        let directory = fileURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            _ = chmod(directory.path, 0o700)
            try data.write(to: fileURL, options: [.atomic])
            _ = chmod(fileURL.path, 0o600)
        } catch {
            throw StateStoreError.ioFailed(error.localizedDescription)
        }
    }

    public func clear() throws {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: fileURL.path) else {
            return
        }
        do {
            try fileManager.removeItem(at: fileURL)
        } catch {
            throw StateStoreError.ioFailed(error.localizedDescription)
        }
    }
}
