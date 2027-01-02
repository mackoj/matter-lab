import Foundation
import Matter
import MatterNIO
import Observation

/// What happened, newest last. It never holds a setup code or a key.
@MainActor @Observable
final class LabLog {
    enum Kind { case note, success, failure }
    struct Entry: Identifiable {
        let id = UUID()
        let date = Date.now
        var kind: Kind
        var text: String
    }

    private(set) var entries: [Entry] = []

    func add(_ text: String, _ kind: Kind = .note) {
        entries.append(Entry(kind: kind, text: text))
        if entries.count > 500 { entries.removeFirst() }
    }

    func clear() { entries = [] }

    var text: String {
        entries.map { "\($0.date.formatted(.iso8601.time(includingFractionalSeconds: true))) \($0.text)" }
            .joined(separator: "\n")
    }
}

/// The app's home: one fabric, its devices, and the controller while the app is on screen.
@MainActor @Observable
final class Lab {
    enum State {
        case stopped
        case running(MatterController)
        case failed(String)
    }

    struct Network: Sendable {
        var transport: any MatterTransport
        var discovery: any MatterDiscovery
    }

    private(set) var state = State.stopped
    private(set) var devices: [DeviceModel] = []
    private(set) var nearby: [CommissionableNode] = []
    let log = LabLog()
    private let storage: LabStorage
    private let makeNetwork: @Sendable (_ onProblem: @escaping @Sendable (String) -> Void) async throws -> Network
    private var followers: [NodeID: Task<Void, Never>] = [:]

    /// A lab on the real network, whose fabric is in the keychain.
    static func live() -> Lab {
        Lab(storage: .live()) { onProblem in
            Network(transport: try await UDPTransport(), discovery: BonjourDiscovery(onProblem: onProblem))
        }
    }

    init(
        storage: LabStorage,
        makeNetwork:
            @escaping @Sendable (_ onProblem: @escaping @Sendable (String) -> Void) async throws -> Network
    ) {
        self.storage = storage
        self.makeNetwork = makeNetwork
    }

    /// Opens the network and follows every device.
    func start() async {
        guard case .stopped = state else { return }
        do {
            let authority = try authority()
            let network = try await makeNetwork { [weak self] problem in
                Task { @MainActor in self?.log.add(problem, .failure) }
            }
            let controller = await MatterController(
                authority: authority, transport: network.transport, discovery: network.discovery)
            state = .running(controller)
            if devices.isEmpty { devices = try storage.loadDevices().map(DeviceModel.init) }
            for device in devices { follow(device, with: controller) }
        } catch {
            state = .failed(explain(error))
            log.add("The lab can't start. \(explain(error))", .failure)
        }
    }

    /// Closes everything: a phone closes the sockets of an app that leaves the screen anyway.
    func stop() async {
        for follower in followers.values { follower.cancel() }
        followers = [:]
        nearby = []
        if case .running(let controller) = state { await controller.stop() }
        state = .stopped
    }

    private func authority() throws -> FabricAuthority {
        if let bytes = try storage.loadAuthority() { return try FabricAuthority(decoding: bytes) }
        let new = try FabricAuthority(vendorID: .test)
        try storage.saveAuthority(new.encoded())
        return new
    }

    private func controller() throws -> MatterController {
        guard case .running(let controller) = state else { throw NodeError.notRunning }
        return controller
    }

    private func follow(_ device: DeviceModel, with controller: MatterController) {
        followers[device.id]?.cancel()
        followers[device.id] = Task { [log] in await device.follow(controller.node(device.id), log: log) }
    }

    // MARK: Adding and removing

    /// Looks for devices that wait to be added, until the task is cancelled.
    func search() async {
        nearby = []
        guard let controller = try? controller(), let found = try? await controller.commissionableNodes() else {
            return
        }
        for await node in found {
            nearby.removeAll { $0.discriminator == node.discriminator && $0.productID == node.productID }
            nearby.append(node)
        }
    }

    /// Adds a device from the code printed on it or shown by another app.
    ///
    /// Any device is accepted, genuine or not: the library has no list of the certificates of products yet.
    func add(code: String, name: String) async throws {
        let controller = try controller()
        let start = ContinuousClock.now
        log.add("Adding a device…")
        do {
            let code = code.trimmingCharacters(in: .whitespacesAndNewlines)
            let node = try await controller.commission(code: code, attestation: .acceptAnyDevice)
            // Kept at once: the device is a member of the fabric from here on.
            let device = DeviceModel(record: DeviceRecord(id: node.id.rawValue, name: name, addedAt: .now))
            devices.append(device)
            try save()
            if name.isEmpty {
                let product = try? await node.read(BasicInformation.productName, endpoint: 0)
                device.record.name = product.flatMap { $0.isEmpty ? nil : $0 } ?? "Device"
                try save()
            }
            follow(device, with: controller)
            log.add("Added \(device.record.name) in \(Self.seconds(since: start)).", .success)
        } catch {
            log.add("The device wasn't added. \(explain(error))", .failure)
            throw error
        }
    }

