import SwiftUI

struct SatelliteDatabaseView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var satelliteDatabase: SatelliteDatabase
    @EnvironmentObject var tleManager: TLEManager

    @State private var searchText = ""
    @State private var selectedCategory: SatelliteCategory? = nil
    @State private var selectedSatellite: Satellite?
    @State private var isUpdatingTLE = false
    @State private var showImportSheet = false
    @State private var isImporting = false
    @State private var importProgress: String = ""

    var filteredSatellites: [Satellite] {
        var result = satelliteDatabase.satellites

        if let category = selectedCategory {
            result = result.filter { $0.category == category }
        }

        if !searchText.isEmpty {
            result = result.filter {
                $0.name.localizedCaseInsensitiveContains(searchText) ||
                $0.noradId.localizedCaseInsensitiveContains(searchText)
            }
        }

        return result.sorted { $0.name < $1.name }
    }

    var body: some View {
        HSplitView {
            // Satellite list
            VStack(spacing: 0) {
                // Toolbar
                HStack {
                    TextField("Search satellites...", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 200)

                    Picker("Category", selection: $selectedCategory) {
                        Text("All").tag(nil as SatelliteCategory?)
                        ForEach(SatelliteCategory.allCases) { category in
                            Text(category.rawValue).tag(category as SatelliteCategory?)
                        }
                    }
                    .frame(width: 150)

                    Spacer()

                    Button {
                        showImportSheet = true
                    } label: {
                        Label("Import", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.bordered)

                    Button {
                        updateTLEs()
                    } label: {
                        if isUpdatingTLE {
                            ProgressView()
                                .scaleEffect(0.7)
                        } else {
                            Label("Update TLE", systemImage: "arrow.clockwise")
                        }
                    }
                    .buttonStyle(.bordered)
                    .disabled(isUpdatingTLE)
                }
                .padding()
                .sheet(isPresented: $showImportSheet) {
                    ImportSatellitesSheet(
                        satelliteDatabase: satelliteDatabase,
                        tleManager: tleManager,
                        isImporting: $isImporting,
                        importProgress: $importProgress
                    )
                }

                Divider()

                // Category summary
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(SatelliteCategory.allCases) { category in
                            CategoryBadge(
                                category: category,
                                count: satelliteDatabase.satellites.filter { $0.category == category }.count,
                                isSelected: selectedCategory == category
                            ) {
                                if selectedCategory == category {
                                    selectedCategory = nil
                                } else {
                                    selectedCategory = category
                                }
                            }
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                }
                .background(Color(NSColor.controlBackgroundColor))

                Divider()

                // Satellite list
                List(filteredSatellites, selection: $selectedSatellite) { satellite in
                    SatelliteListRow(
                        satellite: satellite,
                        isTracked: appState.selectedSatellites.contains(satellite.id)
                    ) {
                        toggleTracking(satellite)
                    }
                    .tag(satellite)
                }
                .listStyle(.inset)

                // Status bar
                HStack {
                    Text("\(filteredSatellites.count) satellites")
                        .font(.caption)
                        .foregroundColor(.secondary)

                    Spacer()

                    if let lastUpdate = tleManager.lastUpdateTime {
                        Text("TLE updated: \(lastUpdate, format: .relative(presentation: .named))")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(Color(NSColor.controlBackgroundColor))
            }
            .frame(minWidth: 400)

            // Satellite detail
            VStack {
                if let satellite = selectedSatellite {
                    SatelliteDetailFullView(satellite: satellite)
                } else {
                    Text("Select a satellite to view details")
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 350)
        }
    }

    private func toggleTracking(_ satellite: Satellite) {
        if appState.selectedSatellites.contains(satellite.id) {
            appState.selectedSatellites.remove(satellite.id)
        } else {
            appState.selectedSatellites.insert(satellite.id)
        }
    }

    private func updateTLEs() {
        isUpdatingTLE = true
        Task {
            await tleManager.updateAllTLEs()
            await MainActor.run {
                isUpdatingTLE = false
            }
        }
    }
}

struct CategoryBadge: View {
    let category: SatelliteCategory
    let count: Int
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: category.icon)
                    .font(.caption)
                Text(category.rawValue)
                    .font(.caption)
                Text("(\(count))")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(isSelected ? category.color.opacity(0.3) : Color.gray.opacity(0.1))
            .foregroundColor(isSelected ? category.color : .primary)
            .cornerRadius(8)
        }
        .buttonStyle(.plain)
    }
}

