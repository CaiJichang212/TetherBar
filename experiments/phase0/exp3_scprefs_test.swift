import Foundation
import SystemConfiguration

let stateFile = "/Users/lzc/TNTprojectZ/AprojectZ/Android-USB-Mac/experiments/phase0/.exp3_uuid"
let appID = "com.androidusbmac.exp3" as CFString

func usage() {
    print("""
    Usage:
      sudo ./exp3_scprefs_test add <fethX>   # Register SCPreferences triplet + ServiceOrder[0] + DNS 223.5.5.5
      sudo ./exp3_scprefs_test remove        # Roll back the registered test service cleanly
      ./exp3_scprefs_test status [fethX]     # Inspect CurrentSet, ServiceOrder, Global/Interface IPv4 & DNS
    """)
}

func currentSetID(_ prefs: SCPreferences) -> String? {
    let val = SCPreferencesGetValue(prefs, "CurrentSet" as CFString) as? String
    return val?.replacingOccurrences(of: "/Sets/", with: "")
}

func cmdStatus(_ feth: String?) {
    guard let store = SCDynamicStoreCreate(nil, appID, nil, nil) else {
        print("[ERR] SCDynamicStoreCreate failed")
        exit(1)
    }
    if let prefs = SCPreferencesCreate(nil, appID, nil),
       let setID = currentSetID(prefs) {
        print("CurrentSet: \(setID)")
        let orderPath = "/Sets/\(setID)/Network/Global/IPv4" as CFString
        if let dict = SCPreferencesPathGetValue(prefs, orderPath) as? [String: Any],
           let order = dict["ServiceOrder"] as? [String] {
            print("ServiceOrder (\(order.count)): \(order)")
        }
    }
    if let g4 = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any] {
        print("State:/Network/Global/IPv4: PrimaryInterface=\(g4["PrimaryInterface"] ?? "nil"), PrimaryService=\(g4["PrimaryService"] ?? "nil"), Router=\(g4["Router"] ?? "nil")")
    } else {
        print("State:/Network/Global/IPv4: <nil>")
    }
    if let gd = SCDynamicStoreCopyValue(store, "State:/Network/Global/DNS" as CFString) as? [String: Any] {
        print("State:/Network/Global/DNS: ServerAddresses=\(gd["ServerAddresses"] ?? "nil")")
    }
    if let f = feth {
        let key = "State:/Network/Interface/\(f)/IPv4" as CFString
        if let d = SCDynamicStoreCopyValue(store, key) as? [String: Any] {
            print("\(key): \(d)")
        } else {
            print("\(key): <nil>")
        }
    }
    if FileManager.default.fileExists(atPath: stateFile),
       let uuid = try? String(contentsOfFile: stateFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) {
        print("Tracked Exp3 UUID: \(uuid)")
    }
}

