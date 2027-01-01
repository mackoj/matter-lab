import Foundation
import Matter
import MatterNIO
import MatterTestCredentials
import Testing

@testable import LabFeature

/// The app against a lamp in the same process, over real sockets. Only discovery is replaced, so that nothing else on
/// the network matters.
@MainActor @Suite(.timeLimit(.minutes(1)))
struct LabTests {
    @Test func aLampIsAddedCommandedAndFollowed() async throws {
        // Given a lamp that waits to be added, and a new lab
        let home = try await Home()
        let lab = home.lab()
        await lab.start()

        // When it is added without a name
        try await lab.add(code: " 34970112332 ", name: "")

        // Then it has its product's name, and tells all it has
        let device = try #require(lab.devices.first)
        #expect(device.record.name == "Terminal Lamp")
        try await eventually { device.presence == .online && device.endpoints.count == 3 }
        #expect(device.endpoints.map(\.id) == [0, 1, 2])
        #expect(device.value(of: TemperatureMeasurement.measuredValue, endpoint: 2) == 2150)

        // When it is turned on
        await lab.send(OnOff.On(), to: device, endpoint: 1)

        // Then the subscription says so
        try await eventually { device.value(of: OnOff.onOff, endpoint: 1) == true }
        await home.close(lab)
    }

    @Test func devicesAndFabricSurviveARestart() async throws {
        // Given a lab with a lamp, which closed
        let home = try await Home()
        let first = home.lab()
        await first.start()
        try await first.add(code: "34970112332", name: "Desk")
        await first.stop()

        // When the app starts again
        let second = home.lab()
        await second.start()

        // Then the lamp is there and answers
        let device = try #require(second.devices.first)
        #expect(device.record.name == "Desk")
        try await eventually { device.presence == .online }

        // When it comes back from the background, Then it answers again, once
        await second.stop()
        await second.start()
        #expect(second.devices.count == 1)
        try await eventually { device.presence == .online }
        await home.close(second)
    }

    @Test func aSharedLampHasTwoOwnersUntilItIsRemoved() async throws {
        // Given a lamp added by one lab
        let home = try await Home()
        let lab = home.lab()
        await lab.start()
        try await lab.add(code: "34970112332", name: "Desk")
        let device = try #require(lab.devices.first)

        // When it is shared, and added by another with the code
        let payload = try await lab.share(device)
        let guest = Lab(storage: .inMemory(), makeNetwork: home.network)
        await guest.start()
        try await guest.add(code: payload.manualCode, name: "Guest")
        #expect(await home.device.fabricIDs.count == 2)

        // Then removing it takes it off the list and off the fabric
        try await lab.remove(device)
        #expect(lab.devices.isEmpty)
        #expect(try home.storage.loadDevices().isEmpty)
        #expect(await home.device.fabricIDs.count == 1)
        await guest.stop()
        await home.close(lab)
    }

    @Test func aWrongCodeIsExplained() async throws {
        let home = try await Home()
        let lab = home.lab()
        await lab.start()
        await #expect(throws: MatterError.invalidSetupCode) { try await lab.add(code: "12345", name: "") }
        #expect(lab.devices.isEmpty)
        #expect(lab.log.entries.last?.kind == .failure)
        #expect(!lab.log.text.contains("12345"))
        await home.close(lab)
    }

    @Test func theExportLeavesOutWhatIsPrivate() async throws {
        let home = try await Home()
        let lab = home.lab()
        await lab.start()
        try await lab.add(code: "34970112332", name: "Desk")
        let device = try #require(lab.devices.first)
        try await eventually { device.presence == .online && device.endpoints.count == 3 }
        #expect(device.report.contains("Product Name: “Terminal Lamp”"))
        #expect(!device.report.contains("LAB-SERIAL"))
        #expect(device.report.contains("NOCs: (left out)"))
        await home.close(lab)
    }
}

