import Foundation
import Matter

/// What the numbers of the protocol stand for. Unknown ones are shown as numbers.
///
/// The names come from the Matter SDK at version 1.6.1.0, under the Apache License 2.0: see `NOTICE`.
struct Names: Decodable, Sendable {
    struct Cluster: Decodable, Sendable {
        var name: String
        var attributes: [String: String]
    }
    private var clusters: [String: Cluster]
    private var deviceTypes: [String: String]

    static let matter: Names = {
        guard let url = Bundle.module.url(forResource: "names", withExtension: "json"),
            let data = try? Data(contentsOf: url), let names = try? JSONDecoder().decode(Names.self, from: data)
        else { return Names(clusters: [:], deviceTypes: [:]) }
        return names
    }()

    func cluster(_ id: ClusterID) -> String { clusters["\(id.rawValue)"]?.name ?? "Cluster \(id)" }

    func attribute(_ id: AttributeID, of cluster: ClusterID) -> String {
        let globals: [UInt32: String] = [
            0xfff8: "Generated Commands", 0xfff9: "Accepted Commands", 0xfffb: "Attributes", 0xfffc: "Features",
            0xfffd: "Revision",
        ]
        return clusters["\(cluster.rawValue)"]?.attributes["\(id.rawValue)"] ?? globals[id.rawValue]
            ?? "Attribute \(id)"
    }

    func deviceType(_ id: DeviceTypeID) -> String { deviceTypes["\(id.rawValue)"] ?? "Device type \(id)" }
}

extension TLVValue {
    /// The value as the inspector shows it.
    var text: String {
        switch self {
        case .int(let value): "\(value)"
        case .uint(let value): "\(value)"
        case .bool(let value): value ? "true" : "false"
        case .float(let value): "\(value)"
        case .double(let value): "\(value)"
        case .string(let value): "“\(value)”"
        case .bytes(let value): value.isEmpty ? "no bytes" : value.map { String(format: "%02x", $0) }.joined()
        case .null: "null"
        case .array(let values): "[" + values.map(\.text).joined(separator: ", ") + "]"
        case .structure(let elements), .list(let elements):
            "{" + elements.map { "\($0.tag.text)\($0.value.text)" }.joined(separator: ", ") + "}"
        }
    }
}

extension TLVTag {
    fileprivate var text: String {
        switch self {
        case .anonymous: ""
        case .context(let number): "\(number): "
        case .common(let number), .implicit(let number): "\(number): "
        case .fullyQualified(let vendor, let profile, let tag): "\(vendor)/\(profile)/\(tag): "
        }
    }
}