struct SatelliteListRow: View {
    let satellite: Satellite
    let isTracked: Bool
    let onToggleTrack: () -> Void

    var body: some View {
        HStack {
            Image(systemName: satellite.category.icon)
                .foregroundColor(satellite.category.color)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text(satellite.name)
                    .font(.headline)

                HStack {
                    Text("NORAD: \(satellite.noradId)")
                        .font(.caption)
                        .foregroundColor(.secondary)

                    if let tle = satellite.tle {
                        Text("•")
                            .foregroundColor(.secondary)
                        Text("Epoch: \(tle.epoch, format: .dateTime.month().day())")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }

            Spacer()

            Button {
                onToggleTrack()
            } label: {
                Image(systemName: isTracked ? "star.fill" : "star")
                    .foregroundColor(isTracked ? .yellow : .gray)
            }
            .buttonStyle(.borderless)
            .help(isTracked ? "Stop tracking" : "Add to tracking")
        }
        .padding(.vertical, 4)
    }
}

struct SatelliteDetailFullView: View {
    let satellite: Satellite
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var frequencyDatabase: FrequencyDatabase
    @State private var showFrequencyEditor = false
    @State private var editingFrequency: SatelliteFrequency?
    @State private var showAddFrequency = false

    var frequencies: [SatelliteFrequency] {
        frequencyDatabase.frequencies(for: satellite.noradId)
    }

