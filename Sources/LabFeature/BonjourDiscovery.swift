import Dispatch
import Foundation
import Matter
import dnssd

/// Finds Matter nodes with the system's Bonjour.
///
/// `MulticastDiscovery`, from swift-matter, opens its own multicast sockets, which iOS only allows with an entitlement
/// that Apple grants on request. Bonjour needs the local network permission and two lines of `Info.plist`.
struct BonjourDiscovery: MatterDiscovery {
    struct Unsupported: Error {}

    /// Told when the system refuses, for instance because the user denied access to the local network.
    var onProblem: @Sendable (String) -> Void = { _ in }

    /// The app only controls devices: it has nothing to advertise.
    func advertise(_ advertisements: [MatterAdvertisement], port: UInt16) async throws { throw Unsupported() }

    /// Each search ends with its stream.
    func close() async {}

    func commissionableNodes() async throws -> AsyncStream<CommissionableNode> {
        let (stream, continuation) = AsyncStream.makeStream(of: CommissionableNode.self)
        let search = BonjourSearch(onProblem: onProblem)
        continuation.onTermination = { _ in search.stop() }
        // Nodes that advertise without an open window don't have this subtype.
        search.browse("_matterc._udp,_CM") { name, type, domain, interface in
            search.resolve(name, type, domain, interface) { service in
                if let node = Self.node(service) { continuation.yield(node) }
            }
        }
        return stream
    }

    func addresses(of node: NodeID, compressedFabricID: UInt64) async throws -> AsyncStream<[PeerAddress]> {
        let (stream, continuation) = AsyncStream.makeStream(of: [PeerAddress].self)
        let search = BonjourSearch(onProblem: onProblem)
        continuation.onTermination = { _ in search.stop() }
        let name = Self.instanceName(of: node, compressedFabricID: compressedFabricID)
        search.resolve(name, "_matter._tcp", "local.", UInt32(kDNSServiceInterfaceIndexAny)) { service in
            continuation.yield(service.addresses)
        }
        return stream
    }

    /// Both identifiers in 16 hexadecimal digits (core specification, section 4.3.2.1).
    static func instanceName(of node: NodeID, compressedFabricID: UInt64) -> String {
        String(format: "%016llX-%016llX", compressedFabricID, node.rawValue)
    }

    static func node(_ service: BonjourSearch.Service) -> CommissionableNode? {
        guard let discriminator = service.txt["D"].flatMap({ UInt16($0) }).flatMap({ try? Discriminator($0) }),
            !service.addresses.isEmpty
        else {
            return nil
        }
        let product = (service.txt["VP"] ?? "").split(separator: "+").map { UInt16($0) }
        return CommissionableNode(
            discriminator: discriminator, vendorID: product.first.flatMap { $0 }.map(VendorID.init(rawValue:)),
            productID: product.dropFirst().first.flatMap { $0 }.map(ProductID.init(rawValue:)),
            name: service.txt["DN"], addresses: service.addresses)
    }
}

/// Some Bonjour queries that end together.
///
/// Unchecked: everything it holds is only touched on `queue`, where the system calls back too.
final class BonjourSearch: @unchecked Sendable {
    struct Service {
        var addresses: [PeerAddress]
        var txt: [String: String]
    }

    private typealias Found = (String, String, String, UInt32) -> Void
    private typealias Resolved = (String, UInt16, [String: String], UInt32) -> Void
    private typealias Located = (String, Bool) -> Void

    /// Carries a closure through a C callback.
    private final class Box<Body> {
        let body: Body
        init(_ body: Body) { self.body = body }
        static func body(_ context: UnsafeMutableRawPointer?) -> Body? {
            context.map { Unmanaged<Box<Body>>.fromOpaque($0).takeUnretainedValue().body }
        }
    }

    private let queue = DispatchQueue(label: "fr.macko.MatterLab.bonjour")
    private let onProblem: @Sendable (String) -> Void
    private var queries: [DNSServiceRef] = []
    /// Kept alive as long as the queries that call them.
    private var boxes: [AnyObject] = []
    private var isStopped = false

    init(onProblem: @escaping @Sendable (String) -> Void) { self.onProblem = onProblem }

    func stop() {
        queue.async { [self] in
            isStopped = true
            for query in queries { DNSServiceRefDeallocate(query) }
            queries = []
            boxes = []
        }
    }

