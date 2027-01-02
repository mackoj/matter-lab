import Foundation
import Matter
import Security

/// A device the app was given, as it is kept between launches.
struct DeviceRecord: Codable, Hashable, Sendable {
    var id: UInt64
    var name: String
    var addedAt: Date
}

/// Where the app keeps its fabric and its devices.
struct LabStorage: Sendable {
    struct Failure: LocalizedError {
        var status: OSStatus
        var errorDescription: String? { "The keychain refused, with status \(status)." }
    }

    /// The fabric's root key among others: whoever has these bytes controls the devices.
    var loadAuthority: @Sendable () throws -> [UInt8]?
    var saveAuthority: @Sendable ([UInt8]) throws -> Void
    var loadDevices: @Sendable () throws -> [DeviceRecord]
    var saveDevices: @Sendable ([DeviceRecord]) throws -> Void
    /// What an AI agent shows to use the devices.
    var loadAgentToken: @Sendable () throws -> [UInt8]?
    var saveAgentToken: @Sendable ([UInt8]) throws -> Void

    /// The fabric in the keychain, the list of devices in a file.
    static func live() -> LabStorage {
        let file = URL.applicationSupportDirectory.appending(path: "MatterLab/devices.json")
        return LabStorage(
            loadAuthority: { try Self.load("fabric") },
            // Never replaced: the devices only obey this one.
            saveAuthority: { try Self.add($0, as: "fabric") },
            loadDevices: {
                guard FileManager.default.fileExists(atPath: file.path) else { return [] }
                return try JSONDecoder().decode([DeviceRecord].self, from: Data(contentsOf: file))
            },
            saveDevices: { devices in
                try FileManager.default.createDirectory(
                    at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(devices).write(to: file, options: .atomic)
            },
            loadAgentToken: { try Self.load("agent-token") },
            saveAgentToken: {
                SecItemDelete(Self.query("agent-token") as CFDictionary)
                try Self.add($0, as: "agent-token")
            })
    }

    private static func query(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "fr.macko.MatterLab", kSecAttrAccount: account]
    }

    private static func load(_ account: String) throws -> [UInt8]? {
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query(account).merging([kSecReturnData: true]) { $1 } as CFDictionary, &item)
        switch status {
        case errSecSuccess: return (item as? Data).map(Array.init)
        case errSecItemNotFound: return nil
        default: throw Failure(status: status)
        }
    }

    private static func add(_ bytes: [UInt8], as account: String) throws {
        let values: [CFString: Any] = [
            kSecValueData: Data(bytes), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        let status = SecItemAdd(query(account).merging(values) { $1 } as CFDictionary, nil)
        guard status == errSecSuccess else { throw Failure(status: status) }
    }
}
