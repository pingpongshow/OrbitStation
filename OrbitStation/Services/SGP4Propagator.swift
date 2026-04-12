import Foundation

class SGP4Propagator {
    // Constants
    private let earthRadius = 6378.137  // km (WGS84)
    private let earthFlattening = 1.0 / 298.257223563
    private let mu = 398600.4418  // km³/s² (Earth gravitational parameter)
    private let j2 = 0.00108263   // J2 perturbation coefficient
    private let j3 = -0.00000254 // J3 coefficient
    private let j4 = -0.00000161 // J4 coefficient
    private let xke = 0.0743669161331734132  // sqrt(mu) / (earthRadius * 60)
    private let ae = 1.0         // Normalized Earth radius
    private let minPerDay = 1440.0

    // TLE elements
    private var epoch: Date
    private var inclination: Double  // radians
    private var raan: Double         // radians
    private var eccentricity: Double
    private var argPerigee: Double   // radians
    private var meanAnomaly: Double  // radians
    private var meanMotion: Double   // radians/minute
    private var bstar: Double

    // Derived quantities
    private var a: Double = 0       // semi-major axis
    private var n0: Double = 0      // original mean motion
    private var perigee: Double = 0

    init(tle: TLE) {
        self.epoch = tle.epoch
        self.inclination = tle.inclination * .pi / 180
        self.raan = tle.raan * .pi / 180
        self.eccentricity = tle.eccentricity
        self.argPerigee = tle.argumentOfPerigee * .pi / 180
        self.meanAnomaly = tle.meanAnomaly * .pi / 180
        self.bstar = tle.bstar

        // Convert mean motion from rev/day to radians/minute
        self.meanMotion = tle.meanMotion * 2 * .pi / minPerDay
        self.n0 = meanMotion

        initialize()
    }

    private func initialize() {
        // Calculate semi-major axis
        let n0pp = n0
        let a0 = pow(xke / n0pp, 2.0/3.0)

        // Calculate perigee
        perigee = (a0 * (1 - eccentricity) - ae) * earthRadius

        // Account for secular perturbations
        let temp = 1.5 * j2 * (ae * ae) / (a0 * a0)
        let cosI = cos(inclination)
        let cosI2 = cosI * cosI

        a = a0 * pow(1 - temp * (0.5 * (3 * cosI2 - 1)) / pow(1 - eccentricity * eccentricity, 1.5), 2.0/3.0)
    }

    func propagate(to date: Date) -> (position: (x: Double, y: Double, z: Double), velocity: (vx: Double, vy: Double, vz: Double))? {
        let tsince = date.timeIntervalSince(epoch) / 60.0 // minutes since epoch

        // Calculate mean anomaly at time t
        var M = meanAnomaly + meanMotion * tsince
        M = fmod(M, 2 * .pi)
        if M < 0 { M += 2 * .pi }

        // Solve Kepler's equation for eccentric anomaly
        var E = M
        for _ in 0..<10 {
            let dE = (M - E + eccentricity * sin(E)) / (1 - eccentricity * cos(E))
            E += dE
            if abs(dE) < 1e-12 { break }
        }

        // Calculate true anomaly
        let sinE = sin(E)
        let cosE = cos(E)
        let sqrtE = sqrt((1 + eccentricity) / (1 - eccentricity))
        let trueAnomaly = 2 * atan2(sqrtE * sin(E / 2), cos(E / 2))

        // Calculate argument of latitude
        let u = argPerigee + trueAnomaly

        // Calculate radius
        let r = a * earthRadius * (1 - eccentricity * cosE)

        // Calculate position in orbital plane
        let sinU = sin(u)
        let cosU = cos(u)

        // Account for nodal regression and apsidal precession
        let cosI = cos(inclination)
        let sinI = sin(inclination)

        // Simplified secular perturbations
        let n = meanMotion
        let p = a * earthRadius * (1 - eccentricity * eccentricity)
        let k2 = 0.5 * j2 * earthRadius * earthRadius

        let raanDot = -1.5 * n * k2 * cosI / (p * p)
        let argPerDot = 0.75 * n * k2 * (4 - 5 * cosI * cosI) / (p * p)

        let raanT = raan + raanDot * tsince
        let argPerT = argPerigee + argPerDot * tsince

        // Transform to ECI coordinates
        let sinRaan = sin(raanT)
        let cosRaan = cos(raanT)

        let x = r * (cosRaan * cos(u + argPerT - argPerigee) - sinRaan * sin(u + argPerT - argPerigee) * cosI)
        let y = r * (sinRaan * cos(u + argPerT - argPerigee) + cosRaan * sin(u + argPerT - argPerigee) * cosI)
        let z = r * sinI * sin(u + argPerT - argPerigee)

        // Calculate velocity (simplified)
        let vFactor = sqrt(mu / p)
        let vx = vFactor * (-cosRaan * (sin(u + argPerT - argPerigee) + eccentricity * sin(argPerT)) -
                            sinRaan * (cos(u + argPerT - argPerigee) + eccentricity * cos(argPerT)) * cosI)
        let vy = vFactor * (-sinRaan * (sin(u + argPerT - argPerigee) + eccentricity * sin(argPerT)) +
                            cosRaan * (cos(u + argPerT - argPerigee) + eccentricity * cos(argPerT)) * cosI)
        let vz = vFactor * sinI * (cos(u + argPerT - argPerigee) + eccentricity * cos(argPerT))

        return (position: (x, y, z), velocity: (vx, vy, vz))
    }

