import SwiftUI
import MapKit

struct SatelliteMapView: View {
    let satellites: [Satellite]
    let groundStation: GroundStation?
    let selectedSatelliteId: UUID?
    @Binding var cameraPosition: MapCameraPosition

    // Satellites that have valid positions
    private var satellitesWithPositions: [Satellite] {
        satellites.filter { $0.currentPosition != nil }
    }

    // The selected satellite (for ground track display)
    private var selectedSatellite: Satellite? {
        guard let id = selectedSatelliteId else { return nil }
        return satellites.first { $0.id == id }
    }

    var body: some View {
        Map(position: $cameraPosition) {
            // Ground station marker
            if let gs = groundStation {
                Marker(
                    "Ground Station",
                    systemImage: "antenna.radiowaves.left.and.right",
                    coordinate: CLLocationCoordinate2D(
                        latitude: gs.latitude,
                        longitude: gs.longitude
                    )
                )
                .tint(.red)
            }

            // Satellite markers - separate ForEach for proper Map content builder handling
            ForEach(satellitesWithPositions) { satellite in
                if let position = satellite.currentPosition {
                    Marker(
                        satellite.name,
                        systemImage: satellite.category.icon,
                        coordinate: CLLocationCoordinate2D(
                            latitude: position.latitude,
                            longitude: position.longitude
                        )
                    )
                    .tint(satellite.id == selectedSatelliteId ? .green : (position.elevation > 0 ? .orange : .blue))
                }
            }

            // Ground track - only for selected satellite, always green
            if let satellite = selectedSatellite,
               let track = satellite.groundTrack, track.count > 1 {
                MapPolyline(coordinates: track.map {
                    CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude)
                })
                .stroke(.green, lineWidth: 3)
            }

            // Footprint circle - only for selected satellite
            if let satellite = selectedSatellite,
               let position = satellite.currentPosition,
               let footprint = satellite.footprint {
                MapCircle(center: CLLocationCoordinate2D(
                    latitude: position.latitude,
                    longitude: position.longitude
                ), radius: footprint)
                .foregroundStyle(.green.opacity(0.15))
            }
        }
        .mapStyle(.hybrid(elevation: .realistic))
        .mapControls {
            MapCompass()
            MapScaleView()
            MapZoomStepper()
            MapPitchToggle()
        }
    }
}

struct GroundStationMarker: View {
    var body: some View {
        ZStack {
            Circle()
                .fill(.red.opacity(0.3))
                .frame(width: 30, height: 30)

            Circle()
                .fill(.red)
                .frame(width: 12, height: 12)

            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.system(size: 8))
                .foregroundColor(.white)
        }
    }
}

struct SatelliteMarker: View {
    let satellite: Satellite
    let isVisible: Bool

    var body: some View {
        VStack(spacing: 2) {
            ZStack {
                Circle()
                    .fill(isVisible ? .green : .blue)
                    .frame(width: 24, height: 24)

                Image(systemName: satellite.category.icon)
                    .font(.system(size: 12))
                    .foregroundColor(.white)
            }

            Text(satellite.name)
                .font(.caption2)
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(Color.black.opacity(0.6))
                .foregroundColor(.white)
                .cornerRadius(4)
        }
    }
}

struct PolarPlotView: View {
    let satellite: Satellite?
    let groundStation: GroundStation?