    func rename(_ device: DeviceModel, to name: String) {
        device.record.name = name
        do { try save() } catch { log.add("The name wasn't saved. \(explain(error))", .failure) }
    }

    /// Makes the device leave the fabric, then forgets it.
    func remove(_ device: DeviceModel) async throws {
        let name = device.record.name
        do { try await controller().node(device.id).remove() } catch {
            log.add("\(name) wasn't removed. \(explain(error))", .failure)
            throw error
        }
        log.add("\(name) left the fabric.", .success)
        try forget(device)
    }

    /// Takes the device off the list. It stays on the fabric, and needs a factory reset to be added again.
    func forget(_ device: DeviceModel) throws {
        followers.removeValue(forKey: device.id)?.cancel()
        devices.removeAll { $0.id == device.id }
        try save()
    }

    private func save() throws { try storage.saveDevices(devices.map(\.record)) }

    // MARK: Using

    /// Sends a command, and logs how it went.
    func send(_ command: some ClusterCommand, to device: DeviceModel, endpoint: EndpointID) async {
        try? await perform(command, on: device, endpoint: endpoint)
    }

    /// Sends a command, logs how it went, and throws when it failed. `sender` is who asked, when it isn't the user.
    func perform<Command: ClusterCommand>(
        _ command: Command, on device: DeviceModel, endpoint: EndpointID, sender: String? = nil
    ) async throws {
        let start = ContinuousClock.now
        let name = (sender.map { "\($0): " } ?? "") + "\(Command.Cluster.id.title) \(Command.self)"
        do {
            try await controller().node(device.id).invoke(command, endpoint: endpoint)
            log.add("\(device.record.name): \(name) in \(Self.seconds(since: start)).", .success)
        } catch {
            log.add("\(device.record.name): \(name) failed. \(explain(error))", .failure)
            throw error
        }
    }

    /// Lets another app add the device too. Returns its one-time code.
    func share(_ device: DeviceModel) async throws -> SetupPayload {
        do {
            let payload = try await controller().node(device.id).openCommissioningWindow()
            log.add("\(device.record.name) can be added by another app for 3 minutes.", .success)
            return payload
        } catch {
            log.add("\(device.record.name) can't be shared. \(explain(error))", .failure)
            throw error
        }
    }

    private static func seconds(since start: ContinuousClock.Instant) -> String {
        (ContinuousClock.now - start).formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 2)))
    }
}

/// What went wrong, and what to do about it where that is known.
func explain(_ error: any Error) -> String {
    switch error {
    case let error as CommissioningError: explain(error)
    case let error as NodeError: explain(error)
    case MatterError.invalidState: "What was stored can't be read."
    default: error.localizedDescription
    }
}

private func explain(_ error: CommissioningError) -> String {
    switch error {
    case .invalidCode(.wrongDigit): "A digit of the code is wrong."
    case .invalidCode: "This is not a Matter setup code: check its digits."
    case .invalidNodeID: "The lab chose an identifier that is not valid."
    case .noDeviceFound:
        "No device was found on the network. A new device has to be set up in another app first, then shared from there."
    case .wrongPasscode: "The setup code is not the one of this device."
    case .notGenuine(let reason): "The device couldn't prove that it is genuine: \(reason)."
    case .alreadyAdded: "This device was added already."
    case .tooManyFabrics: "The device belongs to as many homes as it can. Remove it from another app first."
    case .busy: "The device is busy. Try again in a few minutes."
    case .noAnswer: "The device stopped answering on the way."
    case .refused(let step, let code, let message): "The device refused \(step) with code \(code). \(message)"
    case .invalidResponse(let reason): "The device answered something unexpected: \(reason)."
    case .notRunning: "The lab is closed."
    case .cancelled: "It was cancelled."
    @unknown default: "\(error)"
    }
}

private func explain(_ error: NodeError) -> String {
    switch error {
    case .unreachable: "The device can't be reached."
    case .noAnswer: "The device didn't answer in time. It may have done it."
    case .notInFabric: "The device doesn't know this app anymore. It was reset, or removed by another app."
    case .busy: "The device is busy. Try again in a few minutes."
    case .refused(let status, _): "The device answered with \(status)."
    case .tooLarge: "This is too much for one message."
    case .invalidResponse(let reason): "The device answered something unexpected: \(reason)."
    case .notRunning: "The lab is closed."
    case .cancelled: "It was cancelled."
    @unknown default: "\(error)"
    }
}