struct DiscoveryTests {
    @Test func aServiceBecomesANode() {
        let txt = BonjourSearch.txt(Array("\u{6}D=3840\u{e}VP=65521+32768\u{4}CM=1\u{7}DN=Lamp".utf8))
        #expect(txt == ["D": "3840", "VP": "65521+32768", "CM": "1", "DN": "Lamp"])
        let address = PeerAddress(host: "fe80::1%en0", port: 5540)
        let node = BonjourDiscovery.node(.init(addresses: [address], txt: txt))
        #expect(
            node
                == CommissionableNode(
                    discriminator: 3840, vendorID: 65521, productID: 32768, name: "Lamp", addresses: [address]))
    }

    @Test(arguments: [[], [5], [3, 68], [0], [1, 61], [255, 1, 2]] as [[UInt8]])
    func aBrokenRecordIsIgnored(bytes: [UInt8]) { #expect(BonjourSearch.txt(bytes)["D"] == nil) }

    @Test func anInstanceIsNamedAfterItsFabricAndNode() {
        // The example of the core specification, section 4.3.2.1.
        #expect(
            BonjourDiscovery.instanceName(of: 0x8FC7_7724_01CD_0696, compressedFabricID: 0x2906_C908_D115_D362)
                == "2906C908D115D362-8FC7772401CD0696")
    }
}

struct NamesTests {
    @Test func numbersHaveNames() {
        #expect(Names.matter.cluster(OnOff.id) == "On Off")
        #expect(Names.matter.attribute(0x0000, of: LevelControl.id) == "Current Level")
        #expect(Names.matter.attribute(0xfffd, of: LevelControl.id) == "Revision")
        #expect(Names.matter.deviceType(0x0015) == "Contact Sensor")
        #expect(Names.matter.cluster(0xfff1_fc00) == "Cluster 0xFFF1FC00")
    }
}

// MARK: Support

/// A lamp, and where the lab finds it.
@MainActor
private struct Home {
    let device: MatterDevice
    let storage = LabStorage.inMemory()
    let network: @Sendable (_ onProblem: @escaping @Sendable (String) -> Void) async throws -> Lab.Network

    init() async throws {
        let transport = try await UDPTransport()
        let directory = Directory()
        device = try await MatterDevice(
            configuration: DeviceConfiguration(
                vendorID: .test, productID: 0x8000, vendorName: "Matter Lab", productName: "Terminal Lamp",
                serialNumber: "LAB-SERIAL", uniqueID: "lab", passcode: 20_202_021, discriminator: 3840),
            endpoints: [.colorLight(id: 1), .temperatureSensor(id: 2, value: 2150)],
            attestation: MatterTestCredentials.deviceAttestation(), transport: transport, discovery: directory,
            storage: MemoryStorage())
        try await device.start()
        network = { _ in Lab.Network(transport: try await UDPTransport(), discovery: directory) }
    }

    func lab() -> Lab { Lab(storage: storage, makeNetwork: network) }

    func close(_ lab: Lab) async {
        await lab.stop()
        await device.stop()
    }
}

private actor MemoryStorage: MatterStorage {
    private var bytes: [UInt8]?
    func load() -> [UInt8]? { bytes }
    func save(_ bytes: [UInt8]) { self.bytes = bytes }
}

/// Discovery that knows one device, on this machine.
private actor Directory: MatterDiscovery {
    private var advertised: [MatterAdvertisement] = []
    private var port: UInt16 = 0

    func advertise(_ advertisements: [MatterAdvertisement], port: UInt16) {
        advertised = advertisements
        self.port = port
    }

    private var address: PeerAddress { PeerAddress(host: "::1", port: port) }

    func commissionableNodes() -> AsyncStream<CommissionableNode> {
        AsyncStream { continuation in
            for case .commissionable(let discriminator, let vendor, let product, _, let name, _) in advertised {
                continuation.yield(
                    CommissionableNode(
                        discriminator: discriminator, vendorID: vendor, productID: product, name: name,
                        addresses: [address]))
            }
        }
    }

    func addresses(of node: NodeID, compressedFabricID: UInt64) -> AsyncStream<[PeerAddress]> {
        AsyncStream { $0.yield([address]) }
    }
}

@MainActor
private func eventually(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    let end = ContinuousClock.now + .seconds(20)
    while !condition() {
        guard ContinuousClock.now < end else {
            Issue.record("it never happened", sourceLocation: sourceLocation)
            throw CancellationError()
        }
        try await Task.sleep(for: .milliseconds(20))
    }
}
