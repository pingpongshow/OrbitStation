import SwiftUI

struct ContentView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var locationManager: LocationManager
    @EnvironmentObject var tleManager: TLEManager
    @EnvironmentObject var satelliteDatabase: SatelliteDatabase
    @EnvironmentObject var frequencyDatabase: FrequencyDatabase
    @EnvironmentObject var satelliteTracker: SatelliteTracker

    var body: some View {
        MainNavigationView()
            .onAppear {
                setupInitialData()
                satelliteTracker.configure(
                    appState: appState,
                    satelliteDatabase: satelliteDatabase,
                    locationManager: locationManager,
                    frequencyDatabase: frequencyDatabase
                )

                ensureDefaultSelection()
                satelliteTracker.start()
            }
            .onReceive(tleManager.$cachedTLEs) { tles in
                // Defer to avoid "Publishing changes from within view updates"
                DispatchQueue.main.async {
                    satelliteDatabase.applyTLEs(tles)
                }
            }
            .sheet(isPresented: $appState.showAddSatellite) {
                AddSatelliteSheet()
            }
    }

    private func setupInitialData() {
        locationManager.requestLocationPermission()

        Task {
            _ = await tleManager.loadCachedTLEs()

            if tleManager.shouldUpdateTLEs {
                await tleManager.updateAllTLEs()
            }
        }
    }

    private func ensureDefaultSelection() {
        guard !appState.didSeedTrackedSatellites else { return }

        // Defer state changes to avoid "Publishing changes from within view updates"
        DispatchQueue.main.async {
            guard appState.selectedSatellites.isEmpty else {
                if appState.activeSatellite == nil,
                   let firstId = appState.selectedSatellites.first,
                   let satellite = satelliteDatabase.satellites.first(where: { $0.id == firstId }) {
                    appState.activeSatellite = satellite
                }
                return
            }

            if let iss = satelliteDatabase.satellite(for: "25544") {
                appState.selectedSatellites.insert(iss.id)
                appState.activeSatellite = iss
                appState.didSeedTrackedSatellites = true
                return
            }

            if let first = satelliteDatabase.satellites.first {
                appState.selectedSatellites.insert(first.id)
                appState.activeSatellite = first
                appState.didSeedTrackedSatellites = true
            }
        }
    }
}

