import Foundation
import UserNotifications

class PassScheduler: ObservableObject {
    @Published var scheduledPasses: [ScheduledPass] = []
    @Published var currentRecording: ScheduledPass?
    @Published var recordingError: String?
    @Published var lastRecordingURL: URL?

    private var timer: Timer?
    private let storageURL: URL

    // Recording controllers
    private var audioRecorder: AudioRecorder?
    private var iqRecorder: IQRecorder?
    private var activeSDRController: Any?  // RTLSDRController or PlutoSDRController

    // Settings reference
    private let settings = AppSettings.shared

    // Callback for SDR sample data
    var sdrSampleCallback: (([UInt8]) -> Void)?

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let appDirectory = appSupport.appendingPathComponent("OrbitStation")
        storageURL = appDirectory.appendingPathComponent("scheduled_passes.json")

        try? FileManager.default.createDirectory(at: appDirectory, withIntermediateDirectories: true)

        // Initialize recorders
        audioRecorder = AudioRecorder(settings: settings)
        iqRecorder = IQRecorder(settings: settings)

        loadScheduledPasses()
        startMonitoring()
        requestNotificationPermission()

        // Setup SDR sample callback for IQ recording
        sdrSampleCallback = { [weak self] samples in
            self?.iqRecorder?.writeSamples(samples)
        }
    }

    deinit {
        timer?.invalidate()
        // Stop any active recording
        _ = audioRecorder?.stopRecording()
        _ = iqRecorder?.stopRecording()
    }

    func scheduleRecording(for pass: Pass, frequency: Double? = nil) {
        let scheduled = ScheduledPass(pass: pass, frequency: frequency)
        scheduledPasses.append(scheduled)
        scheduledPasses.sort { $0.pass.aos < $1.pass.aos }
        saveScheduledPasses()
        scheduleNotification(for: scheduled)
    }

    func removeScheduledPass(_ scheduled: ScheduledPass) {
        scheduledPasses.removeAll { $0.id == scheduled.id }
        saveScheduledPasses()
        cancelNotification(for: scheduled)
    }

    func updateScheduledPass(_ scheduled: ScheduledPass) {
        if let index = scheduledPasses.firstIndex(where: { $0.id == scheduled.id }) {
            scheduledPasses[index] = scheduled
            saveScheduledPasses()
        }
    }

    private func startMonitoring() {
        timer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            self?.checkScheduledPasses()
        }
    }

    private func checkScheduledPasses() {
        let now = Date()

        for index in scheduledPasses.indices {
            var scheduled = scheduledPasses[index]

            switch scheduled.status {
            case .pending:
                if now >= scheduled.scheduledStart {
                    scheduled.status = .inProgress
                    scheduledPasses[index] = scheduled
                    startRecording(for: scheduled)
                }
            case .inProgress:
                if now >= scheduled.scheduledEnd {
                    scheduled.status = .completed
                    scheduledPasses[index] = scheduled
                    stopRecording(for: scheduled)
                }
            default:
                break
            }
        }

        // Clean up old completed/failed passes (keep for 24 hours)
        let cutoff = Date().addingTimeInterval(-24 * 3600)
        scheduledPasses.removeAll { pass in
            (pass.status == .completed || pass.status == .failed || pass.status == .cancelled) &&
            pass.pass.los < cutoff
        }

        saveScheduledPasses()
    }

    private func startRecording(for scheduled: ScheduledPass) {
        currentRecording = scheduled
        recordingError = nil

        // Create a temporary satellite for filename generation
        let satellite = Satellite(
            name: scheduled.pass.satelliteName,
            noradId: "00000",
            category: .other
        )

        do {
            // Determine recording type based on format
            switch scheduled.recordingFormat {
            case .wav, .flac:
                // Audio recording from radio/sound card
                try audioRecorder?.startRecording(satellite: satellite, format: scheduled.recordingFormat)
                print("Started audio recording for \(scheduled.pass.satelliteName)")

            default:
                // IQ recording from SDR - need to determine IQ format
                let iqFormat = IQFormat(rawValue: settings.iqFormat) ?? .cf32
                try iqRecorder?.startRecording(
                    satellite: satellite,
                    sampleRate: settings.sdrSampleRate,
                    format: iqFormat
                )
                print("Started IQ recording for \(scheduled.pass.satelliteName)")

                // Start SDR if configured
                startSDRForRecording(frequency: scheduled.frequency)
            }
        } catch {
            print("Failed to start recording: \(error)")
            recordingError = error.localizedDescription

            // Update status to failed
            if let index = scheduledPasses.firstIndex(where: { $0.id == scheduled.id }) {
                scheduledPasses[index].status = .failed
            }
        }

        // Notify other components
        NotificationCenter.default.post(
            name: .startScheduledRecording,
            object: scheduled
        )
    }

    private func stopRecording(for scheduled: ScheduledPass) {
        var recordedURL: URL?

        // Stop the appropriate recorder
        switch scheduled.recordingFormat {
        case .wav, .flac:
            recordedURL = audioRecorder?.stopRecording()
        default:
            recordedURL = iqRecorder?.stopRecording()
            stopSDRForRecording()
        }

        if let url = recordedURL {
            lastRecordingURL = url
            print("Recording saved to: \(url.path)")

            // Write metadata file
            writeRecordingMetadata(for: scheduled, url: url)
        }

        if currentRecording?.id == scheduled.id {
            currentRecording = nil
        }

        // Notify other components
        NotificationCenter.default.post(
            name: .stopScheduledRecording,
            object: scheduled,
            userInfo: ["url": recordedURL as Any]
        )
    }

    private func startSDRForRecording(frequency: Double?) {
        guard let freq = frequency else { return }

        // Start the configured SDR
        switch settings.sdrType {
        case "rtlsdr":
            let rtlsdr = RTLSDRController()
            rtlsdr.sampleCallback = sdrSampleCallback
            rtlsdr.connect()
            rtlsdr.setFrequency(freq)
            rtlsdr.setSampleRate(Double(settings.sdrSampleRate))
            rtlsdr.setGain(settings.sdrGain)
            rtlsdr.startStreaming()
            activeSDRController = rtlsdr

        case "plutosdr":
            let plutosdr = PlutoSDRController()
            plutosdr.sampleCallback = { [weak self] samples in
                // Convert Float samples to UInt8 for IQ recorder
                let uint8Samples = samples.map { sample -> UInt8 in
                    let clamped = max(-1.0, min(1.0, sample))
                    return UInt8((clamped + 1.0) * 127.5)
                }
                self?.iqRecorder?.writeSamples(uint8Samples)
            }
            plutosdr.connect(uri: settings.plutoURI)
            plutosdr.setFrequency(freq)
            plutosdr.setSampleRate(Double(settings.sdrSampleRate))
            plutosdr.setGain(settings.sdrGain)
            plutosdr.startStreaming()
            activeSDRController = plutosdr

        default:
            break
        }
    }

    private func stopSDRForRecording() {
        if let rtlsdr = activeSDRController as? RTLSDRController {
            rtlsdr.stopStreaming()
            rtlsdr.disconnect()
        } else if let plutosdr = activeSDRController as? PlutoSDRController {
            plutosdr.stopStreaming()
            plutosdr.disconnect()
        }
        activeSDRController = nil
    }

    private func writeRecordingMetadata(for scheduled: ScheduledPass, url: URL) {
        let metadataURL = url.deletingPathExtension().appendingPathExtension("meta.json")

        let metadata: [String: Any] = [
            "satelliteName": scheduled.pass.satelliteName,
            "satelliteId": scheduled.pass.satelliteId.uuidString,
            "frequency": scheduled.frequency ?? 0,
            "format": scheduled.recordingFormat.rawValue,
            "startTime": ISO8601DateFormatter().string(from: scheduled.scheduledStart),
            "endTime": ISO8601DateFormatter().string(from: scheduled.scheduledEnd),
            "passAOS": ISO8601DateFormatter().string(from: scheduled.pass.aos),
            "passLOS": ISO8601DateFormatter().string(from: scheduled.pass.los),
            "maxElevation": scheduled.pass.maxElevation,
            "aosAzimuth": scheduled.pass.aosAzimuth,
            "losAzimuth": scheduled.pass.losAzimuth,
            "dopplerCorrection": scheduled.dopplerCorrection,
            "rotatorTracking": scheduled.rotatorTracking,
            "groundStation": [
                "latitude": settings.manualLatitude,
                "longitude": settings.manualLongitude,
                "altitude": settings.manualAltitude,
                "name": settings.stationName
            ]
        ]

        if let data = try? JSONSerialization.data(withJSONObject: metadata, options: .prettyPrinted) {
            try? data.write(to: metadataURL)
        }
    }

    // MARK: - Public Recording Control

    /// Manually start recording for a scheduled pass (for testing or manual trigger)
    func manualStartRecording(for scheduled: ScheduledPass) {
        guard currentRecording == nil else {
            recordingError = "A recording is already in progress"
            return
        }

        if let index = scheduledPasses.firstIndex(where: { $0.id == scheduled.id }) {
            scheduledPasses[index].status = .inProgress
        }
        startRecording(for: scheduled)
    }

    /// Manually stop the current recording
    func manualStopRecording() {
        guard let recording = currentRecording else { return }

        if let index = scheduledPasses.firstIndex(where: { $0.id == recording.id }) {
            scheduledPasses[index].status = .completed
        }
        stopRecording(for: recording)
        saveScheduledPasses()
    }

    /// Check if recording is active
    var isRecording: Bool {
        return currentRecording != nil
    }

    /// Get current recording duration
    var currentRecordingDuration: TimeInterval {
        if let audioRec = audioRecorder, audioRec.isRecording {
            return audioRec.recordingDuration
        }
        if let iqRec = iqRecorder, iqRec.isRecording {
            return iqRec.recordingDuration
        }
        return 0
    }

    /// Get current recording level (audio only)
    var currentAudioLevel: Float {
        return audioRecorder?.audioLevel ?? 0
    }

    private func loadScheduledPasses() {
        guard FileManager.default.fileExists(atPath: storageURL.path) else { return }

        do {
            let data = try Data(contentsOf: storageURL)
            let decoder = JSONDecoder()
            scheduledPasses = try decoder.decode([ScheduledPass].self, from: data)
        } catch {
            print("Failed to load scheduled passes: \(error)")
        }
    }

    private func saveScheduledPasses() {
        do {
            let encoder = JSONEncoder()
            let data = try encoder.encode(scheduledPasses)
            try data.write(to: storageURL)
        } catch {
            print("Failed to save scheduled passes: \(error)")
        }
    }

    // MARK: - Notifications

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, error in
            if let error = error {
                print("Notification permission error: \(error)")
            }
        }
    }

    private func scheduleNotification(for scheduled: ScheduledPass) {
        let content = UNMutableNotificationContent()
        content.title = "Satellite Pass Starting"
        content.body = "\(scheduled.pass.satelliteName) pass starting. Max elevation: \(String(format: "%.0f°", scheduled.pass.maxElevation))"
        content.sound = .default

        let triggerDate = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: scheduled.scheduledStart.addingTimeInterval(-60)  // 1 minute warning
        )
        let trigger = UNCalendarNotificationTrigger(dateMatching: triggerDate, repeats: false)

        let request = UNNotificationRequest(
            identifier: scheduled.id.uuidString,
            content: content,
            trigger: trigger
        )

        UNUserNotificationCenter.current().add(request)
    }

    private func cancelNotification(for scheduled: ScheduledPass) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(
            withIdentifiers: [scheduled.id.uuidString]
        )
    }
}

extension Notification.Name {
    static let startScheduledRecording = Notification.Name("startScheduledRecording")
    static let stopScheduledRecording = Notification.Name("stopScheduledRecording")
}