    private func start<Body>(
        _ body: Body, _ make: (inout DNSServiceRef?, UnsafeMutableRawPointer) -> DNSServiceErrorType
    ) {
        dispatchPrecondition(condition: .onQueue(queue))
        guard !isStopped else { return }
        let box = Box(body)
        var query: DNSServiceRef?
        let error = make(&query, Unmanaged.passUnretained(box).toOpaque())
        guard error == kDNSServiceErr_NoError, let query else { return report(error) }
        boxes.append(box)
        queries.append(query)
        report(DNSServiceSetDispatchQueue(query, queue))
    }

    private func report(_ error: DNSServiceErrorType) {
        switch Int(error) {
        case kDNSServiceErr_NoError: break
        case kDNSServiceErr_PolicyDenied:
            onProblem("This app may not use the local network. Allow it in the privacy settings of the system.")
        default: onProblem("Bonjour failed, with error \(error).")
        }
    }

    /// Looks for services. `found` is called on the queue.
    func browse(_ type: String, found: @escaping @Sendable (String, String, String, UInt32) -> Void) {
        queue.async { [self] in
            start(found as Found) { query, context in
                DNSServiceBrowse(
                    &query, 0, 0, type, nil,
                    { _, flags, interface, error, name, type, domain, context in
                        guard error == kDNSServiceErr_NoError, flags & UInt32(kDNSServiceFlagsAdd) != 0, let name,
                            let type, let domain
                        else { return }
                        Box<Found>.body(context)?(
                            String(cString: name), String(cString: type), String(cString: domain), interface)
                    }, context)
            }
        }
    }

    /// Finds where a service is, again each time it moves. `resolved` is called on the queue.
    func resolve(
        _ name: String, _ type: String, _ domain: String, _ interface: UInt32,
        resolved: @escaping @Sendable (Service) -> Void
    ) {
        queue.async { [self] in
            let locate: Resolved = { [weak self] host, port, txt, interface in
                self?.locate(host, interface) {
                    resolved(Service(addresses: $0.map { PeerAddress(host: $0, port: port) }, txt: txt))
                }
            }
            start(locate) { query, context in
                DNSServiceResolve(
                    &query, 0, interface, name, type, domain,
                    { _, _, interface, error, _, host, port, length, bytes, context in
                        guard error == kDNSServiceErr_NoError, let host else { return }
                        let record = UnsafeBufferPointer(start: bytes, count: Int(length))
                        Box<Resolved>.body(context)?(
                            String(cString: host), UInt16(bigEndian: port), BonjourSearch.txt(Array(record)), interface)
                    }, context)
            }
        }
    }

    private func locate(_ host: String, _ interface: UInt32, _ located: @escaping ([String]) -> Void) {
        var addresses: [String] = []
        let collect: Located = { address, isLast in
            if !addresses.contains(address) { addresses.append(address) }
            if isLast { located(addresses) }
        }
        start(collect) { query, context in
            DNSServiceGetAddrInfo(
                &query, 0, interface, UInt32(kDNSServiceProtocol_IPv4 | kDNSServiceProtocol_IPv6), host,
                { _, flags, _, error, _, address, _, context in
                    guard error == kDNSServiceErr_NoError, flags & UInt32(kDNSServiceFlagsAdd) != 0, let address,
                        let text = BonjourSearch.text(address)
                    else { return }
                    Box<Located>.body(context)?(
                        text, flags & UInt32(kDNSServiceFlagsMoreComing) == 0)
                }, context)
        }
    }

    /// An address in digits, with its interface when it only means something there: `fe80::1%en0`.
    private static func text(_ address: UnsafePointer<sockaddr>) -> String? {
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let length = socklen_t(address.pointee.sa_len)
        guard getnameinfo(address, length, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else {
            return nil
        }
        return String(decoding: host.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// Reads `key=value` strings, each after its length (RFC 6763, section 6).
    static func txt(_ bytes: [UInt8]) -> [String: String] {
        var result: [String: String] = [:]
        var rest = bytes[...]
        while let length = rest.popFirst(), rest.count >= Int(length) {
            let entry = String(decoding: rest.prefix(Int(length)), as: UTF8.self)
            rest = rest.dropFirst(Int(length))
            let parts = entry.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, result[String(parts[0])] == nil else { continue }
            result[String(parts[0])] = String(parts[1])
        }
        return result
    }
}
