import Foundation
import SwiftUI

struct Satellite: Identifiable, Hashable, Codable {
    let id: UUID
    let name: String
    let noradId: String
    let category: SatelliteCategory
    var tle: TLE?

    // Computed at runtime, not persisted
    var currentPosition: SatellitePosition?
    var groundTrack: [GroundTrackPoint]?
    var passTrack: [SatellitePosition]?
    var footprint: Double?
    var dopplerShift: Double?
    var isActive: Bool = false

    init(id: UUID = UUID(), name: String, noradId: String, category: SatelliteCategory, tle: TLE? = nil) {
        self.id = id
        self.name = name
        self.noradId = noradId
        self.category = category
        self.tle = tle
    }

    static func == (lhs: Satellite, rhs: Satellite) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    enum CodingKeys: String, CodingKey {
        case id, name, noradId, category, tle
    }
}

struct SatellitePosition {
    let latitude: Double
    let longitude: Double
    let altitude: Double      // km
    let azimuth: Double       // degrees from north
    let elevation: Double     // degrees above horizon
    let range: Double         // km
    let rangeRate: Double     // km/s (for Doppler)
    let timestamp: Date
}

struct GroundTrackPoint {
    let latitude: Double
    let longitude: Double
    let timestamp: Date
}

struct TLE: Codable, Hashable {
    let line1: String
    let line2: String

    // Parsed elements
    let epoch: Date
    let inclination: Double           // degrees
    let raan: Double                  // Right Ascension of Ascending Node (degrees)
    let eccentricity: Double
    let argumentOfPerigee: Double     // degrees
    let meanAnomaly: Double           // degrees
    let meanMotion: Double            // revolutions per day
    let revolutionNumber: Int
    let bstar: Double                 // drag term

    init(line1: String, line2: String) throws {
        self.line1 = line1
        self.line2 = line2

        // Parse Line 1
        // Format: 1 NNNNNC NNNNNAAA NNNNN.NNNNNNNN +.NNNNNNNN +NNNNN-N +NNNNN-N N NNNNN
        guard line1.count >= 69 else {
            throw TLEError.invalidFormat
        }

        // Parse epoch from line 1
        let epochYearStr = String(line1[line1.index(line1.startIndex, offsetBy: 18)..<line1.index(line1.startIndex, offsetBy: 20)])
        let epochDayStr = String(line1[line1.index(line1.startIndex, offsetBy: 20)..<line1.index(line1.startIndex, offsetBy: 32)]).trimmingCharacters(in: .whitespaces)

        guard let epochYear = Int(epochYearStr),
              let epochDay = Double(epochDayStr) else {
            throw TLEError.invalidFormat
        }

        // Convert 2-digit year to 4-digit
        let fullYear = epochYear < 57 ? 2000 + epochYear : 1900 + epochYear

        // Calculate epoch date
        var dateComponents = DateComponents()
        dateComponents.year = fullYear
        dateComponents.day = 1
        dateComponents.month = 1
        let calendar = Calendar(identifier: .gregorian)
        guard let startOfYear = calendar.date(from: dateComponents) else {
            throw TLEError.invalidFormat
        }
        self.epoch = startOfYear.addingTimeInterval((epochDay - 1) * 86400)

        // Parse BSTAR drag term
        let bstarStr = String(line1[line1.index(line1.startIndex, offsetBy: 53)..<line1.index(line1.startIndex, offsetBy: 61)]).trimmingCharacters(in: .whitespaces)
        self.bstar = TLE.parseScientificNotation(bstarStr) ?? 0

        // Parse Line 2
        // Format: 2 NNNNN NNN.NNNN NNN.NNNN NNNNNNN NNN.NNNN NNN.NNNN NN.NNNNNNNNNNNNNN
        guard line2.count >= 69 else {
            throw TLEError.invalidFormat
        }

        let inclinationStr = String(line2[line2.index(line2.startIndex, offsetBy: 8)..<line2.index(line2.startIndex, offsetBy: 16)]).trimmingCharacters(in: .whitespaces)
        let raanStr = String(line2[line2.index(line2.startIndex, offsetBy: 17)..<line2.index(line2.startIndex, offsetBy: 25)]).trimmingCharacters(in: .whitespaces)
        let eccStr = String(line2[line2.index(line2.startIndex, offsetBy: 26)..<line2.index(line2.startIndex, offsetBy: 33)]).trimmingCharacters(in: .whitespaces)
        let argPerigeeStr = String(line2[line2.index(line2.startIndex, offsetBy: 34)..<line2.index(line2.startIndex, offsetBy: 42)]).trimmingCharacters(in: .whitespaces)
        let meanAnomalyStr = String(line2[line2.index(line2.startIndex, offsetBy: 43)..<line2.index(line2.startIndex, offsetBy: 51)]).trimmingCharacters(in: .whitespaces)
        let meanMotionStr = String(line2[line2.index(line2.startIndex, offsetBy: 52)..<line2.index(line2.startIndex, offsetBy: 63)]).trimmingCharacters(in: .whitespaces)
        let revNumStr = String(line2[line2.index(line2.startIndex, offsetBy: 63)..<line2.index(line2.startIndex, offsetBy: 68)]).trimmingCharacters(in: .whitespaces)

        guard let inclination = Double(inclinationStr),
              let raan = Double(raanStr),
              let argPerigee = Double(argPerigeeStr),
              let meanAnomaly = Double(meanAnomalyStr),
              let meanMotion = Double(meanMotionStr) else {
            throw TLEError.invalidFormat
        }

        self.inclination = inclination
        self.raan = raan
        self.eccentricity = Double("0." + eccStr) ?? 0
        self.argumentOfPerigee = argPerigee
        self.meanAnomaly = meanAnomaly
        self.meanMotion = meanMotion
        self.revolutionNumber = Int(revNumStr) ?? 0
    }

