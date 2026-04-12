import SwiftUI
import Accelerate

struct WaterfallView: View {
    let centerFrequency: Double
    let sampleRate: Double
    let spectrumData: [Float]

    @State private var waterfallHistory: [[Float]] = []
    @State private var maxHistoryLines = 200
    @State private var colorMap: ColorMap = .viridis
    @State private var minDb: Float = -100
    @State private var maxDb: Float = -20

    var body: some View {
        VStack(spacing: 0) {
            // Spectrum display
            GeometryReader { geometry in
                Canvas { context, size in
                    drawSpectrum(context: context, size: size)
                }
            }
            .frame(height: 150)
            .background(Color.black)

            // Frequency scale
            FrequencyScaleView(
                centerFrequency: centerFrequency,
                sampleRate: sampleRate
            )
            .frame(height: 30)

            // Waterfall display
            GeometryReader { geometry in
                Canvas { context, size in
                    drawWaterfall(context: context, size: size)
                }
            }
            .background(Color.black)

            // Controls
            HStack {
                Picker("Colors", selection: $colorMap) {
                    ForEach(ColorMap.allCases) { map in
                        Text(map.rawValue).tag(map)
                    }
                }
                .frame(width: 120)

                Spacer()

                HStack {
                    Text("Min:")
                    Slider(value: Binding(
                        get: { Double(minDb) },
                        set: { minDb = Float($0) }
                    ), in: -120...(-40))
                    .frame(width: 100)
                    Text("\(Int(minDb)) dB")
                        .frame(width: 50)
                }

                HStack {
                    Text("Max:")
                    Slider(value: Binding(
                        get: { Double(maxDb) },
                        set: { maxDb = Float($0) }
                    ), in: -60...0)
                    .frame(width: 100)
                    Text("\(Int(maxDb)) dB")
                        .frame(width: 50)
                }
            }
            .padding(8)
            .background(Color(NSColor.controlBackgroundColor))
        }
        .onChange(of: spectrumData) { _, newData in
            updateWaterfall(with: newData)
        }
    }

    private func drawSpectrum(context: GraphicsContext, size: CGSize) {
        guard !spectrumData.isEmpty else { return }
        guard size.width > 0, size.height > 0 else { return }

        let width = size.width
        let height = size.height
        let binCount = spectrumData.count
        guard binCount > 0 else { return }
        let binWidth = width / CGFloat(binCount)

        // Draw spectrum
        var path = Path()
        for (index, value) in spectrumData.enumerated() {
            let x = CGFloat(index) * binWidth
            let normalizedValue = normalize(value)
            let y = height - CGFloat(normalizedValue) * height

            if index == 0 {
                path.move(to: CGPoint(x: x, y: y))
            } else {
                path.addLine(to: CGPoint(x: x, y: y))
            }
        }

        // Fill under curve
        path.addLine(to: CGPoint(x: width, y: height))
        path.addLine(to: CGPoint(x: 0, y: height))
        path.closeSubpath()

        context.fill(path, with: .linearGradient(
            Gradient(colors: [.green.opacity(0.5), .green.opacity(0.1)]),
            startPoint: CGPoint(x: 0, y: 0),
            endPoint: CGPoint(x: 0, y: height)
        ))

        // Draw line
        var linePath = Path()
        for (index, value) in spectrumData.enumerated() {
            let x = CGFloat(index) * binWidth
            let normalizedValue = normalize(value)
            let y = height - CGFloat(normalizedValue) * height

            if index == 0 {
                linePath.move(to: CGPoint(x: x, y: y))
            } else {
                linePath.addLine(to: CGPoint(x: x, y: y))
            }
        }
        context.stroke(linePath, with: .color(.green), lineWidth: 1)

        // Draw grid
        let gridColor = Color.gray.opacity(0.3)
        for i in 1..<5 {
            let y = height * CGFloat(i) / 5
            var gridPath = Path()
            gridPath.move(to: CGPoint(x: 0, y: y))
            gridPath.addLine(to: CGPoint(x: width, y: y))
            context.stroke(gridPath, with: .color(gridColor), lineWidth: 0.5)

            // dB label
            let db = maxDb - (maxDb - minDb) * Float(i) / 5
            context.draw(
                Text("\(Int(db)) dB").font(.caption2).foregroundColor(.gray),
                at: CGPoint(x: 30, y: y)
            )
        }
    }