struct AddSatelliteSheet: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var satelliteDatabase: SatelliteDatabase
    @EnvironmentObject var tleManager: TLEManager
    @Environment(\.dismiss) var dismiss

    @State private var searchText = ""
    @State private var selectedCategory: SatelliteCategory = .amateur
    @State private var selectedTab = 0  // 0 = Browse, 1 = Add New

    // Add new satellite states
    @State private var noradIdInput = ""
    @State private var satelliteNameInput = ""
    @State private var newSatelliteCategory: SatelliteCategory = .other
    @State private var isSearching = false
    @State private var searchError: String?
    @State private var foundSatellite: (name: String, tle: TLE)?

    var filteredSatellites: [Satellite] {
        let categorySatellites = satelliteDatabase.satellites.filter { $0.category == selectedCategory }
        if searchText.isEmpty {
            return categorySatellites
        }
        return categorySatellites.filter {
            $0.name.localizedCaseInsensitiveContains(searchText) ||
            $0.noradId.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Add Satellite")
                    .font(.headline)
                Spacer()
                Button("Done") {
                    dismiss()
                }
            }
            .padding()

            Divider()

            // Tab picker
            Picker("Mode", selection: $selectedTab) {
                Text("Browse Database").tag(0)
                Text("Add by NORAD ID").tag(1)
            }
            .pickerStyle(.segmented)
            .padding()

            if selectedTab == 0 {
                // Browse existing satellites
                HStack {
                    Picker("Category", selection: $selectedCategory) {
                        ForEach(SatelliteCategory.allCases) { category in
                            Text(category.rawValue).tag(category)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 600)

                    Spacer()

                    TextField("Search...", text: $searchText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 200)
                }
                .padding(.horizontal)

                List(filteredSatellites) { satellite in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(satellite.name)
                                .font(.headline)
                            Text("NORAD: \(satellite.noradId)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }

                        Spacer()

                        if appState.selectedSatellites.contains(satellite.id) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.green)
                        }

                        Button(appState.selectedSatellites.contains(satellite.id) ? "Remove" : "Add") {
                            if appState.selectedSatellites.contains(satellite.id) {
                                appState.selectedSatellites.remove(satellite.id)
                            } else {
                                appState.selectedSatellites.insert(satellite.id)
                            }
                        }
                        .buttonStyle(.bordered)
                    }
                    .padding(.vertical, 4)
                }
            } else {
                // Add new satellite by NORAD ID
                VStack(spacing: 16) {
                    GroupBox("Search Celestrak") {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                TextField("NORAD ID (e.g., 25544)", text: $noradIdInput)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 200)

                                Button {
                                    searchSatellite()
                                } label: {
                                    if isSearching {
                                        ProgressView()
                                            .scaleEffect(0.7)
                                    } else {
                                        Label("Search", systemImage: "magnifyingglass")
                                    }
                                }
                                .buttonStyle(.bordered)
                                .disabled(noradIdInput.isEmpty || isSearching)
                            }

                            if let error = searchError {
                                Text(error)
                                    .foregroundColor(.red)
                                    .font(.caption)
                            }

                            if let found = foundSatellite {
                                HStack {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundColor(.green)
                                    Text("Found: \(found.name)")
                                        .fontWeight(.medium)
                                }

                                Text("Epoch: \(found.tle.epoch, format: .dateTime)")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    if foundSatellite != nil {
                        GroupBox("Satellite Details") {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    Text("Name:")
                                    TextField("Satellite name", text: $satelliteNameInput)
                                        .textFieldStyle(.roundedBorder)
                                }

                                HStack {
                                    Text("Category:")
                                    Picker("", selection: $newSatelliteCategory) {
                                        ForEach(SatelliteCategory.allCases) { category in
                                            Text(category.rawValue).tag(category)
                                        }
                                    }
                                    .frame(width: 200)
                                }

                                HStack {
                                    Spacer()
                                    Button {
                                        addSatellite()
                                    } label: {
                                        Label("Add to Database", systemImage: "plus.circle")
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .disabled(satelliteNameInput.isEmpty)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }

                    Spacer()

                    // Help text
                    GroupBox {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("How to find NORAD IDs:")
                                .font(.headline)
                            Text("• Visit celestrak.org or n2yo.com")
                                .font(.caption)
                            Text("• Search for your satellite")
                                .font(.caption)
                            Text("• The NORAD ID is a 5-digit catalog number")
                                .font(.caption)
                            Text("• Example: ISS = 25544, Hubble = 20580")
                                .font(.caption)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding()
            }
        }
        .frame(width: 700, height: 550)
    }

    private func searchSatellite() {
        let noradId = noradIdInput.trimmingCharacters(in: .whitespaces)
        guard !noradId.isEmpty else { return }

        // Check if already in database
        if satelliteDatabase.satellites.contains(where: { $0.noradId == noradId }) {
            searchError = "This satellite is already in your database"
            foundSatellite = nil
            return
        }

        isSearching = true
        searchError = nil
        foundSatellite = nil

        Task {
            do {
                let tle = try await tleManager.fetchTLE(for: noradId)

                // Try to extract name from TLE line 0 (if available) or use NORAD ID
                let name = "SAT-\(noradId)"

                await MainActor.run {
                    foundSatellite = (name: name, tle: tle)
                    satelliteNameInput = name
                    isSearching = false
                }
            } catch {
                await MainActor.run {
                    searchError = "Satellite not found. Check the NORAD ID and try again."
                    isSearching = false
                }
            }
        }
    }

    private func addSatellite() {
        guard let found = foundSatellite else { return }

        let noradId = noradIdInput.trimmingCharacters(in: .whitespaces)
        let satellite = Satellite(
            name: satelliteNameInput,
            noradId: noradId,
            category: newSatelliteCategory,
            tle: found.tle
        )

        satelliteDatabase.addSatellite(satellite)
        appState.selectedSatellites.insert(satellite.id)

        // Reset form
        noradIdInput = ""
        satelliteNameInput = ""
        foundSatellite = nil
        searchError = nil

        // Switch back to browse tab to show the new satellite
        selectedTab = 0
        selectedCategory = newSatelliteCategory
    }
}

#Preview {
    ContentView()
        .environmentObject(AppState())
        .environmentObject(SatelliteDatabase())
        .environmentObject(TLEManager())
        .environmentObject(LocationManager())
        .environmentObject(PassCalculator())
        .environmentObject(RotatorController())
        .environmentObject(CATController())
        .environmentObject(PassScheduler())
        .environmentObject(VoiceAlertManager())
        .environmentObject(FrequencyDatabase())
        .environmentObject(SatelliteTracker())
}
