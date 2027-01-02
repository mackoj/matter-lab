#if os(macOS)
import AppKit
import Foundation
import Observation
import SwiftUI

/// Whether AI agents on this Mac may use the devices. Off until the user says so.
@MainActor @Observable
final class AgentAccess {
    enum State: Equatable {
        case off
        case on(port: Int)
        case failed(String)
    }

    static let port = 5590
    private static let wanted = "agentsAllowed"

    private(set) var state = State.off
    private(set) var token = ""
    private let lab: Lab
    private let storage: LabStorage
    private let defaults: UserDefaults
    private let wantedPort: Int
    private var running: Task<Void, Never>?

    init(lab: Lab, storage: LabStorage, defaults: UserDefaults = .standard, port: Int = AgentAccess.port) {
        self.lab = lab
        self.storage = storage
        self.defaults = defaults
        wantedPort = port
    }

    /// What Claude Code needs to know the lab.
    var claudeCommand: String? {
        guard case .on(let port) = state else { return nil }
        return """
            claude mcp add --transport http matter-lab http://127.0.0.1:\(port)/mcp \
            --header "Authorization: Bearer \(token)"
            """
    }

    /// Opens the door again if it was open when the app quit.
    func startIfWanted() async { if defaults.bool(forKey: Self.wanted) { await allow() } }

    func allow() async {
        guard running == nil else { return }
        do {
            token = try loadToken()
            let server = try await AgentServer(
                server: AgentTools(lab: lab).makeServer(), token: token, port: wantedPort)
            defaults.set(true, forKey: Self.wanted)
            state = .on(port: server.port)
            lab.log.add("AI agents on this Mac may use the devices.")
            running = Task { [weak self] in
                // Without this, a Mac slows an app down when its window is hidden.
                let activity = ProcessInfo.processInfo.beginActivity(
                    options: .userInitiatedAllowingIdleSystemSleep, reason: "AI agents may use the devices")
                defer { ProcessInfo.processInfo.endActivity(activity) }
                do { try await server.run() } catch {
                    if !Task.isCancelled { self?.fail(error) }
                }
            }
        } catch { fail(error) }
    }

    func forbid() async {
        defaults.set(false, forKey: Self.wanted)
        await close()
        lab.log.add("AI agents may not use the devices anymore.")
    }

    /// Locks out every agent that knew the token.
    func changeToken() async {
        await close()
        do { try storage.saveAgentToken(Self.makeToken()) } catch { return fail(error) }
        await allow()
    }

    private func close() async {
        running?.cancel()
        await running?.value
        running = nil
        state = .off
    }

    private func fail(_ error: any Error) {
        running = nil
        state = .failed(explain(error))
        lab.log.add("AI agents can't be let in. \(explain(error))", .failure)
    }

    private func loadToken() throws -> String {
        if let bytes = try storage.loadAgentToken() { return String(decoding: bytes, as: UTF8.self) }
        let new = Self.makeToken()
        try storage.saveAgentToken(new)
        return String(decoding: new, as: UTF8.self)
    }

    /// 256 random bits, in hexadecimal.
    private static func makeToken() -> [UInt8] {
        var random = SystemRandomNumberGenerator()
        return (0..<4).flatMap { _ in Array(String(format: "%016llx", random.next() as UInt64).utf8) }
    }
}

struct AgentAccessView: View {
    var agents: AgentAccess
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Form {
            Section {
                Toggle(
                    "Let AI agents on this Mac use the devices",
                    isOn: Binding(
                        get: { if case .on = agents.state { true } else { false } },
                        set: { isOn in Task { if isOn { await agents.allow() } else { await agents.forbid() } } }))
            } footer: {
                Text(
                    """
                    They can see every device, and use lights and plugs, while Matter Lab is open. They can't add, \
                    remove or share one. What they do is in the log.
                    """
                )
                .foregroundStyle(.secondary)
            }
            if case .failed(let reason) = agents.state {
                Label(reason, systemImage: "exclamationmark.triangle").foregroundStyle(.red)
            }
            if case .on(let port) = agents.state {
                Section {
                    LabeledContent("Address", value: "http://127.0.0.1:\(port)/mcp").textSelection(.enabled)
                    Button("Copy the command for Claude Code") { copy(agents.claudeCommand ?? "") }
                    Button("Copy the token") { copy(agents.token) }
                    Button("Change the token", role: .destructive) { Task { await agents.changeToken() } }
                } footer: {
                    Text("Whoever has the token can use the devices from this Mac. Changing it locks out every agent.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 400)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
#endif