    var isTracked: Bool {
        appState.selectedSatellites.contains(satellite.id)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Header
                HStack {
                    Image(systemName: satellite.category.icon)
                        .font(.title)
                        .foregroundColor(satellite.category.color)

                    VStack(alignment: .leading) {
                        Text(satellite.name)
                            .font(.title2)
                            .fontWeight(.semibold)
                        Text("NORAD ID: \(satellite.noradId)")
                            .foregroundColor(.secondary)
                    }

                    Spacer()

                    Button {
                        showFrequencyEditor = true
                    } label: {
                        Label("Edit Frequencies", systemImage: "antenna.radiowaves.left.and.right")
                    }
                    .buttonStyle(.bordered)

                    Button {
                        if isTracked {
                            appState.selectedSatellites.remove(satellite.id)
                        } else {
                            appState.selectedSatellites.insert(satellite.id)
                        }
                    } label: {
                        Label(isTracked ? "Tracking" : "Track",
                              systemImage: isTracked ? "star.fill" : "star")
                    }
                    .buttonStyle(.bordered)
                    .tint(isTracked ? .yellow : .gray)
                }

                Divider()

                // Category
                GroupBox("Category") {
                    HStack {
                        Image(systemName: satellite.category.icon)
                            .foregroundColor(satellite.category.color)
                        Text(satellite.category.rawValue)
                        Spacer()
                    }
                    .padding(.vertical, 4)
                }

                // TLE Data
                if let tle = satellite.tle {
                    GroupBox("Orbital Elements") {
                        Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                            GridRow {
                                Text("Epoch:")
                                    .foregroundColor(.secondary)
                                Text(tle.epoch, format: .dateTime)
                            }

                            GridRow {
                                Text("Inclination:")
                                    .foregroundColor(.secondary)
                                Text(String(format: "%.4f°", tle.inclination))
                                    .monospacedDigit()
                            }

                            GridRow {
                                Text("RAAN:")
                                    .foregroundColor(.secondary)
                                Text(String(format: "%.4f°", tle.raan))
                                    .monospacedDigit()
                            }

                            GridRow {
                                Text("Eccentricity:")
                                    .foregroundColor(.secondary)
                                Text(String(format: "%.7f", tle.eccentricity))
                                    .monospacedDigit()
                            }

                            GridRow {
                                Text("Arg of Perigee:")
                                    .foregroundColor(.secondary)
                                Text(String(format: "%.4f°", tle.argumentOfPerigee))
                                    .monospacedDigit()
                            }

                            GridRow {
                                Text("Mean Anomaly:")
                                    .foregroundColor(.secondary)
                                Text(String(format: "%.4f°", tle.meanAnomaly))
                                    .monospacedDigit()
                            }

                            GridRow {
                                Text("Mean Motion:")
                                    .foregroundColor(.secondary)
                                Text(String(format: "%.8f rev/day", tle.meanMotion))
                                    .monospacedDigit()
                            }

                            GridRow {
                                Text("Revolution #:")
                                    .foregroundColor(.secondary)
                                Text("\(tle.revolutionNumber)")
                                    .monospacedDigit()
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                    }

                    // Raw TLE
                    GroupBox("Raw TLE") {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(tle.line1)
                                .font(.system(.caption, design: .monospaced))
                            Text(tle.line2)
                                .font(.system(.caption, design: .monospaced))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 4)
                    }
                }

                // Frequencies
                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        if frequencies.isEmpty {
                            HStack {
                                Text("No frequencies configured")
                                    .foregroundColor(.secondary)
                                Spacer()
                                Button {
                                    showAddFrequency = true
                                } label: {
                                    Label("Add", systemImage: "plus")
                                        .font(.caption)
                                }
                                .buttonStyle(.bordered)
                            }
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
                                            if let tone = freq.tone {
                                                Text("(\(String(format: "%.1f", tone)) Hz)")
                                                    .font(.caption)
                                                    .foregroundColor(.secondary)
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

                                    if freq.isUplink {
                                        Text("↑ UP")
                                            .font(.caption2)
                                            .foregroundColor(.orange)
                                    } else {
                                        Text("↓ DOWN")
                                            .font(.caption2)
                                            .foregroundColor(.green)
                                    }

                                    // Edit button
                                    Button {
                                        editingFrequency = freq
                                    } label: {
                                        Image(systemName: "pencil")
                                            .font(.caption)
                                    }
                                    .buttonStyle(.borderless)
                                    .help("Edit frequency")

                                    // Delete button
                                    Button {
                                        frequencyDatabase.removeFrequency(freq)
                                    } label: {
                                        Image(systemName: "trash")
                                            .font(.caption)
                                            .foregroundColor(.red)
                                    }
                                    .buttonStyle(.borderless)
                                    .help("Delete frequency")
                                }
                                .padding(.vertical, 2)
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
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                } label: {
                    HStack {
                        Text("Frequencies")
                        Spacer()
                        Text("\(frequencies.count)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                // Links
                GroupBox("External Links") {
                    VStack(alignment: .leading, spacing: 8) {
                        Link(destination: URL(string: "https://www.n2yo.com/satellite/?s=\(satellite.noradId)")!) {
                            Label("View on N2YO", systemImage: "globe")
                        }

                        Link(destination: URL(string: "https://celestrak.org/satcat/tle.php?CATNR=\(satellite.noradId)")!) {
                            Label("CelesTrak Data", systemImage: "doc.text")
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .padding()
        }
        .sheet(isPresented: $showFrequencyEditor) {
            SatelliteFrequencyManagerSheet(
                satellite: satellite,
                frequencyDatabase: frequencyDatabase
            )
        }
        .sheet(isPresented: $showAddFrequency) {
            SatelliteFrequencyEditorSheet(
                satellite: satellite,
                frequency: nil,
                frequencyDatabase: frequencyDatabase
            )
        }
        .sheet(item: $editingFrequency) { freq in
            SatelliteFrequencyEditorSheet(
                satellite: satellite,
                frequency: freq,
                frequencyDatabase: frequencyDatabase
            )
        }
    }

    private func formatFrequency(_ freq: Double) -> String {
        if freq >= 1_000_000_000 {
            return String(format: "%.6f GHz", freq / 1_000_000_000)
        } else {
            return String(format: "%.6f MHz", freq / 1_000_000)
        }
    }
}

struct ImportSatellitesSheet: View {
    let satelliteDatabase: SatelliteDatabase
    let tleManager: TLEManager
    @Binding var isImporting: Bool
    @Binding var importProgress: String
    @Environment(\.dismiss) var dismiss

    @State private var selectedGroups: Set<CelestrakGroup> = []
    @State private var importedCount = 0
    @State private var importError: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Import Satellites from Celestrak")
                    .font(.headline)
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
            }
            .padding()

            Divider()

            if isImporting {
                VStack(spacing: 16) {
                    ProgressView()
                    Text(importProgress)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Select satellite groups to import:")
                        .font(.subheadline)
                        .foregroundColor(.secondary)

                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200))], spacing: 8) {
                            ForEach(CelestrakGroup.allCases) { group in
                                GroupToggle(
                                    group: group,
                                    isSelected: selectedGroups.contains(group)
                                ) {
                                    if selectedGroups.contains(group) {
                                        selectedGroups.remove(group)
                                    } else {
                                        selectedGroups.insert(group)
                                    }
                                }
                            }
                        }
                    }

                    if let error = importError {
                        Text(error)
                            .foregroundColor(.red)
                            .font(.caption)
                    }

                    if importedCount > 0 {
                        HStack {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.green)
                            Text("Imported \(importedCount) new satellites")
                        }
                    }

