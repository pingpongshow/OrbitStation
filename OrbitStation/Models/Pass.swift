import Foundation

struct Pass: Identifiable, Hashable, Codable {
    let id: UUID
    let satelliteId: UUID
    let satelliteName: String

    // Acquisition of Signal
    let aos: Date
    let aosAzimuth: Double

    // Maximum elevation point
    let maxTime: Date
    let maxElevation: Double
    let maxAzimuth: Double

    // Loss of Signal
    let los: Date
    let losAzimuth: Double

    var duration: TimeInterval {
        los.timeIntervalSince(aos)
    }

    init(
        id: UUID = UUID(),
        satelliteId: UUID,
        satelliteName: String,
        aos: Date,
        aosAzimuth: Double,
        maxTime: Date,
        maxElevation: Double,
        maxAzimuth: Double,
        los: Date,
        losAzimuth: Double
    ) {
        self.id = id
        self.satelliteId = satelliteId
        self.satelliteName = satelliteName
        self.aos = aos
        self.aosAzimuth = aosAzimuth
        self.maxTime = maxTime
        self.maxElevation = maxElevation
        self.maxAzimuth = maxAzimuth
        self.los = los
        self.losAzimuth = losAzimuth
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: Pass, rhs: Pass) -> Bool {
        lhs.id == rhs.id
    }
}

struct ScheduledPass: Identifiable, Hashable, Codable {
    let id: UUID
    let pass: Pass
    var status: ScheduledPassStatus

    // Recording settings
    var startBeforeAOS: Int = 30    // seconds
    var endAfterLOS: Int = 30       // seconds
    var recordingFormat: RecordingFormat = .wav
    var frequency: Double?
    var dopplerCorrection: Bool = true
    var rotatorTracking: Bool = true

    init(
        id: UUID = UUID(),
        pass: Pass,
        status: ScheduledPassStatus = .pending,
        frequency: Double? = nil
    ) {
        self.id = id
        self.pass = pass
        self.status = status
        self.frequency = frequency
    }

    var scheduledStart: Date {
        pass.aos.addingTimeInterval(-Double(startBeforeAOS))
    }

    var scheduledEnd: Date {
        pass.los.addingTimeInterval(Double(endAfterLOS))
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: ScheduledPass, rhs: ScheduledPass) -> Bool {
        lhs.id == rhs.id
    }
}

enum ScheduledPassStatus: String, Codable {
    case pending = "Pending"
    case inProgress = "In Progress"
    case completed = "Completed"
    case failed = "Failed"
    case cancelled = "Cancelled"
}
