import Foundation

class DopplerCalculator {
    // Speed of light in m/s
    private static let speedOfLight: Double = 299_792_458.0

    /// Calculate Doppler shift for a given frequency and range rate
    /// - Parameters:
    ///   - frequency: Base frequency in Hz
    ///   - rangeRate: Range rate in km/s (positive = receding, negative = approaching)
    /// - Returns: Doppler shift in Hz (positive = frequency increase, negative = frequency decrease)
    static func calculateDopplerShift(frequency: Double, rangeRate: Double) -> Double {
        // Doppler formula: Δf = -f * (v/c)
        // Negative because approaching (negative range rate) increases frequency
        let rangeRateMetersPerSecond = rangeRate * 1000  // Convert km/s to m/s
        return -frequency * (rangeRateMetersPerSecond / speedOfLight)
    }

    /// Calculate corrected frequency accounting for Doppler shift
    /// - Parameters:
    ///   - baseFrequency: Base/nominal frequency in Hz
    ///   - rangeRate: Range rate in km/s
    /// - Returns: Doppler-corrected frequency in Hz
    static func calculateCorrectedFrequency(baseFrequency: Double, rangeRate: Double) -> Double {
        let shift = calculateDopplerShift(frequency: baseFrequency, rangeRate: rangeRate)
        return baseFrequency + shift
    }

    /// Calculate the frequency to transmit on to be received at the desired frequency
    /// This is used for uplink Doppler correction
    /// - Parameters:
    ///   - desiredFrequency: Frequency you want to be received at (in Hz)
    ///   - rangeRate: Range rate in km/s
    /// - Returns: Frequency to transmit on (in Hz)
    static func calculateUplinkFrequency(desiredFrequency: Double, rangeRate: Double) -> Double {
        // For uplink, we need to pre-compensate
        // If satellite is approaching (negative range rate), it will see higher frequency
        // So we need to transmit lower to compensate
        let shift = calculateDopplerShift(frequency: desiredFrequency, rangeRate: rangeRate)
        return desiredFrequency - shift
    }

    /// Calculate the maximum Doppler shift for a pass
    /// - Parameters:
    ///   - frequency: Base frequency in Hz
    ///   - altitude: Satellite altitude in km
    ///   - maxElevation: Maximum elevation of pass in degrees
    /// - Returns: Maximum Doppler shift in Hz (approximate)
    static func calculateMaxDopplerShift(frequency: Double, altitude: Double, maxElevation: Double) -> Double {
        // Approximate orbital velocity based on altitude
        let earthRadius = 6371.0  // km
        let mu = 398600.4418  // km³/s² (Earth gravitational parameter)
        let semiMajorAxis = earthRadius + altitude

        let orbitalVelocity = sqrt(mu / semiMajorAxis)  // km/s

        // Maximum range rate occurs near horizon
        // Approximation: max range rate ≈ orbital velocity * cos(elevation)
        let maxRangeRate = orbitalVelocity * cos(maxElevation * .pi / 180)

        return abs(calculateDopplerShift(frequency: frequency, rangeRate: maxRangeRate))
    }

    /// Create a Doppler curve prediction for a pass
    /// - Parameters:
    ///   - frequency: Base frequency in Hz
    ///   - pass: The satellite pass
    ///   - satellite: The satellite
    ///   - groundStation: Observer's ground station
    /// - Returns: Array of (time, dopplerShift) tuples
    static func calculateDopplerCurve(
        frequency: Double,
        pass: Pass,
        propagator: SGP4Propagator,
        groundStation: GroundStation,
        stepSize: TimeInterval = 10
    ) -> [(time: Date, shift: Double)] {
        var curve: [(Date, Double)] = []
        var currentTime = pass.aos

        while currentTime <= pass.los {
            if let position = propagator.getPosition(at: currentTime, from: groundStation) {
                let shift = calculateDopplerShift(frequency: frequency, rangeRate: position.rangeRate)
                curve.append((currentTime, shift))
            }
            currentTime = currentTime.addingTimeInterval(stepSize)
        }

        return curve
    }
}

/// Extension for convenient Doppler calculations on satellite positions
extension SatellitePosition {
    /// Calculate Doppler shift for a given frequency at this position
    func dopplerShift(for frequency: Double) -> Double {
        DopplerCalculator.calculateDopplerShift(frequency: frequency, rangeRate: rangeRate)
    }

    /// Calculate corrected downlink frequency
    func correctedDownlinkFrequency(_ baseFrequency: Double) -> Double {
        DopplerCalculator.calculateCorrectedFrequency(baseFrequency: baseFrequency, rangeRate: rangeRate)
    }

    /// Calculate transmit frequency for uplink
    func correctedUplinkFrequency(_ desiredFrequency: Double) -> Double {
        DopplerCalculator.calculateUplinkFrequency(desiredFrequency: desiredFrequency, rangeRate: rangeRate)
    }
}
