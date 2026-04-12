import Foundation

class SatelliteDatabase: ObservableObject {
    @Published var satellites: [Satellite] = []
    @Published var isLoading = false
    @Published var updateVersion: Int = 0  // Increments on each position update for change detection

    private let storageURL: URL

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let appDirectory = appSupport.appendingPathComponent("OrbitStation")
        storageURL = appDirectory.appendingPathComponent("satellites.json")

        try? FileManager.default.createDirectory(at: appDirectory, withIntermediateDirectories: true)

        loadSatellites()

        // Add default satellites if empty
        if satellites.isEmpty {
            addDefaultSatellites()
        }
    }

    func loadSatellites() {
        guard FileManager.default.fileExists(atPath: storageURL.path) else { return }

        do {
            let data = try Data(contentsOf: storageURL)
            satellites = try JSONDecoder().decode([Satellite].self, from: data)
        } catch {
            print("Failed to load satellites: \(error)")
        }
    }

    func saveSatellites() {
        do {
            let data = try JSONEncoder().encode(satellites)
            try data.write(to: storageURL)
        } catch {
            print("Failed to save satellites: \(error)")
        }
    }

    func addSatellite(_ satellite: Satellite) {
        guard !satellites.contains(where: { $0.noradId == satellite.noradId }) else { return }
        satellites.append(satellite)
        saveSatellites()
    }

    func removeSatellite(_ satellite: Satellite) {
        satellites.removeAll { $0.id == satellite.id }
        saveSatellites()
    }

    func updateTLE(for noradId: String, tle: TLE) {
        if let index = satellites.firstIndex(where: { $0.noradId == noradId }) {
            satellites[index].tle = tle
            saveSatellites()
        }
    }

    func applyTLEs(_ tles: [String: TLE]) {
        guard !tles.isEmpty else { return }

        var didUpdate = false

        for index in satellites.indices {
            let noradId = satellites[index].noradId
            if let tle = tles[noradId], satellites[index].tle != tle {
                satellites[index].tle = tle
                didUpdate = true
            }
        }

        if didUpdate {
            saveSatellites()
        }
    }

    func satellite(for noradId: String) -> Satellite? {
        satellites.first { $0.noradId == noradId }
    }

    func satellites(in category: SatelliteCategory) -> [Satellite] {
        satellites.filter { $0.category == category }
    }

    private func addDefaultSatellites() {
        let defaults: [(String, String, SatelliteCategory)] = [
            // ISS and Space Stations
            ("ISS (ZARYA)", "25544", .iss),
            ("TIANGONG", "48274", .iss),

            // Amateur Satellites
            ("AO-91 (FOX-1B)", "43017", .amateur),
            ("AO-92 (FOX-1D)", "43137", .amateur),
            ("SO-50", "27607", .amateur),
            ("ISS (ARISS)", "25544", .amateur),
            ("AO-7", "07530", .amateur),
            ("RS-44", "44909", .amateur),
            ("CAS-4A", "42761", .amateur),
            ("CAS-4B", "42759", .amateur),
            ("XW-2A", "40903", .amateur),
            ("XW-2B", "40911", .amateur),
            ("XW-2C", "40906", .amateur),
            ("XW-2D", "40907", .amateur),
            ("XW-2F", "40910", .amateur),
            ("JO-97", "43803", .amateur),
            ("LILACSAT-2", "40908", .amateur),
            ("IO-86", "40931", .amateur),
            ("PO-101", "43678", .amateur),

            // Weather Satellites
            ("NOAA 15", "25338", .noaa),
            ("NOAA 18", "28654", .noaa),
            ("NOAA 19", "33591", .noaa),
            ("METEOR-M 2", "40069", .weather),
            ("METEOR-M2 2", "44387", .weather),
            ("METOP-B", "38771", .weather),
            ("METOP-C", "43689", .weather),

            // GOES
            ("GOES 16", "41866", .goes),
            ("GOES 17", "43226", .goes),
            ("GOES 18", "51850", .goes),

            // GPS
            ("GPS BIIR-2", "24876", .gps),
            ("GPS BIIR-3", "25030", .gps),

            // Scientific
            ("HUBBLE", "20580", .scientific),
            ("TERRA", "25994", .scientific),
            ("AQUA", "27424", .scientific),
        ]

        for (name, noradId, category) in defaults {
            let satellite = Satellite(name: name, noradId: noradId, category: category)
            satellites.append(satellite)
        }

        saveSatellites()
    }
}
