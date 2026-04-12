import SwiftUI

struct RadioControlView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var catController: CATController
    @EnvironmentObject var frequencyDatabase: FrequencyDatabase
    @EnvironmentObject var satelliteDatabase: SatelliteDatabase

    @State private var manualFrequency: String = "145.800"
    @State private var selectedMode: RadioMode = .fm
    @State private var showConnectionSheet = false

    var activeSatellite: Satellite? {
        appState.activeSatellite
    }

    var satelliteFrequencies: [SatelliteFrequency] {
        guard let sat = activeSatellite else { return [] }
        return frequencyDatabase.frequencies(for: sat.noradId)
    }

    var body: some View {
        HSplitView {
            // Main radio control
            VStack(spacing: 20) {
                // Connection status
                GroupBox {
                    HStack {
                        Circle()
                            .fill(catController.isConnected ? Color.green : Color.red)
                            .frame(width: 12, height: 12)

                        Text(catController.isConnected ? "Connected" : "Disconnected")
                            .font(.headline)

                        Spacer()

                        if catController.isConnected {
                            Button("Disconnect") {
                                catController.disconnect()
                            }
                            .buttonStyle(.bordered)
                        } else {
                            Button("Connect...") {
                                showConnectionSheet = true
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                }
                .sheet(isPresented: $showConnectionSheet) {
                    CATConnectionSheet(catController: catController)
                }

                // Frequency display
                GroupBox("Frequency") {
                    VStack(spacing: 16) {
                        // Main frequency display
                        HStack {
                            Text(catController.formattedFrequency)
                                .font(.system(size: 48, weight: .bold, design: .monospaced))
                                .foregroundColor(catController.isConnected ? .primary : .secondary)

                            Text("MHz")
                                .font(.title2)
                                .foregroundColor(.secondary)
                        }

                        // Doppler corrected frequency
                        if let sat = activeSatellite, let doppler = sat.dopplerShift {
                            HStack {
                                Text("Doppler Corrected:")
                                    .foregroundColor(.secondary)
                                Text(String(format: "%.6f MHz", (catController.currentFrequency + doppler) / 1_000_000))
                                    .font(.headline.monospacedDigit())
                                Text(String(format: "(%+.0f Hz)", doppler))
                                    .foregroundColor(doppler > 0 ? .blue : .red)
                            }
                        }

                        Divider()

                        // Manual frequency entry
                        HStack {
                            TextField("Frequency (MHz)", text: $manualFrequency)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 150)

                            Picker("Mode", selection: $selectedMode) {
                                ForEach(RadioMode.allCases) { mode in
                                    Text(mode.rawValue).tag(mode)
                                }
                            }
                            .frame(width: 100)

                            Button("Set") {
                                setFrequency()
                            }
                            .buttonStyle(.bordered)
                            .disabled(!catController.isConnected)
                        }
                    }
                    .padding(.vertical, 8)
                }

                // Mode selector
                GroupBox("Mode") {
                    HStack(spacing: 8) {
                        ForEach(RadioMode.allCases) { mode in
                            Button(mode.rawValue) {
                                catController.setMode(mode)
                            }
                            .buttonStyle(.bordered)
                            .tint(catController.currentMode == mode ? .blue : .gray)
                            .disabled(!catController.isConnected)
                        }
                    }
                    .padding(.vertical, 8)
                }

                // Doppler control
                GroupBox("Doppler Tracking") {
                    VStack(spacing: 12) {
                        Toggle("Enable Doppler correction", isOn: $catController.dopplerEnabled)

                        if catController.dopplerEnabled {
                            HStack {
                                Toggle("Uplink", isOn: $catController.correctUplink)
                                Toggle("Downlink", isOn: $catController.correctDownlink)
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }

                Spacer()
            }
            .padding()
            .frame(minWidth: 400)

            // Satellite frequencies panel
            VStack(spacing: 0) {
                HStack {
                    Text("Satellite Frequencies")
                        .font(.headline)
                    Spacer()
                    if let sat = activeSatellite {
                        Text(sat.name)
                            .foregroundColor(.secondary)
                    }
                }
                .padding()

                Divider()

                if satelliteFrequencies.isEmpty {
                    VStack {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.largeTitle)
                            .foregroundColor(.secondary)
                        Text("No frequencies available")
                            .foregroundColor(.secondary)
                        if activeSatellite == nil {
                            Text("Select a satellite to view frequencies")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(satelliteFrequencies) { freq in
                        FrequencyRow(frequency: freq) {
                            catController.setFrequency(freq.frequency)
                            catController.setMode(freq.mode)
                        }
                    }
                    .listStyle(.inset)
                }
            }
            .frame(minWidth: 300)
        }
    }

    private func setFrequency() {
        guard let freq = Double(manualFrequency) else { return }
        catController.setFrequency(freq * 1_000_000)
        catController.setMode(selectedMode)
    }
}

struct FrequencyRow: View {
    let frequency: SatelliteFrequency
    let onSelect: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(frequency.description)
                    .font(.headline)

                HStack {
                    Text(formatFrequency(frequency.frequency))
                        .font(.body.monospacedDigit())

                    Text(frequency.mode.rawValue)
                        .font(.caption)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.blue.opacity(0.2))
                        .cornerRadius(4)

                    if frequency.isUplink {
                        Text("↑")
                            .foregroundColor(.orange)
                    } else {
                        Text("↓")
                            .foregroundColor(.green)
                    }
                }
            }

            Spacer()

            Button("Tune") {
                onSelect()
            }
            .buttonStyle(.bordered)
        }
        .padding(.vertical, 4)
    }

    private func formatFrequency(_ freq: Double) -> String {
        if freq >= 1_000_000_000 {
            return String(format: "%.6f GHz", freq / 1_000_000_000)
        } else {
            return String(format: "%.6f MHz", freq / 1_000_000)
        }
    }
}

enum RadioMode: String, CaseIterable, Identifiable, Codable {
    case am = "AM"
    case fm = "FM"
    case usb = "USB"
    case lsb = "LSB"
    case cw = "CW"
    case fmn = "FM-N"
    case data = "DATA"

    var id: String { rawValue }
}

struct CATConnectionSheet: View {
    @ObservedObject var catController: CATController
    @Environment(\.dismiss) var dismiss

    @State private var connectionType: ConnectionType = .network
    @State private var host: String = "127.0.0.1"
    @State private var port: String = "4532"
    @State private var serialPort: String = ""
    @State private var baudRate: Int = 9600
    @State private var catProtocol: CATProtocol = .hamlib
    @State private var availablePorts: [String] = []
    @State private var selectedCIVAddress: UInt8 = 0x00

    enum ConnectionType: String, CaseIterable, Identifiable {
        case network = "Network (rigctld)"
        case serial = "Serial Port"

        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Connect to Radio")
                    .font(.headline)
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
            }
            .padding()

            Divider()

            VStack(alignment: .leading, spacing: 16) {
                // Connection type picker
                Picker("Connection Type", selection: $connectionType) {
                    ForEach(ConnectionType.allCases) { type in
                        Text(type.rawValue).tag(type)
                    }
                }
                .pickerStyle(.segmented)

                if connectionType == .network {
                    networkConnectionView
                } else {
                    serialConnectionView
                }

                if let error = catController.errorMessage {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.orange)
                        Text(error)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                Spacer()

                // Help text
                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Connection Help")
                            .font(.headline)

                        if connectionType == .network {
                            Text("• Run rigctld (from Hamlib) to control your radio over network")
                                .font(.caption)
                            Text("• Example: rigctld -m 3085 -r /dev/tty.usbserial -s 9600")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Text("• Default port is 4532")
                                .font(.caption)
                        } else {
                            Text("• Select your radio's USB/serial port")
                                .font(.caption)
                            Text("• Choose the correct protocol for your radio")
                                .font(.caption)
                            Text("• CI-V is for Icom radios, CAT is for Yaesu")
                                .font(.caption)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                HStack {
                    Spacer()
                    Button("Connect") {
                        connect()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(connectionType == .serial && serialPort.isEmpty)
                }
            }
            .padding()
        }
        .frame(width: 500, height: 450)
        .onAppear {
            scanSerialPorts()
        }
    }

    private var networkConnectionView: some View {
        GroupBox("Network Settings") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Host:")
                        .frame(width: 80, alignment: .trailing)
                    TextField("127.0.0.1", text: $host)
                        .textFieldStyle(.roundedBorder)
                }

                HStack {
                    Text("Port:")
                        .frame(width: 80, alignment: .trailing)
                    TextField("4532", text: $port)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 100)
                }
            }
            .padding(.vertical, 8)
        }
    }

    private var serialConnectionView: some View {
        VStack(spacing: 12) {
            GroupBox("Serial Port Settings") {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("Port:")
                            .frame(width: 80, alignment: .trailing)
                        Picker("", selection: $serialPort) {
                            Text("Select...").tag("")
                            ForEach(availablePorts, id: \.self) { port in
                                Text(port).tag(port)
                            }
                        }
                        .frame(width: 250)

                        Button {
                            scanSerialPorts()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(.bordered)
                    }

                    HStack {
                        Text("Baud Rate:")
                            .frame(width: 80, alignment: .trailing)
                        Picker("", selection: $baudRate) {
                            Text("4800").tag(4800)
                            Text("9600").tag(9600)
                            Text("19200").tag(19200)
                            Text("38400").tag(38400)
                            Text("57600").tag(57600)
                            Text("115200").tag(115200)
                        }
                        .frame(width: 120)
                    }

                    HStack {
                        Text("Protocol:")
                            .frame(width: 80, alignment: .trailing)
                        Picker("", selection: $catProtocol) {
                            ForEach(CATProtocol.allCases) { proto in
                                Text(proto.rawValue).tag(proto)
                            }
                        }
                        .frame(width: 200)
                    }
                }
                .padding(.vertical, 8)
            }

            if catProtocol == .civ {
                GroupBox("Icom CI-V Settings") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Radio Model:")
                                .frame(width: 80, alignment: .trailing)
                            Picker("", selection: $selectedCIVAddress) {
                                ForEach(CATController.commonCIVAddresses, id: \.address) { model in
                                    Text(model.name).tag(model.address)
                                }
                            }
                            .frame(width: 200)
                            .onChange(of: selectedCIVAddress) { _, newValue in
                                catController.setCIVAddress(newValue)
                            }
                        }

                        HStack {
                            Text("CI-V Address:")
                                .frame(width: 80, alignment: .trailing)
                            Text(String(format: "0x%02X", selectedCIVAddress))
                                .font(.body.monospaced())
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.vertical, 8)
                }
            }
        }
    }

    private func scanSerialPorts() {
        let fileManager = FileManager.default
        var ports: [String] = []

        // Look for serial ports in /dev
        if let devContents = try? fileManager.contentsOfDirectory(atPath: "/dev") {
            for item in devContents {
                if item.hasPrefix("tty.usb") || item.hasPrefix("cu.usb") ||
                   item.hasPrefix("tty.serial") || item.hasPrefix("cu.serial") ||
                   item.hasPrefix("tty.SLAB") || item.hasPrefix("cu.SLAB") ||
                   item.hasPrefix("tty.wchusbserial") || item.hasPrefix("cu.wchusbserial") {
                    ports.append("/dev/\(item)")
                }
            }
        }

        availablePorts = ports.sorted()
    }

    private func connect() {
        if connectionType == .network {
            guard let portNum = Int(port) else { return }
            catController.connect(host: host, port: portNum)
        } else {
            catController.connect(serialPort: serialPort, baudRate: baudRate, protocol: catProtocol)
        }

        // Dismiss after a short delay to allow connection
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            if catController.isConnected {
                dismiss()
            }
        }
    }
}

#Preview {
    RadioControlView()
        .environmentObject(AppState())
        .environmentObject(CATController())
        .environmentObject(FrequencyDatabase())
        .environmentObject(SatelliteDatabase())
}