                    Spacer()

                    HStack {
                        Text("\(selectedGroups.count) groups selected")
                            .foregroundColor(.secondary)
                            .font(.caption)

                        Spacer()

                        Button("Select All") {
                            selectedGroups = Set(CelestrakGroup.allCases)
                        }
                        .buttonStyle(.bordered)

                        Button("Clear") {
                            selectedGroups.removeAll()
                        }
                        .buttonStyle(.bordered)

                        Button {
                            importSatellites()
                        } label: {
                            Label("Import", systemImage: "square.and.arrow.down")
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(selectedGroups.isEmpty)
                    }
                }
                .padding()
            }
        }
        .frame(width: 600, height: 500)
    }

    private func importSatellites() {
        isImporting = true
        importError = nil
        importedCount = 0

        Task {
            var totalImported = 0

            for group in selectedGroups {
                await MainActor.run {
                    importProgress = "Fetching \(group.rawValue)..."
                }

                do {
                    let satellites = try await fetchSatellitesFromGroup(group)
                    let newCount = satellites.count

                    await MainActor.run {
                        for satellite in satellites {
                            satelliteDatabase.addSatellite(satellite)
                        }
                        totalImported += newCount
                        importProgress = "Imported \(totalImported) satellites..."
                    }
                } catch {
                    await MainActor.run {
                        importError = "Error fetching \(group.rawValue): \(error.localizedDescription)"
                    }
                }
            }

            await MainActor.run {
                isImporting = false
                importedCount = totalImported
                importProgress = ""
            }
        }
    }

    private func fetchSatellitesFromGroup(_ group: CelestrakGroup) async throws -> [Satellite] {
        guard let url = URL(string: group.url) else {
            throw URLError(.badURL)
        }

        let (data, response) = try await URLSession.shared.data(from: url)

        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }

        guard let content = String(data: data, encoding: .utf8) else {
            throw URLError(.cannotDecodeContentData)
        }

        return parseTLEContent(content, category: group.category)
    }

    private func parseTLEContent(_ content: String, category: SatelliteCategory) -> [Satellite] {
        var satellites: [Satellite] = []
        let lines = content.components(separatedBy: .newlines).filter { !$0.isEmpty }

        var i = 0
        while i < lines.count - 2 {
            let line0 = lines[i].trimmingCharacters(in: .whitespaces)
            let line1 = lines[i + 1].trimmingCharacters(in: .whitespaces)
            let line2 = lines[i + 2].trimmingCharacters(in: .whitespaces)

            if line1.hasPrefix("1 ") && line2.hasPrefix("2 ") {
                let noradId = String(line1.dropFirst(2).prefix(5)).trimmingCharacters(in: .whitespaces)

                // Skip if already in database
                if !satelliteDatabase.satellites.contains(where: { $0.noradId == noradId }) {
                    if let tle = try? TLE(line1: line1, line2: line2) {
                        let satellite = Satellite(
                            name: line0,
                            noradId: noradId,
                            category: category,
                            tle: tle
                        )
                        satellites.append(satellite)
                    }
                }

                i += 3
            } else {
                i += 1
            }
        }

        return satellites
    }
}

struct GroupToggle: View {
    let group: CelestrakGroup
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                    .foregroundColor(isSelected ? .accentColor : .secondary)
                VStack(alignment: .leading) {
                    Text(group.rawValue)
                        .font(.subheadline)
                    Text(group.description)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                Spacer()
            }
            .padding(8)
            .background(isSelected ? Color.accentColor.opacity(0.1) : Color.gray.opacity(0.05))
            .cornerRadius(8)
        }
        .buttonStyle(.plain)
    }
}

enum CelestrakGroup: String, CaseIterable, Identifiable {
    case amateur = "Amateur Radio"
    case weather = "Weather"
    case noaa = "NOAA"
    case goes = "GOES"
    case stations = "Space Stations"
    case science = "Science"
    case geodetic = "Geodetic"
    case engineering = "Engineering"
    case education = "Education"
    case cubesat = "CubeSats"
    case starlink = "Starlink"
    case oneweb = "OneWeb"
    case gpsOperational = "GPS Operational"
    case glonass = "GLONASS"
    case galileo = "Galileo"

