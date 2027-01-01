import Foundation
import Matter
import Observation

/// A device and everything it says about itself, kept up to date by one subscription.
@MainActor @Observable
final class DeviceModel: Identifiable {
    enum Presence { case connecting, online, unreachable }

    /// One function of the device.
    struct Endpoint: Identifiable {
        var id: EndpointID
        var deviceTypes: [DeviceTypeID]
        var clusters: [ClusterID]
    }

    nonisolated let id: NodeID
    var record: DeviceRecord
    private(set) var presence = Presence.connecting
    private(set) var values: [AttributePath: TLVValue] = [:]
    private(set) var failures: [AttributePath: InteractionStatus] = [:]
    private(set) var changedAt: Date?

    init(record: DeviceRecord) {
        id = NodeID(rawValue: record.id)
        self.record = record
    }

    /// Follows every attribute until the task is cancelled or the controller stops.
    func follow(_ node: MatterNode, log: LabLog) async {
        presence = .connecting
        for await update in node.updates(of: [AttributePath()]) {
            switch update {
            case .reports(let reports):
                if presence != .online { log.add("\(record.name) is online.") }
                presence = .online
                changedAt = .now
                for report in reports {
                    switch report.result {
                    case .success(let value):
                        values[report.path] = value
                        failures[report.path] = nil
                    case .failure(let status): failures[report.path] = status
                    }
                }
            case .events: break
            case .unreachable:
                if presence != .unreachable { log.add("\(record.name) doesn't answer.", .failure) }
                presence = .unreachable
            @unknown default: break
            }
        }
    }

    /// The last value heard, if the device has this attribute.
    func value<C: Cluster, Value>(of attribute: Attribute<C, Value>, endpoint: EndpointID) -> Value? {
        values[.attribute(attribute, endpoint: endpoint)].flatMap { try? Value(tlv: $0) }
    }

    func has(_ cluster: ClusterID, endpoint: EndpointID) -> Bool {
        value(of: Descriptor.serverClusters, endpoint: endpoint)?.contains(cluster) ?? false
    }

    var endpoints: [Endpoint] {
        let all = [0] + (value(of: Descriptor.parts, endpoint: 0) ?? [])
        return Set(all).sorted().map { id in
            Endpoint(
                id: id, deviceTypes: (value(of: Descriptor.deviceTypes, endpoint: id) ?? []).map(\.id),
                clusters: (value(of: Descriptor.serverClusters, endpoint: id) ?? []).sorted())
        }
    }

    func attributes(of cluster: ClusterID, endpoint: EndpointID) -> [AttributePath] {
        Set(values.keys).union(failures.keys)
            .filter { $0.endpoint == endpoint && $0.cluster == cluster }
            .sorted { ($0.attribute ?? 0) < ($1.attribute ?? 0) }
    }

    /// Everything the device says, to attach to an issue.
    var report: String {
        var lines = ["\(record.name), \(presence)"]
        for endpoint in endpoints {
            let types = endpoint.deviceTypes.map(Names.matter.deviceType).joined(separator: ", ")
            lines.append("\nEndpoint \(endpoint.id.rawValue): \(types)")
            for cluster in endpoint.clusters {
                lines.append("  \(Names.matter.cluster(cluster)) (\(cluster))")
                for path in attributes(of: cluster, endpoint: endpoint.id) {
                    guard let attribute = path.attribute else { continue }
                    let name = Names.matter.attribute(attribute, of: cluster)
                    let isPrivate = Self.isPrivate(path)
                    let value = values[path]?.text ?? failures[path].map { "\($0)" } ?? ""
                    lines.append("    \(name): \(isPrivate ? "(left out)" : value)")
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    /// What identifies a home or an object: certificates, access lists, networks, serial numbers.
    private static func isPrivate(_ path: AttributePath) -> Bool {
        switch path.cluster {
        case 0x001f, 0x003e, 0x003f, 0x0031, 0x0033, 0x0035, 0x0036, 0x0037: true
        case BasicInformation.id, 0x0039: [0x0005, 0x0006, 0x000f, 0x0012].contains(path.attribute?.rawValue)
        default: false
        }
    }
}
