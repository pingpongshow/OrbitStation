import SwiftUI
import MapKit

struct SatelliteTrackingView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var satelliteDatabase: SatelliteDatabase
    @EnvironmentObject var locationManager: LocationManager
    @EnvironmentObject var passCalculator: PassCalculator
    @EnvironmentObject var rotatorController: RotatorController
    @EnvironmentObject var catController: CATController

    // Start with a globe view centered on 0,0 showing the whole Earth
    @State private var cameraPosition: MapCameraPosition = .camera(MapCamera(
        centerCoordinate: CLLocationCoordinate2D(latitude: 20, longitude: 0),
        distance: 40_000_000,  // ~40,000 km for globe view
        heading: 0,
        pitch: 0
    ))
    @State private var selectedSatelliteForDetail: Satellite?
    @State private var trackedSatellites: [Satellite] = []
    @State private var lastMapUpdate: Date = Date()

    private func updateTrackedSatellites() {
        trackedSatellites = satelliteDatabase.satellites.filter { appState.selectedSatellites.contains($0.id) }
    }

    // Throttled update to prevent map flashing - only update every 2 seconds
    private func throttledUpdateTrackedSatellites() {
        let now = Date()
        if now.timeIntervalSince(lastMapUpdate) >= 2.0 {
            updateTrackedSatellites()
            lastMapUpdate = now
        }
    }

    var body: some View {
        HSplitView {
            // Map view
            VStack(spacing: 0) {
                SatelliteMapView(
                    satellites: trackedSatellites,
                    groundStation: locationManager.currentLocation,
                    selectedSatelliteId: selectedSatelliteForDetail?.id,
                    cameraPosition: $cameraPosition
                )
                .overlay {
                    if trackedSatellites.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "antenna.radiowaves.left.and.right")
                                .font(.system(size: 40))
                                .foregroundColor(.secondary)
                            Text("No tracked satellites")
                                .font(.headline)
                            Text("Add satellites in the Satellites tab to see them on the map.")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .padding(16)
                        .background(Color(NSColor.windowBackgroundColor).opacity(0.9))
                        .cornerRadius(10)
                    }
                }

                // Status bar
                HStack {
                    if let active = appState.activeSatellite {
                        Text("Active: \(active.name)")
                            .font(.caption)
                            .foregroundColor(.secondary)

                        Spacer()

                        if let position = active.currentPosition {
                            Text(String(format: "Az: %.1f° El: %.1f°", position.azimuth, position.elevation))
                                .font(.caption.monospacedDigit())
                        }

                        if let doppler = active.dopplerShift {
                            Text(String(format: "Doppler: %+.0f Hz", doppler))
                                .font(.caption.monospacedDigit())
                                .foregroundColor(doppler > 0 ? .blue : .red)
                        }
                    } else {
                        Text("No active satellite")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(Color(NSColor.controlBackgroundColor))
            }
            .frame(minWidth: 500)

            // Satellite list and details
            VStack(spacing: 0) {
                TrackedSatellitesList(
                    satellites: trackedSatellites,
                    selectedSatellite: $selectedSatelliteForDetail,
                    activeSatellite: $appState.activeSatellite
                )

                Divider()

                if let satellite = selectedSatelliteForDetail ?? appState.activeSatellite {
                    SatelliteDetailPanel(satellite: satellite)
                } else {
                    Text("Select a satellite to view details")
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 300, maxWidth: 400)
        }
        .onChange(of: appState.centerOnGroundStation) { _, newValue in
            if newValue, let location = locationManager.currentLocation {
                cameraPosition = .camera(MapCamera(
                    centerCoordinate: CLLocationCoordinate2D(
                        latitude: location.latitude,
                        longitude: location.longitude
                    ),
                    distance: 5000000
                ))
                // Defer the state change to avoid "Publishing changes from within view updates"
                DispatchQueue.main.async {
                    appState.centerOnGroundStation = false
                }
            }
        }
        .onAppear {
            updateTrackedSatellites()
        }
        .onChange(of: appState.selectedSatellites) { _, _ in
            // Defer state changes to avoid "Publishing changes from within view updates"
            DispatchQueue.main.async { [self] in
                updateTrackedSatellites()

                // Clear selection if the selected satellite is no longer tracked
                if let selected = selectedSatelliteForDetail,
                   !appState.selectedSatellites.contains(selected.id) {
                    selectedSatelliteForDetail = nil
                }
            }
        }
        .onChange(of: satelliteDatabase.updateVersion) { _, _ in
            // Defer to avoid "Publishing changes from within view updates"
            // Use throttled update to prevent map flashing from frequent position updates
            DispatchQueue.main.async {
                throttledUpdateTrackedSatellites()
            }
        }
        .onChange(of: appState.activeSatellite) { _, newSatellite in
            // Center map on active satellite when selected
            if let satellite = newSatellite, let position = satellite.currentPosition {
                withAnimation(.easeInOut(duration: 0.5)) {
                    cameraPosition = .camera(MapCamera(
                        centerCoordinate: CLLocationCoordinate2D(
                            latitude: position.latitude,
                            longitude: position.longitude
                        ),
                        distance: 25_000_000,  // 25,000 km - zoomed out globe view
                        heading: 0,
                        pitch: 0
                    ))
                }
            }
        }
        .onChange(of: selectedSatelliteForDetail) { _, newSatellite in
            // Center map on selected satellite when clicked in list
            if let satellite = newSatellite, let position = satellite.currentPosition {
                withAnimation(.easeInOut(duration: 0.5)) {
                    cameraPosition = .camera(MapCamera(
                        centerCoordinate: CLLocationCoordinate2D(
                            latitude: position.latitude,
                            longitude: position.longitude
                        ),
                        distance: 25_000_000,  // 25,000 km - zoomed out globe view
                        heading: 0,
                        pitch: 0
                    ))
                }
            }
        }
    }
}