    var id: String { rawValue }

    var url: String {
        switch self {
        case .amateur: return "https://celestrak.org/NORAD/elements/gp.php?GROUP=amateur&FORMAT=tle"
        case .weather: return "https://celestrak.org/NORAD/elements/gp.php?GROUP=weather&FORMAT=tle"
        case .noaa: return "https://celestrak.org/NORAD/elements/gp.php?GROUP=noaa&FORMAT=tle"
        case .goes: return "https://celestrak.org/NORAD/elements/gp.php?GROUP=goes&FORMAT=tle"
        case .stations: return "https://celestrak.org/NORAD/elements/gp.php?GROUP=stations&FORMAT=tle"
        case .science: return "https://celestrak.org/NORAD/elements/gp.php?GROUP=science&FORMAT=tle"
        case .geodetic: return "https://celestrak.org/NORAD/elements/gp.php?GROUP=geodetic&FORMAT=tle"
        case .engineering: return "https://celestrak.org/NORAD/elements/gp.php?GROUP=engineering&FORMAT=tle"
        case .education: return "https://celestrak.org/NORAD/elements/gp.php?GROUP=education&FORMAT=tle"
        case .cubesat: return "https://celestrak.org/NORAD/elements/gp.php?GROUP=cubesat&FORMAT=tle"
        case .starlink: return "https://celestrak.org/NORAD/elements/gp.php?GROUP=starlink&FORMAT=tle"
        case .oneweb: return "https://celestrak.org/NORAD/elements/gp.php?GROUP=oneweb&FORMAT=tle"
        case .gpsOperational: return "https://celestrak.org/NORAD/elements/gp.php?GROUP=gps-ops&FORMAT=tle"
        case .glonass: return "https://celestrak.org/NORAD/elements/gp.php?GROUP=glo-ops&FORMAT=tle"
        case .galileo: return "https://celestrak.org/NORAD/elements/gp.php?GROUP=galileo&FORMAT=tle"
        }
    }

    var category: SatelliteCategory {
        switch self {
        case .amateur: return .amateur
        case .weather: return .weather
        case .noaa: return .noaa
        case .goes: return .goes
        case .stations: return .iss
        case .science: return .scientific
        case .geodetic, .engineering, .education: return .scientific
        case .cubesat: return .cubesat
        case .starlink: return .starlink
        case .oneweb: return .communications
        case .gpsOperational: return .gps
        case .glonass, .galileo: return .gps
        }
    }

    var description: String {
        switch self {
        case .amateur: return "Ham radio satellites"
        case .weather: return "Meteorological satellites"
        case .noaa: return "NOAA polar orbiting"
        case .goes: return "GOES geostationary"
        case .stations: return "ISS, Tiangong, etc."
        case .science: return "Scientific missions"
        case .geodetic: return "Geodetic satellites"
        case .engineering: return "Engineering test sats"
        case .education: return "Educational missions"
        case .cubesat: return "Small satellites"
        case .starlink: return "SpaceX constellation"
        case .oneweb: return "OneWeb constellation"
        case .gpsOperational: return "GPS navigation"
        case .glonass: return "Russian navigation"
        case .galileo: return "European navigation"
        }
    }
}

// MARK: - Satellite Frequency Manager Sheet

struct SatelliteFrequencyManagerSheet: View {
    let satellite: Satellite
    @ObservedObject var frequencyDatabase: FrequencyDatabase
    @Environment(\.dismiss) var dismiss
    @State private var showAddFrequency = false
    @State private var editingFrequency: SatelliteFrequency?

    var frequencies: [SatelliteFrequency] {
        frequencyDatabase.frequencies(for: satellite.noradId)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Manage Frequencies")
                    .font(.headline)
                Spacer()
                Button("Done") {
                    dismiss()
                }
            }
            .padding()

            Divider()

