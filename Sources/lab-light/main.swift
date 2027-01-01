// A lamp that exists only in the terminal, to try Matter Lab without a real one.
//
//     swift run lab-light [<port>]
import Dispatch
import Foundation
import Matter
import MatterNIO
import MatterTestCredentials

/// Forgets everything at the end: each start is a lamp fresh from the factory.
actor MemoryStorage: MatterStorage {
    private var bytes: [UInt8]?
    func load() -> [UInt8]? { bytes }
    func save(_ bytes: [UInt8]) { self.bytes = bytes }
}

let port = CommandLine.arguments.dropFirst().first.flatMap { UInt16($0) } ?? UDPTransport.matterPort
let configuration = DeviceConfiguration(
    vendorID: .test, productID: 0x8000, vendorName: "Matter Lab", productName: "Terminal Lamp", serialNumber: "LAB-1",
    uniqueID: "lab-light-1", passcode: 20_202_021, discriminator: 3840)
let device = try await MatterDevice(
    configuration: configuration,
    endpoints: [.colorLight(id: 1), .temperatureSensor(id: 2, value: 2150), .contactSensor(id: 3, isClosed: true)],
    attestation: MatterTestCredentials.deviceAttestation(), transport: UDPTransport(port: port),
    discovery: MulticastDiscovery(), storage: MemoryStorage())
try await device.start()
setvbuf(stdout, nil, _IOLBF, 0)
print("The lamp waits for 15 minutes. Its code:", try configuration.setupPayload().manualCode)

// Says goodbye when it is told to stop, or apps would look for it for an hour.
let signals = [SIGINT, SIGTERM].map { number in
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
    source.setEventHandler {
        Task {
            await device.stop()
            exit(0)
        }
    }
    source.resume()
    return source
}

await withThrowingTaskGroup(of: Void.self) { group in
    group.addTask {
        for await isOn in await device.values(of: OnOff.onOff, endpoint: 1) { print(isOn ? "on" : "off") }
    }
    group.addTask {
        for await level in await device.values(of: LevelControl.currentLevel, endpoint: 1) {
            print("brightness", level.map { "\($0)" } ?? "unknown")
        }
    }
    group.addTask {
        for await color in await device.colors(endpoint: 1) { print("color", color) }
    }
    // The room warms up slowly, which gives the app something to show.
    group.addTask {
        for value in Int16(2150)... {
            try await device.set(TemperatureMeasurement.measuredValue, to: value, endpoint: 2)
            try await Task.sleep(for: .seconds(10))
        }
    }
}
