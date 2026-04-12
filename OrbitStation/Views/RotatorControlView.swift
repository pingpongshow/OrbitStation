import SwiftUI

struct RotatorControlView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var rotatorController: RotatorController

    @State private var manualAzimuth: Double = 0
    @State private var manualElevation: Double = 0
    @State private var isManualMode = false
    @State private var showConnectionSheet = false

    var body: some View {
        HSplitView {
            // Main rotator control
            VStack(spacing: 20) {
                // Connection status
                GroupBox {
                    HStack {
                        Circle()
                            .fill(rotatorController.isConnected ? Color.green : Color.red)
                            .frame(width: 12, height: 12)

                        Text(rotatorController.isConnected ? "Connected" : "Disconnected")
                            .font(.headline)

                        Spacer()

                        if rotatorController.isMoving {
                            ProgressView()
                                .scaleEffect(0.7)
                            Text("Moving...")
                                .foregroundColor(.secondary)
                        }

                        if rotatorController.isConnected {
                            Button("Disconnect") {
                                rotatorController.disconnect()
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
                    RotatorConnectionSheet(rotatorController: rotatorController)
                }

                // Position display
                GroupBox("Current Position") {
                    HStack(spacing: 40) {
                        VStack {
                            Text("Azimuth")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Text(String(format: "%.1f°", rotatorController.currentAzimuth))
                                .font(.system(size: 36, weight: .bold, design: .monospaced))
                        }

                        VStack {
                            Text("Elevation")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Text(String(format: "%.1f°", rotatorController.currentElevation))
                                .font(.system(size: 36, weight: .bold, design: .monospaced))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                }

                // Target position (when tracking)
                if let satellite = appState.activeSatellite, let position = satellite.currentPosition {
                    GroupBox("Target Position (\(satellite.name))") {
                        HStack(spacing: 40) {
                            VStack {
                                Text("Azimuth")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Text(String(format: "%.1f°", position.azimuth))
                                    .font(.system(size: 24, weight: .semibold, design: .monospaced))
                                    .foregroundColor(.blue)
                            }

                            VStack {
                                Text("Elevation")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Text(String(format: "%.1f°", position.elevation))
                                    .font(.system(size: 24, weight: .semibold, design: .monospaced))
                                    .foregroundColor(.blue)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                    }
                }

                // Mode toggle
                GroupBox("Control Mode") {
                    HStack {
                        Button("Auto Track") {
                            isManualMode = false
                            if appState.activeSatellite != nil {
                                rotatorController.startTracking()
                            }
                        }
                        .buttonStyle(.bordered)
                        .tint(!isManualMode ? .blue : .gray)
                        .disabled(!rotatorController.isConnected || appState.activeSatellite == nil)

                        Button("Manual") {
                            isManualMode = true
                            rotatorController.stopTracking()
                        }
                        .buttonStyle(.bordered)
                        .tint(isManualMode ? .blue : .gray)
                        .disabled(!rotatorController.isConnected)

                        Spacer()

                        Button("Stop") {
                            rotatorController.stop()
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                        .disabled(!rotatorController.isConnected)

                        Button("Park") {
                            rotatorController.park()
                        }
                        .buttonStyle(.bordered)
                        .disabled(!rotatorController.isConnected)
                    }
                    .padding(.vertical, 8)
                }

                // Manual control
                if isManualMode {
                    GroupBox("Manual Control") {
                        VStack(spacing: 16) {
                            HStack {
                                Text("Azimuth:")
                                    .frame(width: 80, alignment: .trailing)
                                Slider(value: $manualAzimuth, in: 0...360, step: 1)
                                Text(String(format: "%.0f°", manualAzimuth))
                                    .monospacedDigit()
                                    .frame(width: 50)
                            }

                            HStack {
                                Text("Elevation:")
                                    .frame(width: 80, alignment: .trailing)
                                Slider(value: $manualElevation, in: 0...90, step: 1)
                                Text(String(format: "%.0f°", manualElevation))
                                    .monospacedDigit()
                                    .frame(width: 50)
                            }

                            Button("Go To Position") {
                                rotatorController.setPosition(azimuth: manualAzimuth, elevation: manualElevation)
                            }
                            .buttonStyle(.bordered)
                            .disabled(!rotatorController.isConnected)
                        }
                        .padding(.vertical, 8)
                    }
                }

                Spacer()
            }
            .padding()
            .frame(minWidth: 400)

            // Visual display
            VStack {
                GroupBox("Rotator Position") {
                    RotatorVisualView(
                        azimuth: rotatorController.currentAzimuth,
                        elevation: rotatorController.currentElevation,
                        targetAzimuth: appState.activeSatellite?.currentPosition?.azimuth,
                        targetElevation: appState.activeSatellite?.currentPosition?.elevation
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                // Quick presets
                GroupBox("Quick Positions") {
                    LazyVGrid(columns: [
                        GridItem(.flexible()),
                        GridItem(.flexible()),
                        GridItem(.flexible())
                    ], spacing: 8) {
                        QuickPositionButton(label: "North", azimuth: 0, elevation: 45) {
                            rotatorController.setPosition(azimuth: 0, elevation: 45)
                        }
                        QuickPositionButton(label: "East", azimuth: 90, elevation: 45) {
                            rotatorController.setPosition(azimuth: 90, elevation: 45)
                        }
                        QuickPositionButton(label: "South", azimuth: 180, elevation: 45) {
                            rotatorController.setPosition(azimuth: 180, elevation: 45)
                        }
                        QuickPositionButton(label: "West", azimuth: 270, elevation: 45) {
                            rotatorController.setPosition(azimuth: 270, elevation: 45)
                        }
                        QuickPositionButton(label: "Zenith", azimuth: 0, elevation: 90) {
                            rotatorController.setPosition(azimuth: 0, elevation: 90)
                        }
                        QuickPositionButton(label: "Horizon", azimuth: rotatorController.currentAzimuth, elevation: 0) {
                            rotatorController.setPosition(azimuth: rotatorController.currentAzimuth, elevation: 0)
                        }
                    }
                    .padding(.vertical, 8)
                }
            }
            .padding()
            .frame(minWidth: 300)
        }
    }
}

struct RotatorVisualView: View {
    let azimuth: Double
    let elevation: Double
    let targetAzimuth: Double?
    let targetElevation: Double?

    var body: some View {
        GeometryReader { geometry in
            let size = min(geometry.size.width, geometry.size.height)
            let center = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
            let radius = size / 2 - 40

            ZStack {
                // Background circle
                Circle()
                    .stroke(Color.gray.opacity(0.3), lineWidth: 2)
                    .frame(width: radius * 2, height: radius * 2)

                // Elevation rings
                ForEach([30.0, 60.0], id: \.self) { el in
                    Circle()
                        .stroke(Color.gray.opacity(0.2), lineWidth: 1)
                        .frame(width: radius * 2 * CGFloat(90 - el) / 90, height: radius * 2 * CGFloat(90 - el) / 90)
                }

                // Azimuth lines
                ForEach(0..<8) { i in
                    let angle = Double(i) * 45
                    let rad = (angle - 90) * .pi / 180
                    Path { path in
                        path.move(to: center)
                        path.addLine(to: CGPoint(
                            x: center.x + radius * CGFloat(cos(rad)),
                            y: center.y + radius * CGFloat(sin(rad))
                        ))
                    }
                    .stroke(Color.gray.opacity(0.2), lineWidth: 1)
                }

                // Target position indicator
                if let targetAz = targetAzimuth, let targetEl = targetElevation, targetEl > 0 {
                    let targetPoint = polarToCartesian(azimuth: targetAz, elevation: targetEl, center: center, radius: radius)

                    Circle()
                        .fill(Color.blue.opacity(0.3))
                        .frame(width: 20, height: 20)
                        .position(targetPoint)

                    Circle()
                        .stroke(Color.blue, lineWidth: 2)
                        .frame(width: 20, height: 20)
                        .position(targetPoint)
                }

                // Current position indicator
                let currentPoint = polarToCartesian(azimuth: azimuth, elevation: elevation, center: center, radius: radius)

                // Azimuth arm
                Path { path in
                    path.move(to: center)
                    path.addLine(to: currentPoint)
                }
                .stroke(Color.green, lineWidth: 3)

                // Position dot
                Circle()
                    .fill(Color.green)
                    .frame(width: 16, height: 16)
                    .position(currentPoint)

                // Cardinal labels
                Text("N").position(x: center.x, y: center.y - radius - 20)
                Text("S").position(x: center.x, y: center.y + radius + 20)
                Text("E").position(x: center.x + radius + 20, y: center.y)
                Text("W").position(x: center.x - radius - 20, y: center.y)

                // Center dot
                Circle()
                    .fill(Color.gray)
                    .frame(width: 8, height: 8)
                    .position(center)
            }
        }
    }

    private func polarToCartesian(azimuth: Double, elevation: Double, center: CGPoint, radius: CGFloat) -> CGPoint {
        let azRad = (azimuth - 90) * .pi / 180
        let r = radius * (90 - max(0, min(90, elevation))) / 90

        return CGPoint(
            x: center.x + CGFloat(r) * cos(CGFloat(azRad)),
            y: center.y + CGFloat(r) * sin(CGFloat(azRad))
        )
    }
}

struct QuickPositionButton: View {
    let label: String
    let azimuth: Double
    let elevation: Double
    let action: () -> Void

    var body: some View {
        Button {
            action()
        } label: {
            VStack {
                Text(label)
                    .font(.caption)
                Text(String(format: "%.0f°/%.0f°", azimuth, elevation))
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
    }
}

struct RotatorConnectionSheet: View {
    @ObservedObject var rotatorController: RotatorController
    @Environment(\.dismiss) var dismiss

    @State private var connectionType: ConnectionType = .network
    @State private var host: String = "127.0.0.1"
    @State private var port: String = "4533"
    @State private var serialPort: String = ""
    @State private var baudRate: Int = 9600
    @State private var rotProtocol: RotatorProtocol = .gs232
    @State private var availablePorts: [String] = []

    enum ConnectionType: String, CaseIterable, Identifiable {
        case network = "Network (rotctld)"
        case serial = "Serial Port"

        var id: String { rawValue }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Connect to Rotator")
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

                Spacer()

                // Help text
                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Connection Help")
                            .font(.headline)

                        if connectionType == .network {
                            Text("• Run rotctld (from Hamlib) to control your rotator over network")
                                .font(.caption)
                            Text("• Example: rotctld -m 603 -r /dev/tty.usbserial -s 9600")
                                .font(.caption)
                                .foregroundColor(.secondary)
                            Text("• Default port is 4533")
                                .font(.caption)
                        } else {
                            Text("• Select your rotator's USB/serial port")
                                .font(.caption)
                            Text("• GS-232: Yaesu rotators")
                                .font(.caption)
                            Text("• EasyComm: Many DIY rotators")
                                .font(.caption)
                            Text("• SPID: Alfa SPID rotators")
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
        .frame(width: 500, height: 400)
        .onAppear {
            scanSerialPorts()
        }
    }

    private var networkConnectionView: some View {
        GroupBox("Network Settings (rotctld)") {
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
                    TextField("4533", text: $port)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 100)
                }
            }
            .padding(.vertical, 8)
        }
    }

    private var serialConnectionView: some View {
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
                    }
                    .frame(width: 120)
                }

                HStack {
                    Text("Protocol:")
                        .frame(width: 80, alignment: .trailing)
                    Picker("", selection: $rotProtocol) {
                        ForEach(RotatorProtocol.allCases) { proto in
                            Text(proto.rawValue).tag(proto)
                        }
                    }
                    .frame(width: 200)
                }
            }
            .padding(.vertical, 8)
        }
    }

    private func scanSerialPorts() {
        let fileManager = FileManager.default
        var ports: [String] = []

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
            rotatorController.connect(host: host, port: portNum)
        } else {
            rotatorController.connect(serialPort: serialPort, baudRate: baudRate, protocol: rotProtocol)
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            if rotatorController.isConnected {
                dismiss()
            }
        }
    }
}

#Preview {
    RotatorControlView()
        .environmentObject(AppState())
        .environmentObject(RotatorController())
}
