import Foundation

class TLEManager: ObservableObject {
    @Published var isUpdating = false
    @Published var lastUpdateTime: Date?
    @Published var lastError: String?
    @Published private(set) var cachedTLEs: [String: TLE] = [:]

    private let cacheDirectory: URL
    private let updateInterval: TimeInterval = 24 * 3600 // 24 hours

    var shouldUpdateTLEs: Bool {
        guard let lastUpdate = lastUpdateTime else { return true }
        return Date().timeIntervalSince(lastUpdate) > updateInterval
    }

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        cacheDirectory = appSupport.appendingPathComponent("OrbitStation/TLECache")

        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)

        // Load last update time
        if let data = UserDefaults.standard.data(forKey: "lastTLEUpdate"),
           let date = try? JSONDecoder().decode(Date.self, from: data) {
            lastUpdateTime = date
        }
    }

    func updateAllTLEs() async {
        await MainActor.run {
            isUpdating = true
            lastError = nil
        }

        var allTLEs: [String: TLE] = [:]

        for category in SatelliteCategory.allCases {
            guard let urlString = category.celestrakURL,
                  let url = URL(string: urlString) else { continue }

            do {
                let tles = try await fetchTLEs(from: url)
                for (noradId, tle) in tles {
                    allTLEs[noradId] = tle
                }
            } catch {
                await MainActor.run {
                    lastError = "Failed to fetch TLEs for \(category.rawValue): \(error.localizedDescription)"
                }
            }
        }

        // Cache the TLEs
        await cacheTLEs(allTLEs)

        await MainActor.run {
            isUpdating = false
            lastUpdateTime = Date()
            cachedTLEs = allTLEs

            // Save last update time
            if let data = try? JSONEncoder().encode(lastUpdateTime) {
                UserDefaults.standard.set(data, forKey: "lastTLEUpdate")
            }
        }
    }

    func updateTLEs(for category: SatelliteCategory) async throws -> [String: TLE] {
        guard let urlString = category.celestrakURL,
              let url = URL(string: urlString) else {
            throw TLEManagerError.invalidURL
        }

        return try await fetchTLEs(from: url)
    }

    func fetchTLE(for noradId: String) async throws -> TLE {
        let url = URL(string: "https://celestrak.org/NORAD/elements/gp.php?CATNR=\(noradId)&FORMAT=tle")!

        let (data, response) = try await URLSession.shared.data(from: url)

        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            throw TLEManagerError.fetchFailed
        }

        guard let content = String(data: data, encoding: .utf8) else {
            throw TLEManagerError.invalidData
        }

        let lines = content.components(separatedBy: .newlines).filter { !$0.isEmpty }

        guard lines.count >= 3 else {
            throw TLEManagerError.invalidFormat
        }

        return try TLE(line1: lines[1], line2: lines[2])
    }

    private func fetchTLEs(from url: URL) async throws -> [String: TLE] {
        let (data, response) = try await URLSession.shared.data(from: url)

        guard let httpResponse = response as? HTTPURLResponse,
              httpResponse.statusCode == 200 else {
            throw TLEManagerError.fetchFailed
        }

        guard let content = String(data: data, encoding: .utf8) else {
            throw TLEManagerError.invalidData
        }

        return parseTLEFile(content)
    }

    private func parseTLEFile(_ content: String) -> [String: TLE] {
        var tles: [String: TLE] = [:]
        let lines = content.components(separatedBy: .newlines).filter { !$0.isEmpty }

        var i = 0
        while i < lines.count - 2 {
            let line0 = lines[i].trimmingCharacters(in: .whitespaces)
            let line1 = lines[i + 1].trimmingCharacters(in: .whitespaces)
            let line2 = lines[i + 2].trimmingCharacters(in: .whitespaces)

            // Verify this is a valid TLE set
            if line1.hasPrefix("1 ") && line2.hasPrefix("2 ") {
                // Extract NORAD ID from line 1
                let noradId = String(line1.dropFirst(2).prefix(5)).trimmingCharacters(in: .whitespaces)

                if let tle = try? TLE(line1: line1, line2: line2) {
                    tles[noradId] = tle
                }

                i += 3
            } else {
                i += 1
            }
        }

        return tles
    }

    private func cacheTLEs(_ tles: [String: TLE]) async {
        let cacheFile = cacheDirectory.appendingPathComponent("tles.json")

        do {
            let data = try JSONEncoder().encode(tles)
            try data.write(to: cacheFile)
        } catch {
            print("Failed to cache TLEs: \(error)")
        }
    }

    func loadCachedTLEs() async -> [String: TLE] {
        let cacheFile = cacheDirectory.appendingPathComponent("tles.json")

        guard FileManager.default.fileExists(atPath: cacheFile.path) else {
            return [:]
        }

        do {
            let data = try Data(contentsOf: cacheFile)
            let tles = try JSONDecoder().decode([String: TLE].self, from: data)
            await MainActor.run {
                cachedTLEs = tles
            }
            return tles
        } catch {
            print("Failed to load cached TLEs: \(error)")
            return [:]
        }
    }
}

enum TLEManagerError: Error {
    case invalidURL
    case fetchFailed
    case invalidData
    case invalidFormat
}
