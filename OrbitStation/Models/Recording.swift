import Foundation

struct Recording: Identifiable, Hashable {
    let id: UUID
    let filename: String
    let url: URL
    let satelliteName: String
    let date: Date
    let duration: TimeInterval
    let fileSize: Int64
    let type: RecordingType
    let frequency: Double?
    let sampleRate: Int?

    init(
        id: UUID = UUID(),
        filename: String,
        url: URL,
        satelliteName: String,
        date: Date,
        duration: TimeInterval,
        fileSize: Int64,
        type: RecordingType,
        frequency: Double? = nil,
        sampleRate: Int? = nil
    ) {
        self.id = id
        self.filename = filename
        self.url = url
        self.satelliteName = satelliteName
        self.date = date
        self.duration = duration
        self.fileSize = fileSize
        self.type = type
        self.frequency = frequency
        self.sampleRate = sampleRate
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: Recording, rhs: Recording) -> Bool {
        lhs.id == rhs.id
    }
}

struct RecordingMetadata: Codable {
    let satelliteName: String
    let noradId: String
    let frequency: Double
    let mode: String
    let sampleRate: Int?
    let startTime: Date
    let endTime: Date
    let groundStation: GroundStation

    // Pass information
    let passAOS: Date
    let passLOS: Date
    let maxElevation: Double

    // Equipment
    let radio: String?
    let antenna: String?
    let sdr: String?
}
