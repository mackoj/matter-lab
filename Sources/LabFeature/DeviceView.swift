import CoreImage.CIFilterBuiltins
import Matter
import SwiftUI

/// What a device does, and everything it says.
struct DeviceView: View {
    var lab: Lab
    @Bindable var device: DeviceModel
    @Environment(\.dismiss) private var dismiss
    @State private var shared: SharedCode?
    @State private var problem: String?
    @State private var isRemoving = false

    struct SharedCode: Identifiable {
        var id: String { payload.manualCode }
        var payload: SetupPayload
    }

    var body: some View {
        Form {
            if device.presence == .unreachable {
                Label("This device doesn't answer. What follows is the last it said.", systemImage: "wifi.slash")
                    .foregroundStyle(.red)
            }
            ForEach(device.endpoints.filter { $0.id != 0 }) { endpoint in
                Section(title(endpoint)) {
                    Controls(lab: lab, device: device, endpoint: endpoint.id).disabled(device.presence != .online)
                    ClusterLinks(device: device, endpoint: endpoint)
                }
            }
            if let root = device.endpoints.first {
                Section("The device itself") {
                    LabeledContent("Maker", value: device.value(of: BasicInformation.vendorName, endpoint: 0) ?? "—")
                    LabeledContent("Product", value: device.value(of: BasicInformation.productName, endpoint: 0) ?? "—")
                    LabeledContent(
                        "Software", value: device.value(of: BasicInformation.softwareVersionString, endpoint: 0) ?? "—")
                    LabeledContent("Node", value: device.id.description).textSelection(.enabled)
                    if let date = device.changedAt { LabeledContent("Last news") { Text(date, style: .time) } }
                    ClusterLinks(device: device, endpoint: root)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(Binding(get: { device.record.name }, set: { lab.rename(device, to: $0) }))
        .toolbar {
            Menu("Actions", systemImage: "ellipsis.circle") {
                Button("Share with another app", systemImage: "qrcode") {
                    attempt { shared = SharedCode(payload: try await lab.share(device)) }
                }
                ShareLink("Export what it says", item: device.report)
                Divider()
                Button("Remove", systemImage: "trash", role: .destructive) { isRemoving = true }
            }
        }
        .sheet(item: $shared) { SharedCodeView(payload: $0.payload) }
        .confirmationDialog("Remove \(device.record.name)?", isPresented: $isRemoving) {
            Button("Remove", role: .destructive) { attempt { try await lab.remove(device) } }
            Button("Only forget it here", role: .destructive) { attempt { try lab.forget(device) } }
        } message: {
            Text("A device that is forgotten without answering keeps this app as an owner until its factory reset.")
        }
        .alert("It didn't work", isPresented: .constant(problem != nil), presenting: problem) { _ in
            Button("OK") { problem = nil }
        } message: {
            Text($0)
        }
    }

    private func title(_ endpoint: DeviceModel.Endpoint) -> String {
        let names = endpoint.deviceTypes.map(Names.matter.deviceType).formatted(.list(type: .and, width: .narrow))
        return "\(endpoint.id.rawValue) · \(names)"
    }

    private func attempt(_ work: @escaping () async throws -> Void) {
        Task { do { try await work() } catch { problem = explain(error) } }
    }
}

/// The controls and readings that the app knows, for one endpoint.
private struct Controls: View {
    var lab: Lab
    var device: DeviceModel
    var endpoint: EndpointID

    var body: some View {
        if let isOn = device.value(of: OnOff.onOff, endpoint: endpoint) {
            Toggle(
                "On",
                isOn: Binding(
                    get: { isOn },
                    set: { isOn in
                        if isOn { send(OnOff.On()) } else { send(OnOff.Off()) }
                    })
            )
            .accessibilityIdentifier("on-\(endpoint.rawValue)")
        }
        if let level = device.value(of: LevelControl.currentLevel, endpoint: endpoint) ?? nil {
            SendingSlider(title: "Brightness", value: Double(level), range: 1...254) {
                send(LevelControl.MoveToLevelWithOnOff(level: UInt8($0), transitionTime: .seconds(0.5)))
            }
        }
        if let mireds = device.value(of: ColorControl.colorTemperatureMireds, endpoint: endpoint), mireds > 0 {
            let lower = device.value(of: ColorControl.colorTempPhysicalMinMireds, endpoint: endpoint) ?? 0
            let upper = device.value(of: ColorControl.colorTempPhysicalMaxMireds, endpoint: endpoint) ?? 0
            // Some bulbs say nothing useful here.
            let range = lower > 0 && lower < upper ? Double(lower)...Double(upper) : 153...500
            SendingSlider(title: "Warmth", value: Double(mireds), range: range) {
                send(ColorControl.MoveToColorTemperature(mireds: UInt16($0), transitionTime: .seconds(0.5)))
            }
        }
        if let hue = device.value(of: ColorControl.currentHue, endpoint: endpoint),
            let saturation = device.value(of: ColorControl.currentSaturation, endpoint: endpoint)
        {
            SendingSlider(title: "Hue", value: Double(hue), range: 0...254) {
                send(
                    ColorControl.MoveToHueAndSaturation(
                        hue: UInt8($0), saturation: saturation, transitionTime: .seconds(0.5)))
            }
            SendingSlider(title: "Saturation", value: Double(saturation), range: 0...254) {
                send(
                    ColorControl.MoveToHueAndSaturation(hue: hue, saturation: UInt8($0), transitionTime: .seconds(0.5)))
            }
        }
        if let value = device.value(of: TemperatureMeasurement.measuredValue, endpoint: endpoint) ?? nil {
            LabeledContent("Temperature") {
                Text(
                    Measurement(value: value.celsius, unit: UnitTemperature.celsius),
                    format: .measurement(width: .abbreviated, numberFormatStyle: .number.precision(.fractionLength(1))))
            }
        }
        if let value = device.value(of: HumidityMeasurement.measuredValue, endpoint: endpoint) ?? nil {
            LabeledContent("Humidity", value: value.percent / 100, format: .percent.precision(.fractionLength(0)))
        }
        if let value = device.value(of: BooleanState.stateValue, endpoint: endpoint) {
            LabeledContent("State", value: value ? "True (a contact is closed)" : "False (a contact is open)")
        }
        if let value = device.value(of: OccupancySensing.occupancy, endpoint: endpoint) {
            LabeledContent("Presence", value: value & 1 == 1 ? "Someone is there" : "No one")
        }
        if device.has(Identify.id, endpoint: endpoint) {
            Button("Identify", systemImage: "light.beacon.max") { send(Identify.Identify(time: .seconds(5))) }
        }
    }

    private func send(_ command: some ClusterCommand) {
        Task { await lab.send(command, to: device, endpoint: endpoint) }
    }
}

/// A slider that sends its value when released, and follows the device otherwise.
private struct SendingSlider: View {
    var title: String
    var value: Double
    var range: ClosedRange<Double>
    var send: (Double) -> Void
    @State private var dragged: Double?

    var body: some View {
        LabeledContent(title) {
            Slider(
                value: Binding(
                    get: { min(max(dragged ?? value, range.lowerBound), range.upperBound) }, set: { dragged = $0 }),
                in: range
            ) {
                Text(title)
            } onEditingChanged: { isEditing in
                guard !isEditing, let dragged else { return }
                send(dragged.rounded())
                self.dragged = nil
            }
            .labelsHidden()
            .accessibilityIdentifier(title)
        }
    }
}

private struct ClusterLinks: View {
    var device: DeviceModel
    var endpoint: DeviceModel.Endpoint

    var body: some View {
        DisclosureGroup("\(endpoint.clusters.count) clusters") {
            ForEach(endpoint.clusters, id: \.self) { cluster in
                NavigationLink(Names.matter.cluster(cluster)) {
                    ClusterView(device: device, endpoint: endpoint.id, cluster: cluster)
                }
            }
        }
    }
}

/// Every attribute of a cluster, as the device sends it.
private struct ClusterView: View {
    var device: DeviceModel
    var endpoint: EndpointID
    var cluster: ClusterID

    var body: some View {
        List(device.attributes(of: cluster, endpoint: endpoint), id: \.self) { path in
            VStack(alignment: .leading) {
                Text(path.attribute.map { Names.matter.attribute($0, of: cluster) } ?? "—")
                Group {
                    if let value = device.values[path] {
                        Text(value.text).foregroundStyle(.secondary)
                    } else if let failure = device.failures[path] {
                        Text(failure.description).foregroundStyle(.red)
                    }
                }
                .font(.callout.monospaced())
                .textSelection(.enabled)
            }
        }
        .navigationTitle(Names.matter.cluster(cluster))
    }
}

private struct SharedCodeView: View {
    var payload: SetupPayload
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if let image = payload.qrCode.flatMap(Self.image) {
                    Image(decorative: image, scale: 1).interpolation(.none).resizable().scaledToFit()
                        .frame(maxWidth: 240).accessibilityLabel("QR code")
                }
                Text(payload.manualCode).font(.title2.monospaced()).textSelection(.enabled)
                Text("Use this code in the other app within 3 minutes.").foregroundStyle(.secondary)
            }
            .padding()
            .navigationTitle("Share")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        #if os(macOS)
        .frame(width: 360, height: 420)
        #endif
    }

    private static func image(_ text: String) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        return filter.outputImage.flatMap { CIContext().createCGImage($0, from: $0.extent) }
    }
}
