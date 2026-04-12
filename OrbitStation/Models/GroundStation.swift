import Foundation
import CoreLocation

struct GroundStation: Codable, Equatable {
    let name: String
    let latitude: Double      // degrees
    let longitude: Double     // degrees
    let altitude: Double      // meters above sea level

    init(name: String, latitude: Double, longitude: Double, altitude: Double) {
        self.name = name
        self.latitude = latitude
        self.longitude = longitude
        self.altitude = altitude
    }

    init(name: String, location: CLLocation) {
        self.name = name
        self.latitude = location.coordinate.latitude
        self.longitude = location.coordinate.longitude
        self.altitude = location.altitude
    }

    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var location: CLLocation {
        CLLocation(
            coordinate: coordinate,
            altitude: altitude,
            horizontalAccuracy: 1,
            verticalAccuracy: 1,
            timestamp: Date()
        )
    }

    // Earth-Centered Earth-Fixed coordinates
    var ecef: (x: Double, y: Double, z: Double) {
        let a = 6378137.0  // WGS84 semi-major axis in meters
        let e2 = 0.00669437999014  // WGS84 eccentricity squared

        let latRad = latitude * .pi / 180
        let lonRad = longitude * .pi / 180

        let n = a / sqrt(1 - e2 * sin(latRad) * sin(latRad))

        let x = (n + altitude) * cos(latRad) * cos(lonRad)
        let y = (n + altitude) * cos(latRad) * sin(lonRad)
        let z = (n * (1 - e2) + altitude) * sin(latRad)

        return (x, y, z)
    }

    // Convert ECEF to local ENU (East-North-Up) coordinates
    func ecefToENU(_ ecef: (x: Double, y: Double, z: Double)) -> (east: Double, north: Double, up: Double) {
        let stationECEF = self.ecef

        let dx = ecef.x - stationECEF.x
        let dy = ecef.y - stationECEF.y
        let dz = ecef.z - stationECEF.z

        let latRad = latitude * .pi / 180
        let lonRad = longitude * .pi / 180

        let sinLat = sin(latRad)
        let cosLat = cos(latRad)
        let sinLon = sin(lonRad)
        let cosLon = cos(lonRad)

        let east = -sinLon * dx + cosLon * dy
        let north = -sinLat * cosLon * dx - sinLat * sinLon * dy + cosLat * dz
        let up = cosLat * cosLon * dx + cosLat * sinLon * dy + sinLat * dz

        return (east, north, up)
    }

    // Calculate azimuth and elevation from ENU coordinates
    func enuToAzEl(_ enu: (east: Double, north: Double, up: Double)) -> (azimuth: Double, elevation: Double, range: Double) {
        let range = sqrt(enu.east * enu.east + enu.north * enu.north + enu.up * enu.up)

        var azimuth = atan2(enu.east, enu.north) * 180 / .pi
        if azimuth < 0 {
            azimuth += 360
        }

        let elevation = asin(enu.up / range) * 180 / .pi

        return (azimuth, elevation, range)
    }
}
