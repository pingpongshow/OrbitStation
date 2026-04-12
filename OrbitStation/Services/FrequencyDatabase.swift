import Foundation

class FrequencyDatabase: ObservableObject {
    @Published var allFrequencies: [SatelliteFrequency] = []

    private let storageURL: URL

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let appDirectory = appSupport.appendingPathComponent("OrbitStation")
        storageURL = appDirectory.appendingPathComponent("frequencies.json")

        try? FileManager.default.createDirectory(at: appDirectory, withIntermediateDirectories: true)

        loadFrequencies()

        if allFrequencies.isEmpty {
            addDefaultFrequencies()
        }
    }

    func frequencies(for noradId: String) -> [SatelliteFrequency] {
        allFrequencies.filter { $0.noradId == noradId }
    }

    func addFrequency(_ frequency: SatelliteFrequency) {
        allFrequencies.append(frequency)
        saveFrequencies()
    }

    func removeFrequency(_ frequency: SatelliteFrequency) {
        allFrequencies.removeAll { $0.id == frequency.id }
        saveFrequencies()
    }

    func updateFrequency(_ frequency: SatelliteFrequency) {
        if let index = allFrequencies.firstIndex(where: { $0.id == frequency.id }) {
            allFrequencies[index] = frequency
            saveFrequencies()
        }
    }

    private func loadFrequencies() {
        guard FileManager.default.fileExists(atPath: storageURL.path) else { return }

        do {
            let data = try Data(contentsOf: storageURL)
            allFrequencies = try JSONDecoder().decode([SatelliteFrequency].self, from: data)
        } catch {
            print("Failed to load frequencies: \(error)")
        }
    }

    private func saveFrequencies() {
        do {
            let data = try JSONEncoder().encode(allFrequencies)
            try data.write(to: storageURL)
        } catch {
            print("Failed to save frequencies: \(error)")
        }
    }

    private func addDefaultFrequencies() {
        let defaults: [SatelliteFrequency] = [
            // ISS
            SatelliteFrequency(noradId: "25544", satelliteName: "ISS", description: "Voice Downlink", frequency: 145_800_000, mode: .fm, isUplink: false),
            SatelliteFrequency(noradId: "25544", satelliteName: "ISS", description: "Voice Uplink", frequency: 145_990_000, mode: .fm, isUplink: true, tone: 67.0),
            SatelliteFrequency(noradId: "25544", satelliteName: "ISS", description: "Packet", frequency: 145_825_000, mode: .fm, isUplink: false),
            SatelliteFrequency(noradId: "25544", satelliteName: "ISS", description: "SSTV", frequency: 145_800_000, mode: .fm, isUplink: false),

            // SO-50
            SatelliteFrequency(noradId: "27607", satelliteName: "SO-50", description: "Downlink", frequency: 436_795_000, mode: .fm, isUplink: false),
            SatelliteFrequency(noradId: "27607", satelliteName: "SO-50", description: "Uplink", frequency: 145_850_000, mode: .fm, isUplink: true, tone: 67.0),

            // AO-91
            SatelliteFrequency(noradId: "43017", satelliteName: "AO-91", description: "Downlink", frequency: 145_960_000, mode: .fm, isUplink: false),
            SatelliteFrequency(noradId: "43017", satelliteName: "AO-91", description: "Uplink", frequency: 435_250_000, mode: .fm, isUplink: true, tone: 67.0),

            // AO-92
            SatelliteFrequency(noradId: "43137", satelliteName: "AO-92", description: "Downlink", frequency: 145_880_000, mode: .fm, isUplink: false),
            SatelliteFrequency(noradId: "43137", satelliteName: "AO-92", description: "Uplink", frequency: 435_350_000, mode: .fm, isUplink: true, tone: 67.0),

            // NOAA 15
            SatelliteFrequency(noradId: "25338", satelliteName: "NOAA 15", description: "APT", frequency: 137_620_000, mode: .fm, isUplink: false),
            SatelliteFrequency(noradId: "25338", satelliteName: "NOAA 15", description: "HRPT", frequency: 1_702_500_000, mode: .data, isUplink: false),

            // NOAA 18
            SatelliteFrequency(noradId: "28654", satelliteName: "NOAA 18", description: "APT", frequency: 137_912_500, mode: .fm, isUplink: false),
            SatelliteFrequency(noradId: "28654", satelliteName: "NOAA 18", description: "HRPT", frequency: 1_707_000_000, mode: .data, isUplink: false),

            // NOAA 19
            SatelliteFrequency(noradId: "33591", satelliteName: "NOAA 19", description: "APT", frequency: 137_100_000, mode: .fm, isUplink: false),
            SatelliteFrequency(noradId: "33591", satelliteName: "NOAA 19", description: "HRPT", frequency: 1_698_000_000, mode: .data, isUplink: false),

            // METEOR-M 2
            SatelliteFrequency(noradId: "40069", satelliteName: "METEOR-M 2", description: "LRPT", frequency: 137_100_000, mode: .data, isUplink: false),

            // METEOR-M2 2
            SatelliteFrequency(noradId: "44387", satelliteName: "METEOR-M2 2", description: "LRPT", frequency: 137_900_000, mode: .data, isUplink: false),

            // RS-44
            SatelliteFrequency(noradId: "44909", satelliteName: "RS-44", description: "Downlink LSB", frequency: 435_610_000, mode: .lsb, isUplink: false),
            SatelliteFrequency(noradId: "44909", satelliteName: "RS-44", description: "Uplink USB", frequency: 145_935_000, mode: .usb, isUplink: true),

            // AO-7
            SatelliteFrequency(noradId: "07530", satelliteName: "AO-7", description: "Mode A Down", frequency: 29_450_000, mode: .usb, isUplink: false),
            SatelliteFrequency(noradId: "07530", satelliteName: "AO-7", description: "Mode A Up", frequency: 145_900_000, mode: .usb, isUplink: true),
            SatelliteFrequency(noradId: "07530", satelliteName: "AO-7", description: "Mode B Down", frequency: 145_975_000, mode: .usb, isUplink: false),
            SatelliteFrequency(noradId: "07530", satelliteName: "AO-7", description: "Mode B Up", frequency: 432_150_000, mode: .usb, isUplink: true),

            // CAS-4A
            SatelliteFrequency(noradId: "42761", satelliteName: "CAS-4A", description: "Downlink", frequency: 145_855_000, mode: .usb, isUplink: false),
            SatelliteFrequency(noradId: "42761", satelliteName: "CAS-4A", description: "Uplink", frequency: 435_220_000, mode: .lsb, isUplink: true),

            // CAS-4B
            SatelliteFrequency(noradId: "42759", satelliteName: "CAS-4B", description: "Downlink", frequency: 145_910_000, mode: .usb, isUplink: false),
            SatelliteFrequency(noradId: "42759", satelliteName: "CAS-4B", description: "Uplink", frequency: 435_280_000, mode: .lsb, isUplink: true),

            // JO-97
            SatelliteFrequency(noradId: "43803", satelliteName: "JO-97", description: "Downlink", frequency: 145_855_000, mode: .usb, isUplink: false),
            SatelliteFrequency(noradId: "43803", satelliteName: "JO-97", description: "Uplink", frequency: 435_100_000, mode: .lsb, isUplink: true),
        ]

        allFrequencies = defaults
        saveFrequencies()
    }
}

struct SatelliteFrequency: Identifiable, Codable, Hashable {
    let id: UUID
    let noradId: String
    let satelliteName: String
    let description: String
    let frequency: Double  // Hz
    let mode: RadioMode
    let isUplink: Bool
    let tone: Double?  // CTCSS tone in Hz

    init(
        id: UUID = UUID(),
        noradId: String,
        satelliteName: String,
        description: String,
        frequency: Double,
        mode: RadioMode,
        isUplink: Bool,
        tone: Double? = nil
    ) {
        self.id = id
        self.noradId = noradId
        self.satelliteName = satelliteName
        self.description = description
        self.frequency = frequency
        self.mode = mode
        self.isUplink = isUplink
        self.tone = tone
    }
}
