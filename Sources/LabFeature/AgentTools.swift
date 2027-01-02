#if os(macOS)
import Foundation
import MCP
import Matter

/// What an AI agent can do: see the devices, and use lights and plugs.
///
/// Adding, removing and sharing devices is left out on purpose: that decides who owns them.
@MainActor
struct AgentTools {
    var lab: Lab

    /// Shown to the agent, which can correct itself.
    struct Problem: LocalizedError {
        var errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    struct Summary: Codable, Sendable {
        struct Endpoint: Codable, Sendable {
            var endpoint: UInt16
            var types: [String]
            var isOn: Bool?
            var brightnessPercent: Int?
        }
        var id: String
        var name: String
        var presence: String
        var endpoints: [Endpoint]
    }

    struct Devices: Codable, Sendable { var devices: [Summary] }
    struct Nothing: Decodable, Sendable {}

    struct Target: Decodable, Sendable {
        var device: String
        var endpoint: UInt16?
    }

    struct Brightness: Decodable, Sendable {
        var device: String
        var endpoint: UInt16?
        var percent: Double
    }

    struct Color: Decodable, Sendable {
        var device: String
        var endpoint: UInt16?
        var hue: Double?
        var saturation: Double?
        var kelvin: Double?
    }

    func makeServer() async -> Server {
        let server = Server(name: "matter-lab", version: "1.0.0")
        await server.addTool(
            Tool(
                name: "list_devices",
                description: "Lists the Matter devices of this home, with their ids, and what lights and plugs do.",
                inputSchema: ["type": "object"], annotations: [.readOnly]),
            arguments: Nothing.self, output: Devices.self
        ) { _, _ in await Devices(devices: summaries()) }

        await server.addTool(
            Tool(
                name: "read_device",
                description: "Everything a device says: each endpoint, cluster and attribute, in the units of Matter.",
                inputSchema: Self.schema([:], needsEndpoint: false), annotations: [.readOnly]),
            arguments: Target.self
        ) { target, _ in try await .text(device(target.device).report) }

        await server.addTool(
            Tool(name: "turn_on", description: "Turns a light or a plug on.", inputSchema: Self.schema([:])),
            arguments: Target.self
        ) { target, _ in try await send(OnOff.On(), to: target.device, target.endpoint) }

        await server.addTool(
            Tool(name: "turn_off", description: "Turns a light or a plug off.", inputSchema: Self.schema([:])),
            arguments: Target.self
        ) { target, _ in try await send(OnOff.Off(), to: target.device, target.endpoint) }

        await server.addTool(
            Tool(
                name: "set_brightness", description: "Sets the brightness of a light, and turns it on.",
                inputSchema: Self.schema(["percent": Self.number(1, 100)], required: ["percent"])),
            arguments: Brightness.self
        ) { target, _ in
            let level = UInt8((try Self.check(target.percent, 1...100, "percent") * 2.54).rounded())
            return try await send(
                LevelControl.MoveToLevelWithOnOff(level: level, transitionTime: .seconds(0.5)), to: target.device,
                target.endpoint)
        }

        await server.addTool(
            Tool(
                name: "set_color",
                description: """
                    Sets the color of a light: either hue and saturation together, or kelvin for a warm or cold white. \
                    The light has to be on.
                    """,
                inputSchema: Self.schema([
                    "hue": Self.number(0, 360), "saturation": Self.number(0, 100), "kelvin": Self.number(1000, 20000),
                ])),
            arguments: Color.self
        ) { target, _ in
            switch (target.hue, target.saturation, target.kelvin) {
            case (let hue?, let saturation?, nil):
                let hue = UInt8((try Self.check(hue, 0...360, "hue") / 360 * 254).rounded())
                let saturation = UInt8((try Self.check(saturation, 0...100, "saturation") * 2.54).rounded())
                return try await send(
                    ColorControl.MoveToHueAndSaturation(
                        hue: hue, saturation: saturation, transitionTime: .seconds(0.5)), to: target.device,
                    target.endpoint)
            case (nil, nil, let kelvin?):
                let mireds = UInt16((1_000_000 / (try Self.check(kelvin, 1000...20000, "kelvin"))).rounded())
                return try await send(
                    ColorControl.MoveToColorTemperature(mireds: mireds, transitionTime: .seconds(0.5)),
                    to: target.device, target.endpoint)
            default: throw Problem("Give hue and saturation, or only kelvin.")
            }
        }
        return server
    }

    // MARK: Devices

    private func summaries() -> [Summary] {
        lab.devices.map { device in
            Summary(
                id: device.id.description, name: device.record.name, presence: "\(device.presence)",
                endpoints: device.endpoints.filter { $0.id != 0 }.map { endpoint in
                    let level = device.value(of: LevelControl.currentLevel, endpoint: endpoint.id) ?? nil
                    return Summary.Endpoint(
                        endpoint: endpoint.id.rawValue, types: endpoint.deviceTypes.map(\.id.title),
                        isOn: device.value(of: OnOff.onOff, endpoint: endpoint.id),
                        brightnessPercent: level.map { Int((Double($0) / 2.54).rounded()) })
                })
        }
    }

    private func device(_ id: String) throws -> DeviceModel {
        guard let device = lab.devices.first(where: { $0.id.description == id }) else {
            throw Problem("No device has the id \(id). list_devices gives the ids.")
        }
        return device
    }

    private func send<Command: ClusterCommand>(
        _ command: Command, to id: String, _ endpoint: UInt16?
    ) async throws -> CallTool.Result {
        let device = try device(id)
        let able = device.endpoints.map(\.id).filter { device.has(Command.Cluster.id, endpoint: $0) }
        guard let endpoint = endpoint.map(EndpointID.init(rawValue:)) ?? able.first, able.contains(endpoint) else {
            throw Problem("\(device.record.name) can't do that\(endpoint.map { " on endpoint \($0)" } ?? "").")
        }
        do { try await lab.perform(command, on: device, endpoint: endpoint, sender: "AI agent") } catch {
            throw Problem(explain(error))
        }
        return .text("Done.")
    }

    // MARK: Arguments

    private nonisolated static func check(
        _ value: Double, _ range: ClosedRange<Double>, _ name: String
    ) throws -> Double {
        guard range.contains(value) else {
            throw Problem("\(name) goes from \(Int(range.lowerBound)) to \(Int(range.upperBound)).")
        }
        return value
    }

    private static func number(_ minimum: Int, _ maximum: Int) -> Value {
        ["type": "number", "minimum": .int(minimum), "maximum": .int(maximum)]
    }

    private static func schema(
        _ extra: [String: Value], required: [Value] = [], needsEndpoint: Bool = true
    ) -> Value {
        var properties = extra
        properties["device"] = ["type": "string", "description": "An id from list_devices"]
        if needsEndpoint {
            properties["endpoint"] = [
                "type": "integer", "description": "Which part of the device; the first able one if left out",
            ]
        }
        return ["type": "object", "properties": .object(properties), "required": .array(["device"] + required)]
    }
}
#endif