func cmdAdd(_ feth: String) {
    guard geteuid() == 0 else {
        print("[ERR] Must run with sudo")
        exit(1)
    }
    guard let prefs = SCPreferencesCreate(nil, appID, nil),
          SCPreferencesLock(prefs, true) else {
        print("[ERR] Failed to open/lock SCPreferences")
        exit(1)
    }
    defer { SCPreferencesUnlock(prefs) }

    guard let setID = currentSetID(prefs) else {
        print("[ERR] Could not determine CurrentSet")
        exit(1)
    }

    let uuid = UUID().uuidString.uppercased()
    let svcPath = "/NetworkServices/\(uuid)" as CFString
    let linkPath = "/Sets/\(setID)/Network/Service/\(uuid)" as CFString
    let ipv4GlobalPath = "/Sets/\(setID)/Network/Global/IPv4" as CFString

    let svcDict: [String: Any] = [
        "UserDefinedName": "Android-USB-Mac-Exp3",
        "Interface": [
            "DeviceName": feth,
            "Hardware": "Ethernet",
            "Type": "Ethernet",
            "UserDefinedName": "Android-USB-Mac-Exp3"
        ],
        "IPv4": [
            "ConfigMethod": "DHCP"
        ],
        "IPv6": [
            "ConfigMethod": "Off"
        ],
        "DNS": [
            "ServerAddresses": ["223.5.5.5", "119.29.29.29"]
        ],
        "Proxies": [String: Any]()
    ]

    guard SCPreferencesPathSetValue(prefs, svcPath, svcDict as CFDictionary) else {
        print("[ERR] SCPreferencesPathSetValue failed for \(svcPath)")
        exit(1)
    }
    guard SCPreferencesPathSetLink(prefs, linkPath, svcPath) else {
        print("[ERR] SCPreferencesPathSetLink failed for \(linkPath)")
        exit(1)
    }

    var globalIPv4 = (SCPreferencesPathGetValue(prefs, ipv4GlobalPath) as? [String: Any]) ?? [:]
    var order = (globalIPv4["ServiceOrder"] as? [String]) ?? []
    order.removeAll { $0 == uuid }
    order.insert(uuid, at: 0)
    globalIPv4["ServiceOrder"] = order
    guard SCPreferencesPathSetValue(prefs, ipv4GlobalPath, globalIPv4 as CFDictionary) else {
        print("[ERR] Failed to update ServiceOrder")
        exit(1)
    }

    guard SCPreferencesCommitChanges(prefs), SCPreferencesApplyChanges(prefs) else {
        print("[ERR] Commit/Apply failed: \(SCErrorString(SCError()))")
        exit(1)
    }
    try? uuid.write(toFile: stateFile, atomically: true, encoding: .utf8)
    print("[OK] Registered UUID=\(uuid) for \(feth) at ServiceOrder[0] with DNS [223.5.5.5, 119.29.29.29]")
    print("     Tip: Check in 800ms whether configd started DHCP automatically, else run: sudo ipconfig set \(feth) DHCP")
}

func cmdRemove() {
    guard geteuid() == 0 else {
        print("[ERR] Must run with sudo")
        exit(1)
    }
    guard let uuid = try? String(contentsOfFile: stateFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
          !uuid.isEmpty else {
        print("[INFO] No tracked Exp3 UUID at \(stateFile)")
        exit(0)
    }
    guard let prefs = SCPreferencesCreate(nil, appID, nil),
          SCPreferencesLock(prefs, true) else {
        print("[ERR] Failed to open/lock SCPreferences")
        exit(1)
    }
    defer { SCPreferencesUnlock(prefs) }

    guard let setID = currentSetID(prefs) else {
        print("[ERR] Could not determine CurrentSet")
        exit(1)
    }
    let svcPath = "/NetworkServices/\(uuid)" as CFString
    let linkPath = "/Sets/\(setID)/Network/Service/\(uuid)" as CFString
    let ipv4GlobalPath = "/Sets/\(setID)/Network/Global/IPv4" as CFString

    if var globalIPv4 = SCPreferencesPathGetValue(prefs, ipv4GlobalPath) as? [String: Any],
       var order = globalIPv4["ServiceOrder"] as? [String] {
        order.removeAll { $0 == uuid }
        globalIPv4["ServiceOrder"] = order
        _ = SCPreferencesPathSetValue(prefs, ipv4GlobalPath, globalIPv4 as CFDictionary)
    }
    _ = SCPreferencesPathRemoveValue(prefs, linkPath)
    _ = SCPreferencesPathRemoveValue(prefs, svcPath)

    guard SCPreferencesCommitChanges(prefs), SCPreferencesApplyChanges(prefs) else {
        print("[ERR] Commit/Apply failed: \(SCErrorString(SCError()))")
        exit(1)
    }
    try? FileManager.default.removeItem(atPath: stateFile)
    print("[OK] Cleanly removed UUID=\(uuid) from ServiceOrder, __LINK__, and /NetworkServices")
}

let args = CommandLine.arguments
if args.count < 2 {
    usage()
    exit(1)
}

switch args[1] {
case "add":
    guard args.count >= 3 else { usage(); exit(1) }
    cmdAdd(args[2])
case "remove":
    cmdRemove()
case "status":
    cmdStatus(args.count >= 3 ? args[2] : nil)
default:
    usage()
    exit(1)
}
