import SwiftUI
import CoreLocation

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettingsView()
                .tabItem {
                    Label("General", systemImage: "gear")
                }

            LocationSettingsView()
                .tabItem {
                    Label("Location", systemImage: "location")
                }

            RadioSettingsView()
                .tabItem {
                    Label("Radio", systemImage: "radio")
                }

            RotatorSettingsView()
                .tabItem {
                    Label("Rotator", systemImage: "arrow.up.and.down.and.arrow.left.and.right")
                }

            SDRSettingsView()
                .tabItem {
                    Label("SDR", systemImage: "waveform")
                }

            RecordingSettingsView()
                .tabItem {
                    Label("Recording", systemImage: "recordingtape")
                }

            AlertSettingsView()
                .tabItem {
                    Label("Alerts", systemImage: "bell")
                }
        }
        .frame(width: 550, height: 400)
    }
}

struct GeneralSettingsView: View {
    @AppStorage("autoUpdateTLE") private var autoUpdateTLE = true
    @AppStorage("tleUpdateInterval") private var tleUpdateInterval = 24
    @AppStorage("offlineMode") private var offlineMode = false
    @AppStorage("defaultMinElevation") private var defaultMinElevation = 10.0

    var body: some View {
        Form {
            Section("TLE Updates") {
                Toggle("Auto-update TLE data", isOn: $autoUpdateTLE)

                Picker("Update interval", selection: $tleUpdateInterval) {
                    Text("Every 6 hours").tag(6)
                    Text("Every 12 hours").tag(12)
                    Text("Every 24 hours").tag(24)
                    Text("Every 48 hours").tag(48)
                }
                .disabled(!autoUpdateTLE)

                Toggle("Offline mode", isOn: $offlineMode)

                Button("Update TLE Now") {
                    // Trigger TLE update
                }
            }

            Section("Pass Predictions") {
                HStack {
                    Text("Default minimum elevation")
                    Slider(value: $defaultMinElevation, in: 0...45, step: 5)
                    Text("\(Int(defaultMinElevation))°")
                        .monospacedDigit()
                        .frame(width: 30)
                }
            }
        }
        .formStyle(.grouped)
        .padding()
    }
}

struct LocationSettingsView: View {
    @EnvironmentObject var locationManager: LocationManager
    @AppStorage("locationSource") private var locationSource: LocationSource = .manual

    @State private var manualLatitude: String = ""
    @State private var manualLongitude: String = ""
    @State private var manualAltitude: String = ""
    @State private var stationName: String = ""

