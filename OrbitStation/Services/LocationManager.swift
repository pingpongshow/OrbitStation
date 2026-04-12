import Foundation
import CoreLocation

class LocationManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var currentLocation: GroundStation?
    @Published var hasLocation: Bool = false
    @Published var authorizationStatus: CLAuthorizationStatus = .notDetermined

    private let locationManager = CLLocationManager()

    @Published var locationSource: LocationSource = .manual {
        didSet {
            switch locationSource {
            case .manual:
                locationManager.stopUpdatingLocation()
                loadManualLocation()
            case .system:
                startSystemLocation()
            case .gps:
                locationManager.stopUpdatingLocation()
                // GPS manager handles this
            }
        }
    }

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest

        // Load saved location source
        if let savedSource = UserDefaults.standard.string(forKey: "locationSource"),
           let source = LocationSource(rawValue: savedSource) {
            locationSource = source
        }

        loadManualLocation()
    }

    func requestLocationPermission() {
        locationManager.requestWhenInUseAuthorization()
    }

    private func startSystemLocation() {
        switch authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse:
            locationManager.startUpdatingLocation()
        case .notDetermined:
            requestLocationPermission()
        default:
            break
        }
    }

    func setManualLocation(latitude: Double, longitude: Double, altitude: Double, name: String) {
        let station = GroundStation(
            name: name,
            latitude: latitude,
            longitude: longitude,
            altitude: altitude
        )

        currentLocation = station
        hasLocation = true

        // Save to UserDefaults
        UserDefaults.standard.set(latitude, forKey: "manualLatitude")
        UserDefaults.standard.set(longitude, forKey: "manualLongitude")
        UserDefaults.standard.set(altitude, forKey: "manualAltitude")
        UserDefaults.standard.set(name, forKey: "stationName")
    }

    private func loadManualLocation() {
        let latitude = UserDefaults.standard.double(forKey: "manualLatitude")
        let longitude = UserDefaults.standard.double(forKey: "manualLongitude")
        let altitude = UserDefaults.standard.double(forKey: "manualAltitude")
        let name = UserDefaults.standard.string(forKey: "stationName") ?? "Ground Station"

        // Only set if we have valid coordinates
        if latitude != 0 || longitude != 0 {
            currentLocation = GroundStation(
                name: name,
                latitude: latitude,
                longitude: longitude,
                altitude: altitude
            )
            hasLocation = true
        } else {
            // Set a default location (center of continental US) if none saved
            currentLocation = GroundStation(
                name: "Default Location",
                latitude: 39.8283,    // Kansas, USA
                longitude: -98.5795,
                altitude: 500
            )
            hasLocation = true
        }
    }

    // MARK: - CLLocationManagerDelegate

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }

        currentLocation = GroundStation(
            name: UserDefaults.standard.string(forKey: "stationName") ?? "Current Location",
            location: location
        )
        hasLocation = true
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        print("Location error: \(error.localizedDescription)")
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        authorizationStatus = manager.authorizationStatus

        if locationSource == .system {
            startSystemLocation()
        }
    }
}
