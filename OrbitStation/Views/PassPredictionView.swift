import SwiftUI

struct PassPredictionView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var satelliteDatabase: SatelliteDatabase
    @EnvironmentObject var passCalculator: PassCalculator
    @EnvironmentObject var locationManager: LocationManager

    @State private var selectedTimeRange: TimeRange = .next24Hours
    @State private var minimumElevation: Double = 10
    @State private var selectedPass: Pass?
    @State private var isCalculating = false

    var trackedSatellites: [Satellite] {
        satelliteDatabase.satellites.filter { appState.selectedSatellites.contains($0.id) }
    }

    var filteredPasses: [Pass] {
        passCalculator.passes
            .filter { $0.maxElevation >= minimumElevation }
            .sorted { $0.aos < $1.aos }
    }

    var body: some View {
        HSplitView {
            // Pass list
            VStack(spacing: 0) {
                // Controls
                HStack {
                    Picker("Time Range", selection: $selectedTimeRange) {
                        ForEach(TimeRange.allCases) { range in
                            Text(range.rawValue).tag(range)
                        }
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: 400)

                    Spacer()

                    HStack {
                        Text("Min El:")
                        Slider(value: $minimumElevation, in: 0...45, step: 5)
                            .frame(width: 100)
                        Text("\(Int(minimumElevation))°")
                            .monospacedDigit()
                            .frame(width: 30)
                    }

                    Button {
                        calculatePasses()
                    } label: {
                        Label("Calculate", systemImage: "arrow.clockwise")
                    }
                    .disabled(isCalculating || trackedSatellites.isEmpty)
                }
                .padding()

                Divider()

                if isCalculating {
                    ProgressView("Calculating passes...")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if filteredPasses.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "antenna.radiowaves.left.and.right")
                            .font(.largeTitle)
                            .foregroundColor(.secondary)
                        Text("No passes found")
                            .foregroundColor(.secondary)
                        if trackedSatellites.isEmpty {
                            Text("Add satellites to track first")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List(filteredPasses, selection: $selectedPass) { pass in
                        PassRow(pass: pass)
                            .tag(pass)
                    }
                    .listStyle(.inset)
                }
            }
            .frame(minWidth: 400)

            // Pass details
            VStack {
                if let pass = selectedPass {
                    PassDetailView(pass: pass)
                } else {
                    Text("Select a pass to view details")
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 350)
        }
        .onAppear {
            if passCalculator.passes.isEmpty && !trackedSatellites.isEmpty {
                calculatePasses()
            }
        }
        .onChange(of: selectedTimeRange) { _, _ in
            calculatePasses()
        }
        .onChange(of: appState.selectedSatellites) { _, _ in
            // Recalculate passes when satellite selection changes
            DispatchQueue.main.async {
                calculatePasses()
            }
        }
        .onChange(of: satelliteDatabase.updateVersion) { _, _ in
            // Recalculate when TLE data is updated
            DispatchQueue.main.async {
                if passCalculator.passes.isEmpty && !trackedSatellites.isEmpty {
                    calculatePasses()
                }
            }
        }
    }

    private func calculatePasses() {
        guard let location = locationManager.currentLocation else { return }
        guard !trackedSatellites.isEmpty else { return }

        isCalculating = true
        Task {
            await passCalculator.calculatePasses(
                for: trackedSatellites,
                from: location,
                duration: selectedTimeRange.duration
            )
            await MainActor.run {
                isCalculating = false
            }
        }
    }
}

struct PassRow: View {
    let pass: Pass

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(pass.satelliteName)
                        .font(.headline)

                    Spacer()

                    PassQualityBadge(elevation: pass.maxElevation)
                }

                HStack(spacing: 16) {
                    VStack(alignment: .leading) {
                        Text("AOS")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        Text(pass.aos, format: .dateTime.hour().minute())
                            .font(.caption.monospacedDigit())
                    }

                    VStack(alignment: .leading) {
                        Text("MAX")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        Text(pass.maxTime, format: .dateTime.hour().minute())
                            .font(.caption.monospacedDigit())
                    }

                    VStack(alignment: .leading) {
                        Text("LOS")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        Text(pass.los, format: .dateTime.hour().minute())
                            .font(.caption.monospacedDigit())
                    }

                    Spacer()

                    VStack(alignment: .trailing) {
                        Text("Max El")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        Text(String(format: "%.1f°", pass.maxElevation))
                            .font(.caption.monospacedDigit())
                    }

                    VStack(alignment: .trailing) {
                        Text("Duration")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        Text(formatDuration(pass.duration))
                            .font(.caption.monospacedDigit())
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func formatDuration(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds) / 60
        let secs = Int(seconds) % 60
        return String(format: "%d:%02d", minutes, secs)
    }
}