    var body: some View {
        Form {
            Section("Location Source") {
                Picker("Source", selection: $locationSource) {
                    Text("Manual Entry").tag(LocationSource.manual)
                    Text("System Location").tag(LocationSource.system)
                    Text("USB GPS").tag(LocationSource.gps)
                }
                .pickerStyle(.segmented)
            }

            Section("Ground Station") {
                TextField("Station Name", text: $stationName)
                    .textFieldStyle(.roundedBorder)

                if locationSource == .manual {
                    HStack {
                        TextField("Latitude", text: $manualLatitude)
                            .textFieldStyle(.roundedBorder)
                        Text("°")
                    }

                    HStack {
                        TextField("Longitude", text: $manualLongitude)
                            .textFieldStyle(.roundedBorder)
                        Text("°")
                    }

                    HStack {
                        TextField("Altitude", text: $manualAltitude)
                            .textFieldStyle(.roundedBorder)
                        Text("m")
                    }

                    Button("Save Location") {
                        saveManualLocation()
                    }
                } else {
                    if let location = locationManager.currentLocation {
                        LabeledContent("Latitude", value: String(format: "%.6f°", location.latitude))
                        LabeledContent("Longitude", value: String(format: "%.6f°", location.longitude))
                        LabeledContent("Altitude", value: String(format: "%.1f m", location.altitude))
                    } else {
                        Text("Location not available")
                            .foregroundColor(.secondary)
                    }

                    if locationSource == .system {
                        Button("Request Location Permission") {
                            locationManager.requestLocationPermission()
                        }
                    }
                }
            }

            if locationSource == .gps {
                Section("GPS Device") {
                    Picker("Device", selection: .constant("")) {
                        Text("No GPS devices found").tag("")
                    }
                    .disabled(true)

                    Button("Scan for GPS Devices") {
                        // Scan for USB GPS
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding()
        .onAppear {
            loadCurrentLocation()
        }
    }

    private func loadCurrentLocation() {
        if let location = locationManager.currentLocation {
            manualLatitude = String(format: "%.6f", location.latitude)
            manualLongitude = String(format: "%.6f", location.longitude)
            manualAltitude = String(format: "%.1f", location.altitude)
            stationName = location.name
        }
    }

    private func saveManualLocation() {
        guard let lat = Double(manualLatitude),
              let lon = Double(manualLongitude),
              let alt = Double(manualAltitude) else { return }

        locationManager.setManualLocation(
            latitude: lat,
            longitude: lon,
            altitude: alt,
            name: stationName
        )
    }
}

struct RadioSettingsView: View {
    @EnvironmentObject var catController: CATController

    @State private var selectedProtocol: CATProtocol = .hamlib
    @State private var host: String = "localhost"
    @State private var port: String = "4532"
    @State private var serialPort: String = ""
    @State private var baudRate: Int = 9600

    var body: some View {
        Form {
            Section("Connection") {
                Picker("Protocol", selection: $selectedProtocol) {
                    ForEach(CATProtocol.allCases) { proto in
                        Text(proto.rawValue).tag(proto)
                    }
                }

                if selectedProtocol == .hamlib {
                    TextField("Host", text: $host)
                        .textFieldStyle(.roundedBorder)

                    TextField("Port", text: $port)
                        .textFieldStyle(.roundedBorder)
                } else {
                    Picker("Serial Port", selection: $serialPort) {
                        Text("Select port...").tag("")
                        // Would be populated with available ports
                    }

                    Picker("Baud Rate", selection: $baudRate) {
                        Text("4800").tag(4800)
                        Text("9600").tag(9600)
                        Text("19200").tag(19200)
                        Text("38400").tag(38400)
                        Text("57600").tag(57600)
                        Text("115200").tag(115200)
                    }
                }

                HStack {
                    Button(catController.isConnected ? "Disconnect" : "Connect") {
                        if catController.isConnected {
                            catController.disconnect()
                        } else {
                            connect()
                        }
                    }
                    .buttonStyle(.bordered)

                    Circle()
                        .fill(catController.isConnected ? Color.green : Color.red)
                        .frame(width: 10, height: 10)

                    Text(catController.isConnected ? "Connected" : "Disconnected")
                        .foregroundColor(.secondary)
                }
            }

            Section("Doppler Correction") {
                Toggle("Enable Doppler correction", isOn: .constant(true))
                Toggle("Correct uplink frequency", isOn: .constant(true))
                Toggle("Correct downlink frequency", isOn: .constant(true))
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    private func connect() {
        if selectedProtocol == .hamlib {
            catController.connect(host: host, port: Int(port) ?? 4532)
        } else {
            catController.connect(serialPort: serialPort, baudRate: baudRate, protocol: selectedProtocol)
        }
    }
}

struct RotatorSettingsView: View {
    @EnvironmentObject var rotatorController: RotatorController

    @State private var selectedProtocol: RotatorProtocol = .rotctld
    @State private var host: String = "localhost"
    @State private var port: String = "4533"
    @State private var serialPort: String = ""
    @State private var baudRate: Int = 9600

    var body: some View {
        Form {
            Section("Connection") {
                Picker("Protocol", selection: $selectedProtocol) {
                    ForEach(RotatorProtocol.allCases) { proto in
                        Text(proto.rawValue).tag(proto)
                    }
                }

                if selectedProtocol == .rotctld {
                    TextField("Host", text: $host)
                        .textFieldStyle(.roundedBorder)

                    TextField("Port", text: $port)
                        .textFieldStyle(.roundedBorder)
                } else {
                    Picker("Serial Port", selection: $serialPort) {
                        Text("Select port...").tag("")
                    }

                    Picker("Baud Rate", selection: $baudRate) {
                        Text("4800").tag(4800)
                        Text("9600").tag(9600)
                        Text("19200").tag(19200)
                    }
                }

                HStack {
                    Button(rotatorController.isConnected ? "Disconnect" : "Connect") {
                        if rotatorController.isConnected {
                            rotatorController.disconnect()
                        } else {
                            connect()
                        }
                    }
                    .buttonStyle(.bordered)

                    Circle()
                        .fill(rotatorController.isConnected ? Color.green : Color.red)
                        .frame(width: 10, height: 10)

                    Text(rotatorController.isConnected ? "Connected" : "Disconnected")
                        .foregroundColor(.secondary)
                }
            }

            Section("Limits") {
                HStack {
                    Text("Azimuth range")
                    Spacer()
                    Text("0° - 360°")
                        .foregroundColor(.secondary)
                }

                HStack {
                    Text("Elevation range")
                    Spacer()
                    Text("0° - 90°")
                        .foregroundColor(.secondary)
                }
            }

            Section("Parking Position") {
                HStack {
                    Text("Park Azimuth")
                    Spacer()
                    TextField("", value: .constant(180.0), format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 80)
                    Text("°")
                }

                HStack {
                    Text("Park Elevation")
                    Spacer()
                    TextField("", value: .constant(0.0), format: .number)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 80)
                    Text("°")
                }
            }
        }
        .formStyle(.grouped)
        .padding()
    }

    private func connect() {
        if selectedProtocol == .rotctld {
            rotatorController.connect(host: host, port: Int(port) ?? 4533)
        } else {
            rotatorController.connect(serialPort: serialPort, baudRate: baudRate, protocol: selectedProtocol)
        }
    }
}

struct SDRSettingsView: View {
    @State private var selectedSDR: SDRType = .rtlsdr
    @State private var rtlDeviceIndex: Int = 0
    @State private var plutoURI: String = "ip:192.168.2.1"
    @State private var sampleRate: Int = 2400000
    @State private var rfGain: Double = 30.0

    var body: some View {
        Form {
            Section("SDR Device") {
                Picker("Type", selection: $selectedSDR) {
                    ForEach(SDRType.allCases) { sdr in
                        Text(sdr.rawValue).tag(sdr)
                    }
                }

                if selectedSDR == .rtlsdr {
                    Stepper("Device Index: \(rtlDeviceIndex)", value: $rtlDeviceIndex, in: 0...7)

                    Button("Detect RTL-SDR Devices") {
                        // Scan for devices
                    }
                } else if selectedSDR == .plutosdr {
                    TextField("PlutoSDR URI", text: $plutoURI)
                        .textFieldStyle(.roundedBorder)
                }
            }

            Section("Settings") {
                Picker("Sample Rate", selection: $sampleRate) {
                    Text("1.024 MHz").tag(1024000)
                    Text("2.048 MHz").tag(2048000)
                    Text("2.4 MHz").tag(2400000)
                    Text("3.2 MHz").tag(3200000)
                }

                HStack {
                    Text("RF Gain")
                    Slider(value: $rfGain, in: 0...50, step: 1)
                    Text("\(Int(rfGain)) dB")
                        .monospacedDigit()
                        .frame(width: 50)
                }
            }
        }
        .formStyle(.grouped)
        .padding()
    }
}

struct RecordingSettingsView: View {
    @EnvironmentObject var appState: AppState

    @State private var recordingPath: String = ""
    @State private var recordingFormat: RecordingFormat = .wav
    @State private var iqFormat: IQFormat = .cf32
    @State private var autoNaming: Bool = true
    @State private var namingPattern: String = "{satellite}_{date}_{time}"

    var body: some View {
        Form {
            Section("Storage") {
                HStack {
                    TextField("Recording Path", text: $recordingPath)
                        .textFieldStyle(.roundedBorder)

                    Button("Browse...") {
                        selectFolder()
                    }
                }
            }

            Section("Audio Recording") {
                Picker("Format", selection: $recordingFormat) {
                    ForEach(RecordingFormat.allCases) { format in
                        Text(format.rawValue).tag(format)
                    }
                }
            }

            Section("IQ Recording") {
                Picker("Format", selection: $iqFormat) {
                    ForEach(IQFormat.allCases) { format in
                        Text(format.rawValue).tag(format)
                    }
                }
            }

            Section("File Naming") {
                Toggle("Auto-naming", isOn: $autoNaming)

                if autoNaming {
                    TextField("Pattern", text: $namingPattern)
                        .textFieldStyle(.roundedBorder)

                    Text("Available tokens: {satellite}, {norad}, {date}, {time}, {frequency}, {mode}")
                        .font(.caption)
                        .foregroundColor(.secondary)

                    Text("Preview: ISS_2024-01-15_143022.wav")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .padding()
        .onAppear {
            recordingPath = appState.recordingPath
            recordingFormat = appState.recordingFormat
            iqFormat = appState.iqFormat
            autoNaming = appState.autoNaming
        }
        .onChange(of: recordingPath) { _, newValue in
            DispatchQueue.main.async { appState.recordingPath = newValue }
        }
        .onChange(of: recordingFormat) { _, newValue in
            DispatchQueue.main.async { appState.recordingFormat = newValue }
        }
        .onChange(of: iqFormat) { _, newValue in
            DispatchQueue.main.async { appState.iqFormat = newValue }
        }
        .onChange(of: autoNaming) { _, newValue in
            DispatchQueue.main.async { appState.autoNaming = newValue }
        }
    }

    private func selectFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false

        if panel.runModal() == .OK {
            recordingPath = panel.url?.path ?? recordingPath
        }
    }
}

struct AlertSettingsView: View {
    @EnvironmentObject var voiceAlertManager: VoiceAlertManager

    @State private var enableVoiceAlerts = true
    @State private var selectedVoice: String = "com.apple.voice.compact.en-US.Samantha"
    @State private var speakingRate: Double = 0.5
    @State private var alertOnAOS = true
    @State private var alertOnLOS = true
    @State private var alertBeforeAOS = true
    @State private var aosWarningMinutes = 5

    var body: some View {
        Form {
            Section("Voice Alerts") {
                Toggle("Enable voice alerts", isOn: $enableVoiceAlerts)

                Picker("Voice", selection: $selectedVoice) {
                    Text("Samantha").tag("com.apple.voice.compact.en-US.Samantha")
                    Text("Alex").tag("com.apple.voice.premium.en-US.Alex")
                    Text("Daniel").tag("com.apple.voice.compact.en-GB.Daniel")
                }
                .disabled(!enableVoiceAlerts)

                HStack {
                    Text("Speaking rate")
                    Slider(value: $speakingRate, in: 0.1...1.0)
                    Text("\(Int(speakingRate * 100))%")
                        .frame(width: 40)
                }
                .disabled(!enableVoiceAlerts)

                Button("Test Voice") {
                    voiceAlertManager.speak("Testing voice alerts for OrbitStation")
                }
                .disabled(!enableVoiceAlerts)
            }

            Section("Alert Events") {
                Toggle("Alert on satellite rise (AOS)", isOn: $alertOnAOS)
                Toggle("Alert on satellite set (LOS)", isOn: $alertOnLOS)

                Toggle("Alert before AOS", isOn: $alertBeforeAOS)

                if alertBeforeAOS {
                    Stepper("\(aosWarningMinutes) minutes before", value: $aosWarningMinutes, in: 1...30)
                }
            }
        }
        .formStyle(.grouped)
        .padding()
        .onChange(of: enableVoiceAlerts) { _, newValue in
            DispatchQueue.main.async { voiceAlertManager.isEnabled = newValue }
        }
        .onChange(of: selectedVoice) { _, newValue in
            DispatchQueue.main.async { voiceAlertManager.voiceIdentifier = newValue }
        }
        .onChange(of: speakingRate) { _, newValue in
            DispatchQueue.main.async { voiceAlertManager.speakingRate = Float(newValue) }
        }
    }
}

enum LocationSource: String, CaseIterable {
    case manual = "manual"
    case system = "system"
    case gps = "gps"
}

enum SDRType: String, CaseIterable, Identifiable {
    case rtlsdr = "RTL-SDR"
    case plutosdr = "PlutoSDR"
    case hackrf = "HackRF"
    case network = "Network SDR"

    var id: String { rawValue }
}

#Preview {
    SettingsView()
        .environmentObject(AppState())
        .environmentObject(LocationManager())
        .environmentObject(RotatorController())
        .environmentObject(CATController())
        .environmentObject(VoiceAlertManager())
}