struct TrackedSatellitesList: View {
    let satellites: [Satellite]
    @Binding var selectedSatellite: Satellite?
    @Binding var activeSatellite: Satellite?

    var body: some View {
        List(satellites, selection: $selectedSatellite) { satellite in
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(satellite.name)
                            .font(.headline)
                        if satellite.id == activeSatellite?.id {
                            Image(systemName: "target")
                                .foregroundColor(.green)
                                .font(.caption)
                        }
                    }

                    if let position = satellite.currentPosition {
                        HStack(spacing: 12) {
                            Text(String(format: "Az: %.1f°", position.azimuth))
                            Text(String(format: "El: %.1f°", position.elevation))

                            if position.elevation > 0 {
                                Text("VISIBLE")
                                    .font(.caption2)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(Color.green)
                                    .foregroundColor(.white)
                                    .cornerRadius(3)
                            }
                        }
                        .font(.caption.monospacedDigit())
                        .foregroundColor(.secondary)
                    }
                }

                Spacer()

                Button {
                    activeSatellite = satellite
                } label: {
                    Image(systemName: satellite.id == activeSatellite?.id ? "target" : "scope")
                }
                .buttonStyle(.borderless)
                .help("Set as active tracking target")
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
            .onTapGesture {
                selectedSatellite = satellite
            }
            .tag(satellite)
        }
        .listStyle(.inset)
    }
}

struct SatelliteDetailPanel: View {
    let satellite: Satellite
    @EnvironmentObject var frequencyDatabase: FrequencyDatabase
    @State private var showAddFrequency = false
    @State private var editingFrequency: SatelliteFrequency?

