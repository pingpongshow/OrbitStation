import Foundation
import AVFoundation

class VoiceAlertManager: ObservableObject {
    @Published var isEnabled: Bool = true
    @Published var voiceIdentifier: String = "com.apple.voice.compact.en-US.Samantha"
    @Published var speakingRate: Float = 0.5

    private let synthesizer = AVSpeechSynthesizer()
    private var pendingAlerts: [ScheduledAlert] = []
    private var alertTimer: Timer?

    init() {
        loadSettings()
        startAlertMonitoring()

        // Listen for pass events
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePassEvent(_:)),
            name: .satelliteAOS,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePassEvent(_:)),
            name: .satelliteLOS,
            object: nil
        )
    }

    deinit {
        alertTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    func speak(_ text: String) {
        guard isEnabled else { return }

        let utterance = AVSpeechUtterance(string: text)

        if let voice = AVSpeechSynthesisVoice(identifier: voiceIdentifier) {
            utterance.voice = voice
        } else {
            utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
        }

        utterance.rate = speakingRate
        utterance.pitchMultiplier = 1.0
        utterance.volume = 1.0

        synthesizer.speak(utterance)
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
    }

    func scheduleAlert(for pass: Pass, type: AlertType, time: Date) {
        let alert = ScheduledAlert(
            id: UUID(),
            passId: pass.id,
            satelliteName: pass.satelliteName,
            type: type,
            scheduledTime: time
        )
        pendingAlerts.append(alert)
        pendingAlerts.sort { $0.scheduledTime < $1.scheduledTime }
    }

    func cancelAlerts(for passId: UUID) {
        pendingAlerts.removeAll { $0.passId == passId }
    }

    private func startAlertMonitoring() {
        alertTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.checkPendingAlerts()
        }
    }

    private func checkPendingAlerts() {
        let now = Date()

        while let firstAlert = pendingAlerts.first, firstAlert.scheduledTime <= now {
            pendingAlerts.removeFirst()
            triggerAlert(firstAlert)
        }
    }

    private func triggerAlert(_ alert: ScheduledAlert) {
        let message: String

        switch alert.type {
        case .aosWarning(let minutes):
            message = "\(alert.satelliteName) will rise in \(minutes) minutes."
        case .aos:
            message = "\(alert.satelliteName) is now above the horizon."
        case .maxElevation:
            message = "\(alert.satelliteName) is at maximum elevation."
        case .los:
            message = "\(alert.satelliteName) has set below the horizon."
        case .custom(let text):
            message = text
        }

        speak(message)
    }

    @objc private func handlePassEvent(_ notification: Notification) {
        guard isEnabled else { return }

        if notification.name == .satelliteAOS {
            if let pass = notification.object as? Pass {
                speak("\(pass.satelliteName) AOS. Azimuth \(Int(pass.aosAzimuth)) degrees.")
            }
        } else if notification.name == .satelliteLOS {
            if let pass = notification.object as? Pass {
                speak("\(pass.satelliteName) LOS.")
            }
        }
    }

    // Voice announcement for satellite tracking
    func announcePosition(satellite: Satellite, position: SatellitePosition) {
        guard isEnabled else { return }

        let azimuth = Int(position.azimuth)
        let elevation = Int(position.elevation)

        speak("\(satellite.name). Azimuth \(azimuth). Elevation \(elevation).")
    }

    func announcePassStart(satellite: Satellite, pass: Pass) {
        guard isEnabled else { return }

        let duration = Int(pass.duration / 60)
        let maxEl = Int(pass.maxElevation)

        speak("\(satellite.name) pass beginning. Duration \(duration) minutes. Maximum elevation \(maxEl) degrees.")
    }

    func announcePassEnd(satellite: Satellite) {
        guard isEnabled else { return }
        speak("\(satellite.name) pass complete.")
    }

    private func loadSettings() {
        if let enabled = UserDefaults.standard.object(forKey: "voiceAlertsEnabled") as? Bool {
            isEnabled = enabled
        }
        if let voice = UserDefaults.standard.string(forKey: "voiceIdentifier") {
            voiceIdentifier = voice
        }
        if let rate = UserDefaults.standard.object(forKey: "speakingRate") as? Float {
            speakingRate = rate
        }
    }

    // Get available voices
    static var availableVoices: [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix("en") }
    }
}

struct ScheduledAlert {
    let id: UUID
    let passId: UUID
    let satelliteName: String
    let type: AlertType
    let scheduledTime: Date
}

enum AlertType {
    case aosWarning(minutes: Int)
    case aos
    case maxElevation
    case los
    case custom(String)
}

extension Notification.Name {
    static let satelliteAOS = Notification.Name("satelliteAOS")
    static let satelliteLOS = Notification.Name("satelliteLOS")
    static let satelliteMaxElevation = Notification.Name("satelliteMaxElevation")
}
