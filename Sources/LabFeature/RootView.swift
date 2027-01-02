import Matter
public import SwiftUI

/// The whole app.
public struct RootView: View {
    @Environment(\.scenePhase) private var phase
    @State private var lab: Lab
    @State private var selection: NodeID?
    @State private var isAdding = false
    @State private var isShowingLog = false
    #if os(macOS)
    @State private var agents: AgentAccess
    @State private var isShowingAgents = false

    public init() {
        let lab = Lab.live()
        _lab = State(initialValue: lab)
        _agents = State(initialValue: AgentAccess(lab: lab, storage: .live()))
    }
    #else
    public init() { _lab = State(initialValue: Lab.live()) }
    #endif

    public var body: some View {
        NavigationSplitView {
            List(lab.devices, selection: $selection) { device in
                DeviceRow(device: device).tag(device.id)
            }
            .overlay { if lab.devices.isEmpty { empty } }
            .navigationTitle("Matter Lab")
            .toolbar {
                ToolbarItem {
                    Button("Log", systemImage: "list.bullet.rectangle") { isShowingLog = true }
                }
                #if os(macOS)
                ToolbarItem {
                    Button("AI agents", systemImage: "sparkles") { isShowingAgents = true }
                }
                #endif
                ToolbarItem(placement: .primaryAction) {
                    Button("Add a device", systemImage: "plus") { isAdding = true }
                }
            }
            #if os(macOS)
            .navigationSplitViewColumnWidth(min: 220, ideal: 260)
            #endif
        } detail: {
            if let device = lab.devices.first(where: { $0.id == selection }) {
                NavigationStack { DeviceView(lab: lab, device: device) }.id(device.id)
            } else {
                ContentUnavailableView("Choose a device", systemImage: "lightbulb")
            }
        }
        .sheet(isPresented: $isAdding) { AddDeviceView(lab: lab) }
        .sheet(isPresented: $isShowingLog) { LogView(log: lab.log) }
        #if os(macOS)
        .sheet(isPresented: $isShowingAgents) { AgentAccessView(agents: agents) }
        .task { await agents.startIfWanted() }
        #endif
        // A phone would stay on the page of a device that is gone.
        .onChange(of: lab.devices.map(\.id)) { _, ids in
            if let selection, !ids.contains(selection) { self.selection = nil }
        }
        .task(id: isOnScreen) { if isOnScreen { await lab.start() } else { await lab.stop() } }
    }

    /// A phone closes the sockets of an app in the background, and a Mac doesn't.
    private var isOnScreen: Bool {
        #if os(iOS)
        phase != .background
        #else
        true
        #endif
    }

    @ViewBuilder private var empty: some View {
        if case .failed(let reason) = lab.state {
            ContentUnavailableView(
                "The lab can't start", systemImage: "exclamationmark.triangle", description: Text(reason))
        } else {
            ContentUnavailableView {
                Label("No devices yet", systemImage: "lightbulb")
            } description: {
                Text("Add a Matter device that is already on your network, with the code its present app shows.")
            } actions: {
                Button("Add a device") { isAdding = true }.buttonStyle(.borderedProminent)
            }
        }
    }
}

struct DeviceRow: View {
    var device: DeviceModel

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(device.record.name)
                Text(types).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            PresenceBadge(presence: device.presence)
        }
        .accessibilityElement(children: .combine)
    }

    private var types: String {
        let names = device.endpoints.filter { $0.id != 0 }.flatMap(\.deviceTypes).map(\.id.title)
        return names.isEmpty ? "—" : names.formatted(.list(type: .and, width: .narrow))
    }
}

struct PresenceBadge: View {
    var presence: DeviceModel.Presence

    var body: some View {
        switch presence {
        case .connecting: ProgressView().controlSize(.small).accessibilityLabel("Connecting")
        case .online: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityLabel("Online")
        case .unreachable:
            Image(systemName: "wifi.slash").foregroundStyle(.red).accessibilityLabel("Doesn't answer")
        }
    }
}

struct LogView: View {
    var log: LabLog
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List(log.entries.reversed()) { entry in
                VStack(alignment: .leading) {
                    Label(entry.text, systemImage: symbol(entry.kind)).foregroundStyle(color(entry.kind))
                    Text(entry.date, format: .dateTime.hour().minute().second()).font(.caption).foregroundStyle(
                        .secondary)
                }
                .textSelection(.enabled)
            }
            .overlay {
                if log.entries.isEmpty { ContentUnavailableView("Nothing happened yet", systemImage: "moon.zzz") }
            }
            .navigationTitle("Log")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem { ShareLink(item: log.text).disabled(log.entries.isEmpty) }
                ToolbarItem { Button("Clear", systemImage: "trash") { log.clear() }.disabled(log.entries.isEmpty) }
            }
        }
        #if os(macOS)
        .frame(width: 560, height: 480)
        #endif
    }

    private func symbol(_ kind: LabLog.Kind) -> String {
        switch kind {
        case .note: "info.circle"
        case .success: "checkmark.circle"
        case .failure: "xmark.octagon"
        }
    }

    private func color(_ kind: LabLog.Kind) -> Color { kind == .failure ? .red : .primary }
}