    var frequencies: [SatelliteFrequency] {
        frequencyDatabase.frequencies(for: satellite.noradId)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Header
                VStack(alignment: .leading, spacing: 4) {
                    Text(satellite.name)
                        .font(.title2)
                        .fontWeight(.semibold)
                    Text("NORAD ID: \(satellite.noradId)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Divider()

                // Current Position
                if let position = satellite.currentPosition {
                    GroupBox("Current Position") {
                        Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                            GridRow {
                                Text("Azimuth:")
                                Text(String(format: "%.2f°", position.azimuth))
                                    .monospacedDigit()
                            }
                            GridRow {
                                Text("Elevation:")
                                Text(String(format: "%.2f°", position.elevation))
                                    .monospacedDigit()
                            }
                            GridRow {
                                Text("Range:")
                                Text(String(format: "%.1f km", position.range))
                                    .monospacedDigit()
                            }
                            GridRow {
                                Text("Latitude:")
                                Text(String(format: "%.4f°", position.latitude))
                                    .monospacedDigit()
                            }
                            GridRow {
                                Text("Longitude:")
                                Text(String(format: "%.4f°", position.longitude))
                                    .monospacedDigit()
                            }
                            GridRow {
                                Text("Altitude:")
                                Text(String(format: "%.1f km", position.altitude))
                                    .monospacedDigit()
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                    }
                }

                // Doppler
                if let doppler = satellite.dopplerShift {
                    GroupBox("Doppler Shift") {
                        HStack {
                            Text(String(format: "%+.0f Hz", doppler))
                                .font(.title3.monospacedDigit())
                                .foregroundColor(doppler > 0 ? .blue : .red)
                            Spacer()
                        }
                        .padding(.vertical, 4)
                    }
                }

                // Frequencies with add/edit/delete
                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        if frequencies.isEmpty {
                            Text("No frequencies configured")
                                .foregroundColor(.secondary)
                                .font(.caption)
                                .padding(.vertical, 8)
                        } else {
                            ForEach(frequencies) { freq in
                                HStack {
                                    VStack(alignment: .leading) {
                                        Text(freq.description)
                                            .font(.caption)
                                        HStack(spacing: 4) {
                                            Text(formatFrequency(freq.frequency))
                                                .font(.body.monospacedDigit())
                                            if freq.isUplink {
                                                Image(systemName: "arrow.up")
                                                    .font(.caption)
                                                    .foregroundColor(.orange)
                                            } else {
                                                Image(systemName: "arrow.down")
                                                    .font(.caption)
                                                    .foregroundColor(.green)
                                            }
                                        }
                                    }
                                    Spacer()
                                    Text(freq.mode.rawValue)
                                        .font(.caption)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.blue.opacity(0.2))
                                        .cornerRadius(4)

                                    // Edit button
                                    Button {
                                        editingFrequency = freq
                                    } label: {
                                        Image(systemName: "pencil")
                                            .font(.caption)
                                    }
                                    .buttonStyle(.borderless)

                                    // Delete button
                                    Button {
                                        frequencyDatabase.removeFrequency(freq)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.caption)
                                            .foregroundColor(.red)
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                        }

                        Divider()

                        Button {
                            showAddFrequency = true
                        } label: {
                            Label("Add Frequency", systemImage: "plus")
                                .font(.caption)
                        }
                        .buttonStyle(.borderless)
                    }
                    .padding(.vertical, 4)
                } label: {
                    Text("Frequencies")
                }

                // TLE Info
                if let tle = satellite.tle {
                    GroupBox("TLE Data") {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Epoch: \(tle.epoch, format: .dateTime)")
                                .font(.caption)
                            Text("Inclination: \(String(format: "%.4f°", tle.inclination))")
                                .font(.caption)
                            Text("RAAN: \(String(format: "%.4f°", tle.raan))")
                                .font(.caption)
                            Text("Eccentricity: \(String(format: "%.7f", tle.eccentricity))")
                                .font(.caption)
                            Text("Arg of Perigee: \(String(format: "%.4f°", tle.argumentOfPerigee))")
                                .font(.caption)
                            Text("Mean Anomaly: \(String(format: "%.4f°", tle.meanAnomaly))")
                                .font(.caption)
                            Text("Mean Motion: \(String(format: "%.8f rev/day", tle.meanMotion))")
                                .font(.caption)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                    }
                }
            }
            .padding()
        }
        .sheet(isPresented: $showAddFrequency) {
            FrequencyEditorSheet(
                satellite: satellite,
                frequency: nil,
                frequencyDatabase: frequencyDatabase
            )
        }
        .sheet(item: $editingFrequency) { freq in
            FrequencyEditorSheet(
                satellite: satellite,
                frequency: freq,
                frequencyDatabase: frequencyDatabase
            )
        }
    }