    var body: some View {
        GeometryReader { geometry in
            let size = min(geometry.size.width, geometry.size.height)
            let center = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
            let radius = size / 2 - 30

            ZStack {
                // Background grid
                PolarGrid(center: center, radius: radius)

                // Satellite position
                if let sat = satellite, let position = sat.currentPosition, position.elevation > 0 {
                    let point = polarToCartesian(
                        azimuth: position.azimuth,
                        elevation: position.elevation,
                        center: center,
                        radius: radius
                    )

                    Circle()
                        .fill(Color.green)
                        .frame(width: 12, height: 12)
                        .position(point)

                    // Track line (if available)
                    if let track = sat.passTrack, track.count > 1 {
                        Path { path in
                            var started = false
                            for pos in track {
                                if pos.elevation > 0 {
                                    let pt = polarToCartesian(
                                        azimuth: pos.azimuth,
                                        elevation: pos.elevation,
                                        center: center,
                                        radius: radius
                                    )
                                    if !started {
                                        path.move(to: pt)
                                        started = true
                                    } else {
                                        path.addLine(to: pt)
                                    }
                                }
                            }
                        }
                        .stroke(Color.green.opacity(0.5), lineWidth: 2)
                    }
                }

                // Cardinal directions
                Text("N")
                    .font(.caption)
                    .position(x: center.x, y: center.y - radius - 15)
                Text("S")
                    .font(.caption)
                    .position(x: center.x, y: center.y + radius + 15)
                Text("E")
                    .font(.caption)
                    .position(x: center.x + radius + 15, y: center.y)
                Text("W")
                    .font(.caption)
                    .position(x: center.x - radius - 15, y: center.y)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func polarToCartesian(azimuth: Double, elevation: Double, center: CGPoint, radius: CGFloat) -> CGPoint {
        // Convert azimuth to radians (0° = North, clockwise)
        let azRad = (azimuth - 90) * .pi / 180

        // Convert elevation to radial distance (90° at center, 0° at edge)
        let r = radius * (90 - elevation) / 90

        return CGPoint(
            x: center.x + CGFloat(r) * cos(CGFloat(azRad)),
            y: center.y + CGFloat(r) * sin(CGFloat(azRad))
        )
    }
}

struct PolarGrid: View {
    let center: CGPoint
    let radius: CGFloat

    var body: some View {
        Canvas { context, size in
            // Elevation circles
            for elevation in stride(from: 0, through: 90, by: 30) {
                let r = radius * CGFloat(90 - elevation) / 90
                let rect = CGRect(
                    x: center.x - r,
                    y: center.y - r,
                    width: r * 2,
                    height: r * 2
                )
                context.stroke(
                    Path(ellipseIn: rect),
                    with: .color(.gray.opacity(0.3)),
                    lineWidth: 1
                )

                // Elevation label
                if elevation > 0 && elevation < 90 {
                    context.draw(
                        Text("\(elevation)°").font(.caption2).foregroundColor(.gray),
                        at: CGPoint(x: center.x + r + 12, y: center.y)
                    )
                }
            }

            // Azimuth lines
            for azimuth in stride(from: 0, through: 330, by: 30) {
                let azRad = (Double(azimuth) - 90) * .pi / 180
                let endX = center.x + radius * CGFloat(cos(azRad))
                let endY = center.y + radius * CGFloat(sin(azRad))

                var path = Path()
                path.move(to: center)
                path.addLine(to: CGPoint(x: endX, y: endY))
                context.stroke(path, with: .color(.gray.opacity(0.3)), lineWidth: 1)
            }
        }
    }
}

// MARK: - Pass Polar Plot View
// Displays a satellite pass track on a polar plot using AOS, MAX, and LOS points

struct PassPolarPlotView: View {
    let pass: Pass

    var body: some View {
        GeometryReader { geometry in
            let size = min(geometry.size.width, geometry.size.height)
            let center = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
            let radius = size / 2 - 30

            ZStack {
                // Background grid
                PolarGrid(center: center, radius: radius)

                // Pass track - interpolated arc from AOS through MAX to LOS
                Path { path in
                    // Generate interpolated points along the pass
                    let points = interpolatePassTrack(pass: pass, numPoints: 30)

                    var started = false
                    for (azimuth, elevation) in points {
                        let pt = polarToCartesian(
                            azimuth: azimuth,
                            elevation: elevation,
                            center: center,
                            radius: radius
                        )
                        if !started {
                            path.move(to: pt)
                            started = true
                        } else {
                            path.addLine(to: pt)
                        }
                    }
                }
                .stroke(Color.green, lineWidth: 3)

                // AOS marker
                let aosPoint = polarToCartesian(
                    azimuth: pass.aosAzimuth,
                    elevation: 0,
                    center: center,
                    radius: radius
                )
                Circle()
                    .fill(Color.green)
                    .frame(width: 8, height: 8)
                    .position(aosPoint)

                Text("AOS")
                    .font(.caption2)
                    .foregroundColor(.green)
                    .position(x: aosPoint.x, y: aosPoint.y + 12)

                // MAX marker
                let maxPoint = polarToCartesian(
                    azimuth: pass.maxAzimuth,
                    elevation: pass.maxElevation,
                    center: center,
                    radius: radius
                )
                Circle()
                    .fill(Color.yellow)
                    .frame(width: 10, height: 10)
                    .position(maxPoint)

                Text(String(format: "%.0f°", pass.maxElevation))
                    .font(.caption2)
                    .foregroundColor(.yellow)
                    .position(x: maxPoint.x, y: maxPoint.y - 12)

                // LOS marker
                let losPoint = polarToCartesian(
                    azimuth: pass.losAzimuth,
                    elevation: 0,
                    center: center,
                    radius: radius
                )
                Circle()
                    .fill(Color.red)
                    .frame(width: 8, height: 8)
                    .position(losPoint)

                Text("LOS")
                    .font(.caption2)
                    .foregroundColor(.red)
                    .position(x: losPoint.x, y: losPoint.y + 12)

                // Cardinal directions
                Text("N")
                    .font(.caption)
                    .position(x: center.x, y: center.y - radius - 15)
                Text("S")
                    .font(.caption)
                    .position(x: center.x, y: center.y + radius + 15)
                Text("E")
                    .font(.caption)
                    .position(x: center.x + radius + 15, y: center.y)
                Text("W")
                    .font(.caption)
                    .position(x: center.x - radius - 15, y: center.y)
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }

    private func polarToCartesian(azimuth: Double, elevation: Double, center: CGPoint, radius: CGFloat) -> CGPoint {
        // Convert azimuth to radians (0° = North, clockwise)
        let azRad = (azimuth - 90) * .pi / 180

        // Convert elevation to radial distance (90° at center, 0° at edge)
        let r = radius * (90 - elevation) / 90

        return CGPoint(
            x: center.x + CGFloat(r) * cos(CGFloat(azRad)),
            y: center.y + CGFloat(r) * sin(CGFloat(azRad))
        )
    }

    /// Interpolates points along the pass track from AOS through MAX to LOS
    private func interpolatePassTrack(pass: Pass, numPoints: Int) -> [(azimuth: Double, elevation: Double)] {
        var points: [(Double, Double)] = []

        // Simple interpolation: AOS -> MAX -> LOS
        // This creates a parabolic-like elevation profile

        let halfPoints = numPoints / 2

        // AOS to MAX
        for i in 0...halfPoints {
            let t = Double(i) / Double(halfPoints)
            let azimuth = interpolateAzimuth(from: pass.aosAzimuth, to: pass.maxAzimuth, t: t)
            // Elevation follows roughly a sine curve
            let elevation = pass.maxElevation * sin(t * .pi / 2)
            points.append((azimuth, elevation))
        }

        // MAX to LOS
        for i in 1...halfPoints {
            let t = Double(i) / Double(halfPoints)
            let azimuth = interpolateAzimuth(from: pass.maxAzimuth, to: pass.losAzimuth, t: t)
            // Elevation follows roughly a cosine decay
            let elevation = pass.maxElevation * cos(t * .pi / 2)
            points.append((azimuth, max(0, elevation)))
        }

        return points
    }

    /// Interpolates azimuth, handling the 360/0 degree wrap-around
    private func interpolateAzimuth(from: Double, to: Double, t: Double) -> Double {
        var delta = to - from

        // Handle wrap-around (e.g., 350° to 10°)
        if delta > 180 {
            delta -= 360
        } else if delta < -180 {
            delta += 360
        }

        var result = from + delta * t

        // Normalize to 0-360
        if result < 0 {
            result += 360
        } else if result >= 360 {
            result -= 360
        }

        return result
    }
}

#Preview {
    VStack {
        SatelliteMapView(
            satellites: [],
            groundStation: GroundStation(
                name: "Home",
                latitude: 40.7128,
                longitude: -74.0060,
                altitude: 10
            ),
            selectedSatelliteId: nil,
            cameraPosition: .constant(.automatic)
        )
        .frame(height: 400)

        PolarPlotView(satellite: nil, groundStation: nil)
            .frame(width: 300, height: 300)
            .padding()
    }
}