    func getPosition(at date: Date, from groundStation: GroundStation) -> SatellitePosition? {
        guard let result = propagate(to: date) else { return nil }

        // Convert ECI to ECEF (accounting for Earth rotation)
        let gmst = calculateGMST(at: date)

        let cosGmst = cos(gmst)
        let sinGmst = sin(gmst)

        let ecefX = result.position.x * cosGmst + result.position.y * sinGmst
        let ecefY = -result.position.x * sinGmst + result.position.y * cosGmst
        let ecefZ = result.position.z

        // Convert ECEF to geodetic
        let (lat, lon, alt) = ecefToGeodetic(x: ecefX * 1000, y: ecefY * 1000, z: ecefZ * 1000)

        // Calculate az/el from ground station
        let enu = groundStation.ecefToENU((ecefX * 1000, ecefY * 1000, ecefZ * 1000))
        let (azimuth, elevation, range) = groundStation.enuToAzEl(enu)

        // Calculate range rate for Doppler
        let ecefVx = result.velocity.vx * cosGmst + result.velocity.vy * sinGmst
        let ecefVy = -result.velocity.vx * sinGmst + result.velocity.vy * cosGmst
        let ecefVz = result.velocity.vz

        let dx = ecefX * 1000 - groundStation.ecef.x
        let dy = ecefY * 1000 - groundStation.ecef.y
        let dz = ecefZ * 1000 - groundStation.ecef.z
        let rangeM = sqrt(dx*dx + dy*dy + dz*dz)

        let rangeRate = (dx * ecefVx * 1000 + dy * ecefVy * 1000 + dz * ecefVz * 1000) / rangeM

        return SatellitePosition(
            latitude: lat,
            longitude: lon,
            altitude: alt / 1000,  // Convert to km
            azimuth: azimuth,
            elevation: elevation,
            range: range / 1000,  // Convert to km
            rangeRate: rangeRate / 1000,  // Convert to km/s
            timestamp: date
        )
    }

    func getPosition(at date: Date) -> SatellitePosition? {
        guard let result = propagate(to: date) else { return nil }

        // Convert ECI to ECEF (accounting for Earth rotation)
        let gmst = calculateGMST(at: date)

        let cosGmst = cos(gmst)
        let sinGmst = sin(gmst)

        let ecefX = result.position.x * cosGmst + result.position.y * sinGmst
        let ecefY = -result.position.x * sinGmst + result.position.y * cosGmst
        let ecefZ = result.position.z

        // Convert ECEF to geodetic
        let (lat, lon, alt) = ecefToGeodetic(x: ecefX * 1000, y: ecefY * 1000, z: ecefZ * 1000)

        return SatellitePosition(
            latitude: lat,
            longitude: lon,
            altitude: alt / 1000,  // Convert to km
            azimuth: 0,
            elevation: -90,
            range: 0,
            rangeRate: 0,
            timestamp: date
        )
    }

    func generateGroundTrack(from startDate: Date, duration: TimeInterval, stepSize: TimeInterval = 60) -> [GroundTrackPoint] {
        var track: [GroundTrackPoint] = []
        var currentDate = startDate

        while currentDate < startDate.addingTimeInterval(duration) {
            if let result = propagate(to: currentDate) {
                let gmst = calculateGMST(at: currentDate)

                let cosGmst = cos(gmst)
                let sinGmst = sin(gmst)

                let ecefX = result.position.x * cosGmst + result.position.y * sinGmst
                let ecefY = -result.position.x * sinGmst + result.position.y * cosGmst
                let ecefZ = result.position.z

                let (lat, lon, _) = ecefToGeodetic(x: ecefX * 1000, y: ecefY * 1000, z: ecefZ * 1000)

                track.append(GroundTrackPoint(latitude: lat, longitude: lon, timestamp: currentDate))
            }

            currentDate = currentDate.addingTimeInterval(stepSize)
        }

        return track
    }

    private func calculateGMST(at date: Date) -> Double {
        // Calculate Greenwich Mean Sidereal Time
        let calendar = Calendar(identifier: .gregorian)
        let components = calendar.dateComponents(in: TimeZone(identifier: "UTC")!, from: date)

        guard let year = components.year,
              let month = components.month,
              let day = components.day,
              let hour = components.hour,
              let minute = components.minute,
              let second = components.second else {
            return 0
        }

        let jd = julianDate(year: year, month: month, day: day, hour: hour, minute: minute, second: second)
        let t = (jd - 2451545.0) / 36525.0

        var gmst = 280.46061837 + 360.98564736629 * (jd - 2451545.0) + 0.000387933 * t * t - t * t * t / 38710000.0
        gmst = fmod(gmst, 360.0)
        if gmst < 0 { gmst += 360.0 }

        return gmst * .pi / 180
    }

    private func julianDate(year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int) -> Double {
        var y = year
        var m = month

        if m <= 2 {
            y -= 1
            m += 12
        }

        let a = y / 100
        let b = 2 - a + a / 4

        let jd = Double(Int(365.25 * Double(y + 4716))) + Double(Int(30.6001 * Double(m + 1))) + Double(day) + Double(b) - 1524.5

        let dayFraction = (Double(hour) + Double(minute) / 60.0 + Double(second) / 3600.0) / 24.0

        return jd + dayFraction
    }

    private func ecefToGeodetic(x: Double, y: Double, z: Double) -> (lat: Double, lon: Double, alt: Double) {
        let a = earthRadius * 1000  // meters
        let e2 = earthFlattening * (2 - earthFlattening)

        let lon = atan2(y, x)
        let p = sqrt(x * x + y * y)

        // Iterative calculation for latitude
        var lat = atan2(z, p * (1 - e2))
        var alt = 0.0

        for _ in 0..<10 {
            let sinLat = sin(lat)
            let n = a / sqrt(1 - e2 * sinLat * sinLat)
            alt = p / cos(lat) - n
            lat = atan2(z, p * (1 - e2 * n / (n + alt)))
        }

        return (lat * 180 / .pi, lon * 180 / .pi, alt)
    }
}