    private func formatFrequency(_ freq: Double) -> String {
        if freq >= 1_000_000_000 {
            return String(format: "%.3f GHz", freq / 1_000_000_000)
        } else if freq >= 1_000_000 {
            return String(format: "%.3f MHz", freq / 1_000_000)
        } else if freq >= 1_000 {
            return String(format: "%.3f kHz", freq / 1_000)
        } else {
            return String(format: "%.0f Hz", freq)
        }
    }
}

// MARK: - Frequency Editor Sheet

struct FrequencyEditorSheet: View {
    let satellite: Satellite
    let frequency: SatelliteFrequency?
    @ObservedObject var frequencyDatabase: FrequencyDatabase
    @Environment(\.dismiss) var dismiss

    @State private var description: String = ""
    @State private var frequencyMHz: String = ""
    @State private var mode: RadioMode = .fm
    @State private var isUplink: Bool = false
    @State private var toneHz: String = ""

    var isEditing: Bool { frequency != nil }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(isEditing ? "Edit Frequency" : "Add Frequency")
                    .font(.headline)
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
            }
            .padding()

            Divider()

            VStack(alignment: .leading, spacing: 16) {
                // Satellite info (read-only)
                GroupBox("Satellite") {
                    HStack {
                        Text(satellite.name)
                            .font(.headline)
                        Spacer()
                        Text("NORAD: \(satellite.noradId)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .padding(.vertical, 4)
                }

                // Frequency details
                GroupBox("Frequency Details") {
                    VStack(spacing: 12) {
                        HStack {
                            Text("Description:")
                                .frame(width: 100, alignment: .trailing)
                            TextField("e.g. Voice Downlink", text: $description)
                                .textFieldStyle(.roundedBorder)
                        }

                        HStack {
                            Text("Frequency:")
                                .frame(width: 100, alignment: .trailing)
                            TextField("145.800", text: $frequencyMHz)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 120)
                            Text("MHz")
                                .foregroundColor(.secondary)
                        }

                        HStack {
                            Text("Mode:")
                                .frame(width: 100, alignment: .trailing)
                            Picker("", selection: $mode) {
                                ForEach(RadioMode.allCases) { m in
                                    Text(m.rawValue).tag(m)
                                }
                            }
                            .frame(width: 100)
                            Spacer()
                        }

                        HStack {
                            Text("Direction:")
                                .frame(width: 100, alignment: .trailing)
                            Picker("", selection: $isUplink) {
                                Text("Downlink").tag(false)
                                Text("Uplink").tag(true)
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 180)
                            Spacer()
                        }

                        HStack {
                            Text("CTCSS Tone:")
                                .frame(width: 100, alignment: .trailing)
                            TextField("67.0", text: $toneHz)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 80)
                            Text("Hz (optional)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Spacer()

                HStack {
                    Spacer()
                    Button(isEditing ? "Save Changes" : "Add Frequency") {
                        saveFrequency()
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(description.isEmpty || frequencyMHz.isEmpty)
                }
            }
            .padding()
        }
        .frame(width: 400, height: 380)
        .onAppear {
            if let freq = frequency {
                description = freq.description
                frequencyMHz = String(format: "%.6f", freq.frequency / 1_000_000)
                mode = freq.mode
                isUplink = freq.isUplink
                if let tone = freq.tone {
                    toneHz = String(format: "%.1f", tone)
                }
            }
        }
    }

    private func saveFrequency() {
        guard let freqValue = Double(frequencyMHz) else { return }

        let tone: Double? = Double(toneHz)

        let newFreq = SatelliteFrequency(
            id: frequency?.id ?? UUID(),
            noradId: satellite.noradId,
            satelliteName: satellite.name,
            description: description,
            frequency: freqValue * 1_000_000,
            mode: mode,
            isUplink: isUplink,
            tone: tone
        )

        if isEditing {
            frequencyDatabase.updateFrequency(newFreq)
        } else {
            frequencyDatabase.addFrequency(newFreq)
        }
    }
}

#Preview {
    SatelliteTrackingView()
        .environmentObject(AppState())
        .environmentObject(SatelliteDatabase())
        .environmentObject(LocationManager())
        .environmentObject(PassCalculator())
        .environmentObject(RotatorController())
        .environmentObject(CATController())
        .environmentObject(FrequencyDatabase())
}