            VStack(alignment: .leading, spacing: 16) {
                // Satellite info
                HStack {
                    Image(systemName: satellite.category.icon)
                        .font(.title2)
                        .foregroundColor(satellite.category.color)
                    VStack(alignment: .leading) {
                        Text(satellite.name)
                            .font(.headline)
                        Text("NORAD ID: \(satellite.noradId)")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                }
                .padding(.horizontal)
                .padding(.top, 8)

                Divider()

                if frequencies.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.largeTitle)
                            .foregroundColor(.secondary)
                        Text("No frequencies configured")
                            .foregroundColor(.secondary)
                        Text("Add frequencies for this satellite to use them in tracking and recording")
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(frequencies) { freq in
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(freq.description)
                                        .font(.headline)

                                    HStack(spacing: 8) {
                                        Text(formatFrequency(freq.frequency))
                                            .font(.body.monospacedDigit())

                                        Text(freq.mode.rawValue)
                                            .font(.caption)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Color.blue.opacity(0.2))
                                            .cornerRadius(4)

                                        if freq.isUplink {
                                            Label("Uplink", systemImage: "arrow.up")
                                                .font(.caption)
                                                .foregroundColor(.orange)
                                        } else {
                                            Label("Downlink", systemImage: "arrow.down")
                                                .font(.caption)
                                                .foregroundColor(.green)
                                        }

                                        if let tone = freq.tone {
                                            Text("CTCSS: \(String(format: "%.1f", tone)) Hz")
                                                .font(.caption)
                                                .foregroundColor(.secondary)
                                        }
                                    }
                                }

                                Spacer()

                                Button {
                                    editingFrequency = freq
                                } label: {
                                    Image(systemName: "pencil.circle")
                                        .font(.title2)
                                }
                                .buttonStyle(.borderless)

                                Button {
                                    frequencyDatabase.removeFrequency(freq)
                                } label: {
                                    Image(systemName: "trash.circle")
                                        .font(.title2)
                                        .foregroundColor(.red)
                                }
                                .buttonStyle(.borderless)
                            }
                            .padding(.vertical, 4)
                        }
                    }
                    .listStyle(.inset)
                }

                Divider()

                HStack {
                    Spacer()
                    Button {
                        showAddFrequency = true
                    } label: {
                        Label("Add Frequency", systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding()
            }
        }
        .frame(width: 550, height: 450)
        .sheet(isPresented: $showAddFrequency) {
            SatelliteFrequencyEditorSheet(
                satellite: satellite,
                frequency: nil,
                frequencyDatabase: frequencyDatabase
            )
        }
        .sheet(item: $editingFrequency) { freq in
            SatelliteFrequencyEditorSheet(
                satellite: satellite,
                frequency: freq,
                frequencyDatabase: frequencyDatabase
            )
        }
    }

    private func formatFrequency(_ freq: Double) -> String {
        if freq >= 1_000_000_000 {
            return String(format: "%.6f GHz", freq / 1_000_000_000)
        } else {
            return String(format: "%.6f MHz", freq / 1_000_000)
        }
    }
}

// MARK: - Satellite Frequency Editor Sheet

struct SatelliteFrequencyEditorSheet: View {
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
                        Image(systemName: satellite.category.icon)
                            .foregroundColor(satellite.category.color)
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
                            TextField("e.g. Voice Downlink, APRS, Beacon", text: $description)
                                .textFieldStyle(.roundedBorder)
                        }

                        HStack {
                            Text("Frequency:")
                                .frame(width: 100, alignment: .trailing)
                            TextField("145.800000", text: $frequencyMHz)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 140)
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
                                Text("Downlink (receive)").tag(false)
                                Text("Uplink (transmit)").tag(true)
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 220)
                            Spacer()
                        }

                        HStack {
                            Text("CTCSS Tone:")
                                .frame(width: 100, alignment: .trailing)
                            TextField("67.0", text: $toneHz)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 80)
                            Text("Hz (optional, for FM)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }

                // Common tones helper
                if mode == .fm || mode == .fmn {
                    GroupBox("Common CTCSS Tones") {
                        HStack(spacing: 8) {
                            ForEach(["67.0", "71.9", "77.0", "88.5", "100.0"], id: \.self) { tone in
                                Button(tone) {
                                    toneHz = tone
                                }
                                .buttonStyle(.bordered)
                                .font(.caption)
                            }
                        }
                        .padding(.vertical, 4)
                    }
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
        .frame(width: 450, height: 450)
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
    SatelliteDatabaseView()
        .environmentObject(AppState())
        .environmentObject(SatelliteDatabase())
        .environmentObject(TLEManager())
        .environmentObject(FrequencyDatabase())
}
