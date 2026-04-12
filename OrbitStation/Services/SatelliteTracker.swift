import Foundation

struct SatelliteTrackingUpdate {
    let position: SatellitePosition?
    let groundTrack: [GroundTrackPoint]?
    let footprintMeters: Double?
    let dopplerShift: Double?
}

class SatelliteTracker: ObservableObject {
    @Published var isRunning: Bool = false

    private weak var appState: AppState?
    private weak var satelliteDatabase: SatelliteDatabase?
    private weak var locationManager: LocationManager?
    private weak var frequencyDatabase: FrequencyDatabase?

    private var trackingTimer: Timer?
    private let updateQueue = DispatchQueue(label: "OrbitStation.SatelliteTracker", qos: .userInitiated)
    private var isUpdating = false

    private let positionInterval: TimeInterval = 1.0
    private let groundTrackInterval: TimeInterval = 300.0
    private let groundTrackDuration: TimeInterval = 90 * 60
    private let groundTrackStep: TimeInterval = 60.0

    private var lastGroundTrackUpdate: [UUID: Date] = [:]

    deinit {
        stop()
    }

    func configure(
        appState: AppState,
        satelliteDatabase: SatelliteDatabase,
        locationManager: LocationManager,
        frequencyDatabase: FrequencyDatabase
    ) {
        self.appState = appState
        self.satelliteDatabase = satelliteDatabase
        self.locationManager = locationManager
        self.frequencyDatabase = frequencyDatabase
    }

    func start() {
        guard trackingTimer == nil else { return }
        isRunning = true

        let timer = Timer.scheduledTimer(withTimeInterval: positionInterval, repeats: true) { [weak self] _ in
            self?.tick()
        }
        timer.tolerance = positionInterval * 0.2
        trackingTimer = timer
    }

    func stop() {
        trackingTimer?.invalidate()
        trackingTimer = nil
        isRunning = false
    }

