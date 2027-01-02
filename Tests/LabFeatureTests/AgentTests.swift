#if os(macOS)
import Foundation
import MCP
import Matter
import Testing

@testable import LabFeature

/// An AI agent, played by the client of the protocol's SDK, against the app and a lamp, over real sockets.
@MainActor @Suite(.timeLimit(.minutes(1)))
struct AgentTests {
    @Test(arguments: [nil, Version.latestHandshake])
    func anAgentSeesAndUsesALamp(version: String?) async throws {
        // Given a lamp in the lab, and agents allowed
        let home = try await Home()
        let lab = home.lab()
        await lab.start()
        try await lab.add(code: "34970112332", name: "Desk")
        let lamp = try #require(lab.devices.first)
        try await eventually { lamp.presence == .online && lamp.endpoints.count == 3 }
        let access = access(lab, home)
        await access.allow()
        let client = try await connect(access, version: version)

        // Then it finds the lamp, and nothing that changes who owns it
        let tools = try await client.listTools().tools.map(\.name)
        #expect(
            Set(tools) == ["list_devices", "read_device", "turn_on", "turn_off", "set_brightness", "set_color"])
        let list = try await client.callTool(name: "list_devices", arguments: [:])
        let devices = try JSONDecoder().decode(
            AgentTools.Devices.self, from: Data((list.content.first?.textValue ?? "").utf8))
        let found = try #require(devices.devices.first)
        #expect(found.name == "Desk")
        #expect(found.endpoints.first?.isOn == false)

        // And reads it, without what is private
        let report = try await client.callTool(name: "read_device", arguments: ["device": .string(found.id)])
        #expect(report.content.first?.textValue?.contains("Terminal Lamp") == true)
        #expect(report.content.first?.textValue?.contains("LAB-SERIAL") == false)

        // When it uses it, Then the lamp obeys and the log says who asked
        for (tool, arguments) in [
            ("turn_on", [:]), ("set_brightness", ["percent": 50]), ("set_color", ["hue": 180, "saturation": 100]),
        ] as [(String, [String: Value])] {
            let result = try await client.callTool(
                name: tool, arguments: arguments.merging(["device": .string(found.id)]) { $1 })
            #expect(result.isError != true, "\(tool)")
        }
        try await eventually {
            lamp.value(of: OnOff.onOff, endpoint: 1) == true
                && lamp.value(of: LevelControl.currentLevel, endpoint: 1) == 127
                && lamp.value(of: ColorControl.currentHue, endpoint: 1) == 127
        }
        #expect(lab.log.text.contains("Desk: AI agent: On/Off On in"))

        // And what can't be done is an error that it can read
        for arguments in [
            ["device": "nothing", "percent": 50], ["device": .string(found.id), "percent": 500],
            ["device": .string(found.id), "percent": 50, "endpoint": 2],
        ] as [[String: Value]] {
            let result = try await client.callTool(name: "set_brightness", arguments: arguments)
            #expect(result.isError == true)
        }

        // When the lamp is gone, Then the agent is told that the command failed
        await home.device.stop()
        await lab.stop()
        let late = try await client.callTool(name: "turn_off", arguments: ["device": .string(found.id)])
        #expect(late.isError == true)
        await client.disconnect()
        await access.forbid()
    }

    @Test func onlyAProgramWithTheTokenGetsIn() async throws {
        let home = try await Home()
        let lab = home.lab()
        let access = access(lab, home)
        await access.allow()
        let token = access.token

        #expect(try await status(access, token: token) == 200)
        #expect(try await status(access, token: nil) == 401)
        #expect(try await status(access, token: String(token.dropLast()) + "x") == 401)
        // A web page, even one that knows the token
        #expect(try await status(access, token: token, origin: "https://example.com") == 403)
        #expect(!lab.log.text.contains(token))

        // When the token changes, Then the old one is worth nothing
        await access.changeToken()
        #expect(try await status(access, token: token) == 401)
        #expect(try await status(access, token: access.token) == 200)

        // When agents are forbidden, Then no one answers
        let url = try url(access)
        await access.forbid()
        await #expect(throws: URLError.self) { try await URLSession.shared.data(from: url) }
        await home.close(lab)
    }

    @Test func itStaysAsTheUserLeftIt() async throws {
        let home = try await Home()
        let lab = home.lab()
        let defaults = try #require(UserDefaults(suiteName: "agents-\(UUID())"))
        let first = AgentAccess(lab: lab, storage: home.storage, defaults: defaults, port: 0)
        await first.startIfWanted()
        #expect(first.state == .off)
        await first.allow()

        let second = AgentAccess(lab: lab, storage: home.storage, defaults: defaults, port: 0)
        await second.startIfWanted()
        #expect(second.claudeCommand?.contains(first.token) == true)

        // Two apps can't have the same port: the second says so
        let port = try #require(try url(first).port)
        let third = AgentAccess(lab: lab, storage: home.storage, defaults: defaults, port: port)
        await third.allow()
        guard case .failed = third.state else { return #expect(Bool(false), "the port was given twice") }
        await first.forbid()
        await second.forbid()
        await home.close(lab)
    }

    private func access(_ lab: Lab, _ home: Home) -> AgentAccess {
        AgentAccess(
            lab: lab, storage: home.storage, defaults: UserDefaults(suiteName: "agents-\(UUID())") ?? .standard, port: 0
        )
    }

    private func url(_ access: AgentAccess) throws -> URL {
        guard case .on(let port) = access.state else { throw URLError(.cannotConnectToHost) }
        return try #require(URL(string: "http://127.0.0.1:\(port)/mcp"))
    }

    private func connect(_ access: AgentAccess, version: String?) async throws -> Client {
        let client = Client(
            name: "test", version: "1", configuration: version == nil ? .default : .handshake)
        let token = access.token
        let transport = HTTPClientTransport(
            endpoint: try url(access),
            requestModifier: { $0.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") })
        try await client.connect(transport: transport)
        return client
    }

    private func status(_ access: AgentAccess, token: String?, origin: String? = nil) async throws -> Int {
        var request = URLRequest(url: try url(access))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let origin { request.setValue(origin, forHTTPHeaderField: "Origin") }
        request.httpBody = Data(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#.utf8)
        let (_, response) = try await URLSession.shared.data(for: request)
        return try #require(response as? HTTPURLResponse).statusCode
    }
}
#endif