struct PassQualityBadge: View {
    let elevation: Double

    var quality: (String, Color) {
        if elevation >= 60 {
            return ("Excellent", .green)
        } else if elevation >= 40 {
            return ("Good", .blue)
        } else if elevation >= 20 {
            return ("Fair", .yellow)
        } else {
            return ("Low", .gray)
        }
    }

    var body: some View {
        Text(quality.0)
            .font(.caption2)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(quality.1.opacity(0.2))
            .foregroundColor(quality.1)
            .cornerRadius(4)
    }
}

struct PassDetailView: View {
    let pass: Pass
    @EnvironmentObject var passScheduler: PassScheduler
    @EnvironmentObject var appState: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Header
                HStack {
                    VStack(alignment: .leading) {
                        Text(pass.satelliteName)
                            .font(.title2)
                            .fontWeight(.semibold)
                        Text(pass.aos, format: .dateTime.month().day().hour().minute())
                            .foregroundColor(.secondary)
                    }

                    Spacer()

                    PassQualityBadge(elevation: pass.maxElevation)
                }

                Divider()

                // Timeline
                GroupBox("Pass Timeline") {
                    Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 12) {
                        GridRow {
                            Text("AOS (Rise)")
                                .foregroundColor(.secondary)
                            Text(pass.aos, format: .dateTime.hour().minute().second())
                                .monospacedDigit()
                            Text(String(format: "Az: %.1f°", pass.aosAzimuth))
                                .monospacedDigit()
                                .foregroundColor(.secondary)
                        }

                        GridRow {
                            Text("MAX (Peak)")
                                .foregroundColor(.secondary)
                            Text(pass.maxTime, format: .dateTime.hour().minute().second())
                                .monospacedDigit()
                            Text(String(format: "El: %.1f° Az: %.1f°", pass.maxElevation, pass.maxAzimuth))
                                .monospacedDigit()
                                .foregroundColor(.secondary)
                        }

                        GridRow {
                            Text("LOS (Set)")
                                .foregroundColor(.secondary)
                            Text(pass.los, format: .dateTime.hour().minute().second())
                                .monospacedDigit()
                            Text(String(format: "Az: %.1f°", pass.losAzimuth))
                                .monospacedDigit()
                                .foregroundColor(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                }

                // Polar plot showing the pass track
                GroupBox("Sky Track") {
                    PassPolarPlotView(pass: pass)
                        .frame(height: 200)
                }

                // Actions
                GroupBox("Actions") {
                    VStack(spacing: 12) {
                        Button {
                            passScheduler.scheduleRecording(for: pass)
                        } label: {
                            Label("Schedule Recording", systemImage: "record.circle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)

                        Button {
                            // Add to calendar (future feature)
                        } label: {
                            Label("Add to Calendar", systemImage: "calendar.badge.plus")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .disabled(true)
                    }
                    .padding(.vertical, 4)
                }
            }
            .padding()
        }
    }
}

enum TimeRange: String, CaseIterable, Identifiable {
    case next6Hours = "6 Hours"
    case next12Hours = "12 Hours"
    case next24Hours = "24 Hours"
    case next48Hours = "48 Hours"
    case nextWeek = "1 Week"

    var id: String { rawValue }

    var duration: TimeInterval {
        switch self {
        case .next6Hours: return 6 * 3600
        case .next12Hours: return 12 * 3600
        case .next24Hours: return 24 * 3600
        case .next48Hours: return 48 * 3600
        case .nextWeek: return 7 * 24 * 3600
        }
    }
}

#Preview {
    PassPredictionView()
        .environmentObject(AppState())
        .environmentObject(SatelliteDatabase())
        .environmentObject(PassCalculator())
        .environmentObject(LocationManager())
        .environmentObject(PassScheduler())
}
