import Foundation
import Matter
import MatterClusters

// What the numbers of the protocol stand for. Unknown ones are shown as numbers.

extension ClusterID {
    var title: String { name ?? "Cluster \(self)" }
}

extension AttributeID {
    func title(in cluster: ClusterID) -> String { name(in: cluster) ?? "Attribute \(self)" }
}

extension DeviceTypeID {
    var title: String { name ?? "Device type \(self)" }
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