    private func tick() {
        guard !isUpdating else { return }
        guard let appState = appState,
              let satelliteDatabase = satelliteDatabase,
              let locationManager = locationManager else { return }

        let shouldUpdate = appState.isTracking || appState.selectedTab == .tracking
        guard shouldUpdate else { return }

        let groundStation = locationManager.currentLocation

        let selectedIds = appState.selectedSatellites
        if selectedIds.isEmpty { return }

        let satellitesSnapshot = satelliteDatabase.satellites
        let activeId = appState.activeSatellite?.id
        let now = Date()

        let downlinkFrequencyByNorad = buildDownlinkFrequencyLookup()
        let groundTrackIds = satellitesNeedingGroundTrack(
            satellites: satellitesSnapshot,
            selectedIds: selectedIds,
            now: now
        )

        isUpdating = true

        updateQueue.async { [weak self] in
            guard let self else { return }

            let updates = self.computeUpdates(
                satellites: satellitesSnapshot,
                selectedIds: selectedIds,
                groundStation: groundStation,
                now: now,
                downlinkFrequencyByNorad: downlinkFrequencyByNorad,
                groundTrackIds: groundTrackIds
            )

            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                guard let appState = self.appState,
                      let satelliteDatabase = self.satelliteDatabase else {
                    self.isUpdating = false
                    return
                }

                var updatedSatellites = satelliteDatabase.satellites

                for index in updatedSatellites.indices {
                    let id = updatedSatellites[index].id
                    if let update = updates[id] {
                        updatedSatellites[index].currentPosition = update.position
                        if let track = update.groundTrack {
                            updatedSatellites[index].groundTrack = track
                        }
                        updatedSatellites[index].footprint = update.footprintMeters
                        updatedSatellites[index].dopplerShift = update.dopplerShift
                    }

                    updatedSatellites[index].isActive = (id == activeId)
                }

                // Compute the new active satellite before updating
                let newActiveSatellite: Satellite? = {
                    guard let activeId else { return nil }
                    return updatedSatellites.first(where: { $0.id == activeId })
                }()

                for id in groundTrackIds {
                    self.lastGroundTrackUpdate[id] = now
                }

                // Update the satellite database - this triggers view updates
                satelliteDatabase.satellites = updatedSatellites
                satelliteDatabase.updateVersion += 1

                // Defer the active satellite update to avoid "Publishing changes from within view updates"
                if let newActive = newActiveSatellite {
                    DispatchQueue.main.async {
                        appState.activeSatellite = newActive
                    }
                }

                self.isUpdating = false
            }
        }
    }

    private func satellitesNeedingGroundTrack(
        satellites: [Satellite],
        selectedIds: Set<UUID>,
        now: Date
    ) -> Set<UUID> {
        var result: Set<UUID> = []

        for satellite in satellites where selectedIds.contains(satellite.id) {
            guard satellite.tle != nil else { continue }
            if let lastUpdate = lastGroundTrackUpdate[satellite.id] {
                if now.timeIntervalSince(lastUpdate) > groundTrackInterval {
                    result.insert(satellite.id)
                }
            } else {
                result.insert(satellite.id)
            }
        }

        return result
    }

    private func computeUpdates(
        satellites: [Satellite],
        selectedIds: Set<UUID>,
        groundStation: GroundStation?,
        now: Date,
        downlinkFrequencyByNorad: [String: Double],
        groundTrackIds: Set<UUID>
    ) -> [UUID: SatelliteTrackingUpdate] {
        var updates: [UUID: SatelliteTrackingUpdate] = [:]

        for satellite in satellites where selectedIds.contains(satellite.id) {
            guard let tle = satellite.tle else {
                updates[satellite.id] = SatelliteTrackingUpdate(
                    position: nil,
                    groundTrack: nil,
                    footprintMeters: nil,
                    dopplerShift: nil
                )
                continue
            }

            let propagator = SGP4Propagator(tle: tle)
            let position: SatellitePosition?
            if let groundStation {
                position = propagator.getPosition(at: now, from: groundStation)
            } else {
                position = propagator.getPosition(at: now)
            }

            let groundTrack: [GroundTrackPoint]?
            if groundTrackIds.contains(satellite.id) {
                groundTrack = propagator.generateGroundTrack(
                    from: now,
                    duration: groundTrackDuration,
                    stepSize: groundTrackStep
                )
            } else {
                groundTrack = nil
            }

            let footprint = position.map { footprintRadiusMeters(altitudeKm: $0.altitude) }

            let dopplerShift: Double?
            if let baseFrequency = downlinkFrequencyByNorad[satellite.noradId],
               let position = position,
               groundStation != nil {
                dopplerShift = DopplerCalculator.calculateDopplerShift(
                    frequency: baseFrequency,
                    rangeRate: position.rangeRate
                )
            } else {
                dopplerShift = nil
            }

            updates[satellite.id] = SatelliteTrackingUpdate(
                position: position,
                groundTrack: groundTrack,
                footprintMeters: footprint,
                dopplerShift: dopplerShift
            )
        }

        return updates
    }

    private func buildDownlinkFrequencyLookup() -> [String: Double] {
        guard let frequencyDatabase = frequencyDatabase else { return [:] }

        var lookup: [String: Double] = [:]

        for frequency in frequencyDatabase.allFrequencies where !frequency.isUplink {
            if lookup[frequency.noradId] == nil {
                lookup[frequency.noradId] = frequency.frequency
            }
        }

        return lookup
    }

    private func footprintRadiusMeters(altitudeKm: Double, minElevationDegrees: Double = 0) -> Double {
        let earthRadiusKm = 6371.0
        let altitude = max(0.0, altitudeKm)
        let elevationRad = minElevationDegrees * .pi / 180

        let cosCentral = (earthRadiusKm / (earthRadiusKm + altitude)) * cos(elevationRad)
        let clampedCos = min(1.0, max(-1.0, cosCentral))

        let centralAngle = max(0.0, acos(clampedCos) - elevationRad)
        let radiusKm = earthRadiusKm * centralAngle

        return radiusKm * 1000
    }
}
