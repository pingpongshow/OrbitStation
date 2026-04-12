import Foundation

class PassCalculator: ObservableObject {
    @Published var passes: [Pass] = []
    @Published var isCalculating = false

    private let minimumElevation: Double = 0.0  // degrees above horizon
    private let stepSize: TimeInterval = 30     // seconds

    func calculatePasses(for satellites: [Satellite], from groundStation: GroundStation, duration: TimeInterval) async {
        await MainActor.run {
            isCalculating = true
            passes = []
        }

        var allPasses: [Pass] = []

        for satellite in satellites {
            guard let tle = satellite.tle else { continue }

            let propagator = SGP4Propagator(tle: tle)
            let satellitePasses = await calculatePasses(
                for: satellite,
                using: propagator,
                from: groundStation,
                duration: duration
            )

            allPasses.append(contentsOf: satellitePasses)
        }

        // Sort by AOS
        allPasses.sort { $0.aos < $1.aos }

        await MainActor.run {
            passes = allPasses
            isCalculating = false
        }
    }

    private func calculatePasses(
        for satellite: Satellite,
        using propagator: SGP4Propagator,
        from groundStation: GroundStation,
        duration: TimeInterval
    ) async -> [Pass] {
        var passes: [Pass] = []
        var currentDate = Date()
        let endDate = currentDate.addingTimeInterval(duration)

        var inPass = false
        var passStart: Date?
        var passStartAz: Double = 0
        var maxEl: Double = 0
        var maxElTime: Date?
        var maxElAz: Double = 0

        while currentDate < endDate {
            if let position = propagator.getPosition(at: currentDate, from: groundStation) {
                if position.elevation > minimumElevation {
                    // Satellite is visible
                    if !inPass {
                        // Start of pass
                        inPass = true
                        passStart = currentDate
                        passStartAz = position.azimuth
                        maxEl = position.elevation
                        maxElTime = currentDate
                        maxElAz = position.azimuth
                    }

                    // Track maximum elevation
                    if position.elevation > maxEl {
                        maxEl = position.elevation
                        maxElTime = currentDate
                        maxElAz = position.azimuth
                    }
                } else if inPass {
                    // End of pass
                    if let start = passStart, let maxTime = maxElTime {
                        let pass = Pass(
                            satelliteId: satellite.id,
                            satelliteName: satellite.name,
                            aos: start,
                            aosAzimuth: passStartAz,
                            maxTime: maxTime,
                            maxElevation: maxEl,
                            maxAzimuth: maxElAz,
                            los: currentDate,
                            losAzimuth: position.azimuth
                        )
                        passes.append(pass)
                    }

                    inPass = false
                    passStart = nil
                    maxEl = 0
                    maxElTime = nil
                }
            }

            currentDate = currentDate.addingTimeInterval(stepSize)
        }

        return passes
    }

    func calculateNextPass(for satellite: Satellite, from groundStation: GroundStation) async -> Pass? {
        guard let tle = satellite.tle else { return nil }

        let propagator = SGP4Propagator(tle: tle)
        let passes = await calculatePasses(
            for: satellite,
            using: propagator,
            from: groundStation,
            duration: 24 * 3600  // Look 24 hours ahead
        )

        return passes.first
    }

    func refinePassTimes(pass: Pass, satellite: Satellite, groundStation: GroundStation) -> Pass {
        guard let tle = satellite.tle else { return pass }

        let propagator = SGP4Propagator(tle: tle)

        // Refine AOS with binary search
        let refinedAOS = binarySearchForHorizon(
            propagator: propagator,
            groundStation: groundStation,
            start: pass.aos.addingTimeInterval(-60),
            end: pass.aos.addingTimeInterval(60),
            rising: true
        )

        // Refine LOS with binary search
        let refinedLOS = binarySearchForHorizon(
            propagator: propagator,
            groundStation: groundStation,
            start: pass.los.addingTimeInterval(-60),
            end: pass.los.addingTimeInterval(60),
            rising: false
        )

        // Refine max elevation with golden section search
        let (refinedMaxTime, refinedMaxEl, refinedMaxAz) = goldenSectionMaxElevation(
            propagator: propagator,
            groundStation: groundStation,
            start: refinedAOS,
            end: refinedLOS
        )

        // Get refined azimuths
        let aosPosition = propagator.getPosition(at: refinedAOS, from: groundStation)
        let losPosition = propagator.getPosition(at: refinedLOS, from: groundStation)

        return Pass(
            id: pass.id,
            satelliteId: pass.satelliteId,
            satelliteName: pass.satelliteName,
            aos: refinedAOS,
            aosAzimuth: aosPosition?.azimuth ?? pass.aosAzimuth,
            maxTime: refinedMaxTime,
            maxElevation: refinedMaxEl,
            maxAzimuth: refinedMaxAz,
            los: refinedLOS,
            losAzimuth: losPosition?.azimuth ?? pass.losAzimuth
        )
    }

    private func binarySearchForHorizon(
        propagator: SGP4Propagator,
        groundStation: GroundStation,
        start: Date,
        end: Date,
        rising: Bool
    ) -> Date {
        var low = start
        var high = end
        let tolerance: TimeInterval = 1.0  // 1 second accuracy

        while high.timeIntervalSince(low) > tolerance {
            let mid = low.addingTimeInterval(high.timeIntervalSince(low) / 2)

            if let position = propagator.getPosition(at: mid, from: groundStation) {
                let aboveHorizon = position.elevation > 0

                if rising {
                    if aboveHorizon {
                        high = mid
                    } else {
                        low = mid
                    }
                } else {
                    if aboveHorizon {
                        low = mid
                    } else {
                        high = mid
                    }
                }
            } else {
                break
            }
        }

        return low
    }

    private func goldenSectionMaxElevation(
        propagator: SGP4Propagator,
        groundStation: GroundStation,
        start: Date,
        end: Date
    ) -> (time: Date, elevation: Double, azimuth: Double) {
        let phi = (1 + sqrt(5)) / 2  // Golden ratio
        let tolerance: TimeInterval = 1.0

        var a = start
        var b = end

        var c = b.addingTimeInterval(-(b.timeIntervalSince(a) / phi))
        var d = a.addingTimeInterval(b.timeIntervalSince(a) / phi)

        while b.timeIntervalSince(a) > tolerance {
            let fcPos = propagator.getPosition(at: c, from: groundStation)
            let fdPos = propagator.getPosition(at: d, from: groundStation)

            let fc = fcPos?.elevation ?? 0
            let fd = fdPos?.elevation ?? 0

            if fc > fd {
                b = d
                d = c
                c = b.addingTimeInterval(-(b.timeIntervalSince(a) / phi))
            } else {
                a = c
                c = d
                d = a.addingTimeInterval(b.timeIntervalSince(a) / phi)
            }
        }

        let midTime = a.addingTimeInterval(b.timeIntervalSince(a) / 2)
        let midPos = propagator.getPosition(at: midTime, from: groundStation)

        return (midTime, midPos?.elevation ?? 0, midPos?.azimuth ?? 0)
    }
}
