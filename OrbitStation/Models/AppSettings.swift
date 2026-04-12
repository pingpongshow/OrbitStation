import Foundation
import SwiftUI

class AppSettings: ObservableObject {
    static let shared = AppSettings()

    // MARK: - General
    @AppStorage("autoUpdateTLE") var autoUpdateTLE = true
    @AppStorage("tleUpdateInterval") var tleUpdateInterval = 24 // hours
    @AppStorage("offlineMode") var offlineMode = false
    @AppStorage("defaultMinElevation") var defaultMinElevation = 10.0

    // MARK: - Location
    @AppStorage("locationSource") var locationSource = "manual"
    @AppStorage("manualLatitude") var manualLatitude = 0.0
    @AppStorage("manualLongitude") var manualLongitude = 0.0
    @AppStorage("manualAltitude") var manualAltitude = 0.0
    @AppStorage("stationName") var stationName = "Ground Station"

    // MARK: - Radio
    @AppStorage("catProtocol") var catProtocol = "hamlib"
    @AppStorage("catHost") var catHost = "localhost"
    @AppStorage("catPort") var catPort = 4532
    @AppStorage("catSerialPort") var catSerialPort = ""
    @AppStorage("catBaudRate") var catBaudRate = 9600
    @AppStorage("dopplerEnabled") var dopplerEnabled = true
    @AppStorage("correctUplink") var correctUplink = true
    @AppStorage("correctDownlink") var correctDownlink = true

    // MARK: - Rotator
    @AppStorage("rotatorProtocol") var rotatorProtocol = "rotctld"
    @AppStorage("rotatorHost") var rotatorHost = "localhost"
    @AppStorage("rotatorPort") var rotatorPort = 4533
    @AppStorage("rotatorSerialPort") var rotatorSerialPort = ""
    @AppStorage("rotatorBaudRate") var rotatorBaudRate = 9600
    @AppStorage("parkAzimuth") var parkAzimuth = 180.0
    @AppStorage("parkElevation") var parkElevation = 0.0

    // MARK: - SDR
    @AppStorage("sdrType") var sdrType = "rtlsdr"
    @AppStorage("rtlDeviceIndex") var rtlDeviceIndex = 0
    @AppStorage("plutoURI") var plutoURI = "ip:192.168.2.1"
    @AppStorage("sdrSampleRate") var sdrSampleRate = 2400000
    @AppStorage("sdrGain") var sdrGain = 30.0

    // MARK: - Recording
    @AppStorage("recordingPath") var recordingPath = ""
    @AppStorage("recordingFormat") var recordingFormat = "wav"
    @AppStorage("iqFormat") var iqFormat = "cf32"
    @AppStorage("autoNaming") var autoNaming = true
    @AppStorage("namingPattern") var namingPattern = "{satellite}_{date}_{time}"

    // MARK: - Alerts
    @AppStorage("voiceAlertsEnabled") var voiceAlertsEnabled = true
    @AppStorage("voiceIdentifier") var voiceIdentifier = "com.apple.voice.compact.en-US.Samantha"
    @AppStorage("speakingRate") var speakingRate = 0.5
    @AppStorage("alertOnAOS") var alertOnAOS = true
    @AppStorage("alertOnLOS") var alertOnLOS = true
    @AppStorage("alertBeforeAOS") var alertBeforeAOS = true
    @AppStorage("aosWarningMinutes") var aosWarningMinutes = 5

    private init() {
        // Set default recording path if empty
        if recordingPath.isEmpty {
            let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            recordingPath = documentsPath.appendingPathComponent("OrbitStation/Recordings").path
        }
    }

    func generateFilename(for satellite: Satellite, at date: Date = Date()) -> String {
        guard autoNaming else { return "recording" }

        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyy-MM-dd"
        let dateString = dateFormatter.string(from: date)

        let timeFormatter = DateFormatter()
        timeFormatter.dateFormat = "HHmmss"
        let timeString = timeFormatter.string(from: date)

        var filename = namingPattern
        filename = filename.replacingOccurrences(of: "{satellite}", with: satellite.name.replacingOccurrences(of: " ", with: "_"))
        filename = filename.replacingOccurrences(of: "{norad}", with: satellite.noradId)
        filename = filename.replacingOccurrences(of: "{date}", with: dateString)
        filename = filename.replacingOccurrences(of: "{time}", with: timeString)

        return filename
    }
}
