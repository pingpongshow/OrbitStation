import SwiftUI

@main
struct OrbitStationApp: App {
    @StateObject private var appState = AppState()
    @StateObject private var satelliteDatabase = SatelliteDatabase()
    @StateObject private var tleManager = TLEManager()
    @StateObject private var locationManager = LocationManager()
    @StateObject private var passCalculator = PassCalculator()
    @StateObject private var rotatorController = RotatorController()
    @StateObject private var catController = CATController()
    @StateObject private var passScheduler = PassScheduler()
    @StateObject private var voiceAlertManager = VoiceAlertManager()
    @StateObject private var frequencyDatabase = FrequencyDatabase()
    @StateObject private var satelliteTracker = SatelliteTracker()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(appState)
                .environmentObject(satelliteDatabase)
                .environmentObject(tleManager)
                .environmentObject(locationManager)
                .environmentObject(passCalculator)
                .environmentObject(rotatorController)
                .environmentObject(catController)
                .environmentObject(passScheduler)
                .environmentObject(voiceAlertManager)
                .environmentObject(frequencyDatabase)
                .environmentObject(satelliteTracker)
                .frame(minWidth: 1200, minHeight: 800)
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings...") {
                    appState.showSettings = true
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            CommandMenu("Satellite") {
                Button("Update TLE Data") {
                    Task {
                        await tleManager.updateAllTLEs()
                    }
                }
                .keyboardShortcut("u", modifiers: [.command, .shift])

                Divider()

                Button("Add Satellite...") {
                    appState.showAddSatellite = true
                }
                .keyboardShortcut("n", modifiers: .command)
            }
            CommandMenu("Tracking") {
                Button("Start Tracking") {
                    appState.isTracking = true
                }
                .keyboardShortcut("t", modifiers: .command)
                .disabled(appState.isTracking)

                Button("Stop Tracking") {
                    appState.isTracking = false
                }
                .keyboardShortcut("t", modifiers: [.command, .shift])
                .disabled(!appState.isTracking)

                Divider()

                Button("Center on Ground Station") {
                    appState.centerOnGroundStation = true
                }
                .keyboardShortcut("g", modifiers: .command)
            }
            CommandMenu("Recording") {
                Button("Start Recording") {
                    appState.isRecording = true
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(appState.isRecording)

                Button("Stop Recording") {
                    appState.isRecording = false
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(!appState.isRecording)
            }
        }

        Settings {
            SettingsView()
                .environmentObject(appState)
                .environmentObject(locationManager)
                .environmentObject(rotatorController)
                .environmentObject(catController)
                .environmentObject(voiceAlertManager)
        }
    }
}

class AppState: ObservableObject {
    @Published var showSettings = false
    @Published var showAddSatellite = false
    @Published var isTracking = false
    @Published var isRecording = false
    @Published var centerOnGroundStation = false
    @Published var selectedTab: NavigationTab = .tracking
    @Published var selectedSatellites: Set<UUID> = [] {
        didSet {
            persistSelectedSatellites()
        }
    }
    @Published var activeSatellite: Satellite?

    @AppStorage("trackedSatellites") private var trackedSatellitesStorage: Data = Data()
    @AppStorage("didSeedTrackedSatellites") var didSeedTrackedSatellites = false

    @AppStorage("recordingFormat") var recordingFormat: RecordingFormat = .wav
    @AppStorage("iqFormat") var iqFormat: IQFormat = .cf32
    @AppStorage("recordingPath") var recordingPath: String = ""
    @AppStorage("autoNaming") var autoNaming: Bool = true

    init() {
        selectedSatellites = loadSelectedSatellites()
        if recordingPath.isEmpty {
            let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            recordingPath = documentsPath.appendingPathComponent("OrbitStation/Recordings").path
        }
    }

    private func loadSelectedSatellites() -> Set<UUID> {
        guard !trackedSatellitesStorage.isEmpty,
              let ids = try? JSONDecoder().decode([UUID].self, from: trackedSatellitesStorage) else {
            return []
        }
        return Set(ids)
    }

    private func persistSelectedSatellites() {
        if let data = try? JSONEncoder().encode(Array(selectedSatellites)) {
            trackedSatellitesStorage = data
        }
    }
}

enum NavigationTab: String, CaseIterable, Identifiable {
    case tracking = "Tracking"
    case passes = "Passes"
    case satellites = "Satellites"
    case radio = "Radio"
    case rotator = "Rotator"
    case sdr = "SDR"
    case recordings = "Recordings"
    case scheduler = "Scheduler"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .tracking: return "globe"
        case .passes: return "calendar"
        case .satellites: return "antenna.radiowaves.left.and.right"
        case .radio: return "radio"
        case .rotator: return "arrow.up.and.down.and.arrow.left.and.right"
        case .sdr: return "waveform"
        case .recordings: return "recordingtape"
        case .scheduler: return "clock"
        }
    }
}

enum RecordingFormat: String, CaseIterable, Identifiable, Codable {
    case wav = "WAV"
    case flac = "FLAC"

    var id: String { rawValue }
}

enum IQFormat: String, CaseIterable, Identifiable {
    case cf32 = "CF32 (Complex Float 32)"
    case cs16 = "CS16 (Complex Signed 16)"
    case cu8 = "CU8 (Complex Unsigned 8)"

    var id: String { rawValue }

    var fileExtension: String {
        switch self {
        case .cf32: return "cf32"
        case .cs16: return "cs16"
        case .cu8: return "cu8"
        }
    }
}