    private static func parseScientificNotation(_ str: String) -> Double? {
        // TLE format: +NNNNN-N or -NNNNN-N (implied decimal point)
        var s = str.trimmingCharacters(in: .whitespaces)
        if s.isEmpty { return nil }

        let sign: Double = s.hasPrefix("-") ? -1 : 1
        s = s.replacingOccurrences(of: "+", with: "").replacingOccurrences(of: " ", with: "")

        // Find exponent
        var mantissa = s
        var exponent = 0

        if let expIndex = s.lastIndex(of: "-"), expIndex != s.startIndex {
            mantissa = String(s[..<expIndex])
            exponent = -(Int(String(s[s.index(after: expIndex)...])) ?? 0)
        } else if let expIndex = s.lastIndex(of: "+"), expIndex != s.startIndex {
            mantissa = String(s[..<expIndex])
            exponent = Int(String(s[s.index(after: expIndex)...])) ?? 0
        }

        guard let mantissaValue = Double("0." + mantissa.replacingOccurrences(of: "-", with: "")) else {
            return nil
        }

        return sign * mantissaValue * pow(10, Double(exponent))
    }
}

enum TLEError: Error {
    case invalidFormat
    case parseError
}

enum SatelliteCategory: String, CaseIterable, Identifiable, Codable {
    case amateur = "Amateur"
    case weather = "Weather"
    case iss = "ISS"
    case noaa = "NOAA"
    case goes = "GOES"
    case gps = "GPS"
    case communications = "Communications"
    case scientific = "Scientific"
    case military = "Military"
    case cubesat = "CubeSat"
    case starlink = "Starlink"
    case other = "Other"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .amateur: return "antenna.radiowaves.left.and.right"
        case .weather: return "cloud.sun"
        case .iss: return "globe.americas"
        case .noaa: return "thermometer.sun"
        case .goes: return "cloud.bolt"
        case .gps: return "location"
        case .communications: return "antenna.radiowaves.left.and.right.circle"
        case .scientific: return "testtube.2"
        case .military: return "shield"
        case .cubesat: return "cube"
        case .starlink: return "sparkles"
        case .other: return "globe"
        }
    }

    var color: Color {
        switch self {
        case .amateur: return .green
        case .weather: return .blue
        case .iss: return .orange
        case .noaa: return .cyan
        case .goes: return .purple
        case .gps: return .red
        case .communications: return .yellow
        case .scientific: return .pink
        case .military: return .gray
        case .cubesat: return .mint
        case .starlink: return .indigo
        case .other: return .secondary
        }
    }

    var celestrakURL: String? {
        switch self {
        case .amateur: return "https://celestrak.org/NORAD/elements/gp.php?GROUP=amateur&FORMAT=tle"
        case .weather: return "https://celestrak.org/NORAD/elements/gp.php?GROUP=weather&FORMAT=tle"
        case .iss: return "https://celestrak.org/NORAD/elements/gp.php?GROUP=stations&FORMAT=tle"
        case .noaa: return "https://celestrak.org/NORAD/elements/gp.php?GROUP=noaa&FORMAT=tle"
        case .goes: return "https://celestrak.org/NORAD/elements/gp.php?GROUP=goes&FORMAT=tle"
        case .gps: return "https://celestrak.org/NORAD/elements/gp.php?GROUP=gps-ops&FORMAT=tle"
        case .communications: return "https://celestrak.org/NORAD/elements/gp.php?GROUP=geo&FORMAT=tle"
        case .scientific: return "https://celestrak.org/NORAD/elements/gp.php?GROUP=science&FORMAT=tle"
        case .cubesat: return "https://celestrak.org/NORAD/elements/gp.php?GROUP=cubesat&FORMAT=tle"
        case .starlink: return "https://celestrak.org/NORAD/elements/gp.php?GROUP=starlink&FORMAT=tle"
        case .military, .other: return nil
        }
    }
}
