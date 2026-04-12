import SwiftUI

struct FrequencyDatabaseView: View {
    @EnvironmentObject var frequencyDatabase: FrequencyDatabase
    @EnvironmentObject var satelliteDatabase: SatelliteDatabase

    @State private var searchText = ""
    @State private var selectedMode: RadioMode? = nil
    @State private var showUplinkOnly = false
    @State private var showDownlinkOnly = false
    @State private var selectedFrequency: UUID?

    var filteredFrequencies: [SatelliteFrequency] {
        var result = frequencyDatabase.allFrequencies

        if !searchText.isEmpty {
            result = result.filter {
                $0.description.localizedCaseInsensitiveContains(searchText) ||
                $0.satelliteName.localizedCaseInsensitiveContains(searchText)
            }
        }

        if let mode = selectedMode {
            result = result.filter { $0.mode == mode }
        }

        if showUplinkOnly {
            result = result.filter { $0.isUplink }
        }

        if showDownlinkOnly {
            result = result.filter { !$0.isUplink }
        }

        return result.sorted { $0.frequency < $1.frequency }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Toolbar
            HStack {
                TextField("Search frequencies...", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)

                Picker("Mode", selection: $selectedMode) {
                    Text("All Modes").tag(nil as RadioMode?)
                    ForEach(RadioMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode as RadioMode?)
                    }
                }
                .frame(width: 120)

                Toggle("Uplink", isOn: $showUplinkOnly)
                    .onChange(of: showUplinkOnly) { _, newValue in
                        if newValue { showDownlinkOnly = false }
                    }

                Toggle("Downlink", isOn: $showDownlinkOnly)
                    .onChange(of: showDownlinkOnly) { _, newValue in
                        if newValue { showUplinkOnly = false }
                    }

                Spacer()

                Button {
                    // Add new frequency
                } label: {
                    Label("Add Frequency", systemImage: "plus")
                }
                .buttonStyle(.bordered)
            }
            .padding()

            Divider()

            // Frequency table
            Table(filteredFrequencies, selection: $selectedFrequency) {
                TableColumn("Satellite") { freq in
                    Text(freq.satelliteName)
                }
                .width(min: 100, ideal: 150)

                TableColumn("Frequency") { freq in
                    Text(formatFrequency(freq.frequency))
                        .monospacedDigit()
                }
                .width(min: 100, ideal: 120)

                TableColumn("Mode") { freq in
                    Text(freq.mode.rawValue)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.blue.opacity(0.2))
                        .cornerRadius(4)
                }
                .width(60)

                TableColumn("Direction") { freq in
                    HStack {
                        if freq.isUplink {
                            Image(systemName: "arrow.up")
                                .foregroundColor(.orange)
                            Text("Uplink")
                        } else {
                            Image(systemName: "arrow.down")
                                .foregroundColor(.green)
                            Text("Downlink")
                        }
                    }
                    .font(.caption)
                }
                .width(80)

                TableColumn("Description") { freq in
                    Text(freq.description)
                        .foregroundColor(.secondary)
                }
                .width(min: 150, ideal: 250)

                TableColumn("Tone") { freq in
                    if let tone = freq.tone {
                        Text(String(format: "%.1f Hz", tone))
                            .font(.caption)
                            .monospacedDigit()
                    } else {
                        Text("-")
                            .foregroundColor(.secondary)
                    }
                }
                .width(70)
            }

            // Status bar
            HStack {
                Text("\(filteredFrequencies.count) frequencies")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Spacer()
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(Color(NSColor.controlBackgroundColor))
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

#Preview {
    FrequencyDatabaseView()
        .environmentObject(FrequencyDatabase())
        .environmentObject(SatelliteDatabase())
}