    private func drawWaterfall(context: GraphicsContext, size: CGSize) {
        guard !waterfallHistory.isEmpty else { return }
        guard size.width > 0, size.height > 0 else { return }
        guard maxHistoryLines > 0 else { return }

        let width = size.width
        let height = size.height
        let lineHeight = height / CGFloat(maxHistoryLines)

        for (lineIndex, lineData) in waterfallHistory.enumerated() {
            let y = CGFloat(lineIndex) * lineHeight
            let binWidth = width / CGFloat(lineData.count)

            for (binIndex, value) in lineData.enumerated() {
                let x = CGFloat(binIndex) * binWidth
                let normalizedValue = normalize(value)
                let color = colorMap.color(for: normalizedValue)

                context.fill(
                    Path(CGRect(x: x, y: y, width: binWidth + 1, height: lineHeight + 1)),
                    with: .color(color)
                )
            }
        }
    }

    private func updateWaterfall(with data: [Float]) {
        waterfallHistory.insert(data, at: 0)
        if waterfallHistory.count > maxHistoryLines {
            waterfallHistory.removeLast()
        }
    }

    private func normalize(_ value: Float) -> Float {
        let clamped = max(minDb, min(maxDb, value))
        return (clamped - minDb) / (maxDb - minDb)
    }
}

struct FrequencyScaleView: View {
    let centerFrequency: Double
    let sampleRate: Double

    var body: some View {
        GeometryReader { geometry in
            Canvas { context, size in
                let width = size.width
                let startFreq = centerFrequency - sampleRate / 2
                let endFreq = centerFrequency + sampleRate / 2

                // Draw tick marks and labels
                let tickCount = 9
                for i in 0..<tickCount {
                    let x = width * CGFloat(i) / CGFloat(tickCount - 1)
                    let freq = startFreq + (endFreq - startFreq) * Double(i) / Double(tickCount - 1)

                    // Tick mark
                    var tickPath = Path()
                    tickPath.move(to: CGPoint(x: x, y: 0))
                    tickPath.addLine(to: CGPoint(x: x, y: 5))
                    context.stroke(tickPath, with: .color(.gray), lineWidth: 1)

                    // Label
                    let label = formatFrequencyShort(freq)
                    context.draw(
                        Text(label).font(.caption2).foregroundColor(.gray),
                        at: CGPoint(x: x, y: 18)
                    )
                }
            }
        }
        .background(Color(NSColor.controlBackgroundColor))
    }

    private func formatFrequencyShort(_ freq: Double) -> String {
        let mhz = freq / 1_000_000
        return String(format: "%.3f", mhz)
    }
}

enum ColorMap: String, CaseIterable, Identifiable {
    case viridis = "Viridis"
    case plasma = "Plasma"
    case inferno = "Inferno"
    case grayscale = "Grayscale"

    var id: String { rawValue }

    func color(for value: Float) -> Color {
        let v = Double(max(0, min(1, value)))

        switch self {
        case .viridis:
            return viridisColor(v)
        case .plasma:
            return plasmaColor(v)
        case .inferno:
            return infernoColor(v)
        case .grayscale:
            return Color(white: v)
        }
    }

    private func viridisColor(_ v: Double) -> Color {
        let r = 0.267004 + v * (0.993248 - 0.267004)
        let g = 0.004874 + v * (0.906157 - 0.004874)
        let b = 0.329415 + v * (0.143936 - 0.329415)
        return Color(red: r, green: g, blue: b)
    }

    private func plasmaColor(_ v: Double) -> Color {
        let r = 0.050383 + v * (0.940015 - 0.050383)
        let g = 0.029803 + v * (0.975158 - 0.029803)
        let b = 0.527975 + v * (0.131326 - 0.527975)
        return Color(red: r, green: g, blue: b)
    }

    private func infernoColor(_ v: Double) -> Color {
        let r = 0.001462 + v * (0.988362 - 0.001462)
        let g = 0.000466 + v * (0.998364 - 0.000466)
        let b = 0.013866 + v * (0.644924 - 0.013866)
        return Color(red: r, green: g, blue: b)
    }
}

#Preview {
    WaterfallView(
        centerFrequency: 145_800_000,
        sampleRate: 2_400_000,
        spectrumData: (0..<512).map { _ in Float.random(in: -80...(-30)) }
    )
    .frame(width: 600, height: 400)
}
