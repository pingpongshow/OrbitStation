import SwiftUI

struct MainNavigationView: View {
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var locationManager: LocationManager
    @EnvironmentObject var passCalculator: PassCalculator
    @EnvironmentObject var rotatorController: RotatorController
    @EnvironmentObject var catController: CATController

    var body: some View {
        NavigationSplitView {
            SidebarView()
        } detail: {
            DetailView()
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                toolbarItems
            }
        }
    }

    @ViewBuilder
    private var toolbarItems: some View {
        HStack(spacing: 12) {
            // Location indicator
            HStack(spacing: 4) {
                Image(systemName: locationManager.hasLocation ? "location.fill" : "location.slash")
                    .foregroundColor(locationManager.hasLocation ? .green : .red)
                if let location = locationManager.currentLocation {
                    Text(String(format: "%.2f°, %.2f°", location.latitude, location.longitude))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Divider()

            // Rotator status
            HStack(spacing: 4) {
                Circle()
                    .fill(rotatorController.isConnected ? Color.green : Color.red)
                    .frame(width: 8, height: 8)
                Text("Rotator")
                    .font(.caption)
                if rotatorController.isConnected {
                    Text(String(format: "Az: %.1f° El: %.1f°", rotatorController.currentAzimuth, rotatorController.currentElevation))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Divider()

            // Radio status
            HStack(spacing: 4) {
                Circle()
                    .fill(catController.isConnected ? Color.green : Color.red)
                    .frame(width: 8, height: 8)
                Text("Radio")
                    .font(.caption)
                if catController.isConnected {
                    Text(catController.formattedFrequency)
                        .font(.caption.monospacedDigit())
                        .foregroundColor(.secondary)
                }
            }

            Divider()

            // Tracking toggle
            Button {
                appState.isTracking.toggle()
            } label: {
                Label(appState.isTracking ? "Stop" : "Track",
                      systemImage: appState.isTracking ? "stop.fill" : "play.fill")
            }
            .buttonStyle(.bordered)
            .tint(appState.isTracking ? .red : .green)

            // Recording toggle
            Button {
                appState.isRecording.toggle()
            } label: {
                Label(appState.isRecording ? "Stop Rec" : "Record",
                      systemImage: appState.isRecording ? "stop.circle.fill" : "record.circle")
            }
            .buttonStyle(.bordered)
            .tint(appState.isRecording ? .red : .orange)
        }
    }
}

struct SidebarView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        List(NavigationTab.allCases, selection: $appState.selectedTab) { tab in
            NavigationLink(value: tab) {
                Label(tab.rawValue, systemImage: tab.icon)
            }
        }
        .listStyle(.sidebar)
        .frame(minWidth: 180)
        .navigationTitle("OrbitStation")
    }
}

struct DetailView: View {
    @EnvironmentObject var appState: AppState

    var body: some View {
        switch appState.selectedTab {
        case .tracking:
            SatelliteTrackingView()
        case .passes:
            PassPredictionView()
        case .satellites:
            SatelliteDatabaseView()
        case .radio:
            RadioControlView()
        case .rotator:
            RotatorControlView()
        case .sdr:
            SDRView()
        case .recordings:
            RecordingsView()
        case .scheduler:
            SchedulerView()
        }
    }
}

#Preview {
    MainNavigationView()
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
}
