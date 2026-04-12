import SwiftUI
import AVFoundation
import Accelerate

struct SpectrogramView: View {
    let audioURL: URL?
    @State private var spectrogramData: [[Float]] = []
    @State private var isLoading = false
    @State private var playbackPosition: Double = 0
    @State private var duration: Double = 0
    @State private var isPlaying = false

    @StateObject private var audioPlayer = AudioPlayerController()

    var body: some View {
        VStack(spacing: 0) {
            // Spectrogram display
            GeometryReader { geometry in
                Canvas { context, size in
                    drawSpectrogram(context: context, size: size)
                }
                .overlay {
                    // Playback position indicator
                    if duration > 0 {
                        GeometryReader { geo in
                            Rectangle()
                                .fill(Color.white.opacity(0.8))
                                .frame(width: 2)
                                .offset(x: geo.size.width * CGFloat(playbackPosition / duration))
                        }
                    }
                }
            }
            .background(Color.black)

            // Time scale
            TimeScaleView(duration: duration)
                .frame(height: 25)

            // Playback controls
            HStack {
                Button {
                    if isPlaying {
                        audioPlayer.pause()
                    } else {
                        audioPlayer.play()
                    }
                    isPlaying.toggle()
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                }
                .buttonStyle(.bordered)
                .disabled(audioURL == nil)

                Button {
                    audioPlayer.stop()
                    playbackPosition = 0
                    isPlaying = false
                } label: {
                    Image(systemName: "stop.fill")
                }
                .buttonStyle(.bordered)
                .disabled(audioURL == nil)

                Slider(value: $playbackPosition, in: 0...max(1, duration)) { editing in
                    if !editing {
                        audioPlayer.seek(to: playbackPosition)
                    }
                }

                Text(formatTime(playbackPosition))
                    .monospacedDigit()
                    .frame(width: 60)

                Text("/")
                    .foregroundColor(.secondary)

                Text(formatTime(duration))
                    .monospacedDigit()
                    .frame(width: 60)
                    .foregroundColor(.secondary)
            }
            .padding(8)
            .background(Color(NSColor.controlBackgroundColor))
        }
        .onChange(of: audioURL) { _, newURL in
            if let url = newURL {
                loadAudio(from: url)
            }
        }
        .onReceive(audioPlayer.$currentTime) { time in
            playbackPosition = time
        }
        .onReceive(audioPlayer.$isPlaying) { playing in
            isPlaying = playing
        }
    }

    private func drawSpectrogram(context: GraphicsContext, size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }

        guard !spectrogramData.isEmpty else {
            // Draw placeholder
            context.draw(
                Text("Load an audio file to view spectrogram")
                    .foregroundColor(.gray),
                at: CGPoint(x: size.width / 2, y: size.height / 2)
            )
            return
        }

        let width = size.width
        let height = size.height
        let timeSteps = spectrogramData.count
        guard timeSteps > 0, !spectrogramData[0].isEmpty else { return }
        let freqBins = spectrogramData[0].count

        let pixelWidth = width / CGFloat(timeSteps)
        let pixelHeight = height / CGFloat(freqBins)

        for (timeIndex, spectrum) in spectrogramData.enumerated() {
            let x = CGFloat(timeIndex) * pixelWidth

            for (freqIndex, value) in spectrum.enumerated() {
                // Invert Y axis (low frequencies at bottom)
                let y = height - CGFloat(freqIndex + 1) * pixelHeight
                let normalizedValue = normalize(value)
                let color = spectrogramColor(for: normalizedValue)

                context.fill(
                    Path(CGRect(x: x, y: y, width: pixelWidth + 1, height: pixelHeight + 1)),
                    with: .color(color)
                )
            }
        }
    }

    private func normalize(_ value: Float) -> Float {
        let minDb: Float = -80
        let maxDb: Float = 0
        let clamped = max(minDb, min(maxDb, value))
        return (clamped - minDb) / (maxDb - minDb)
    }

    private func spectrogramColor(for value: Float) -> Color {
        let v = Double(value)
        // Inferno-like colormap
        let r = min(1.0, v * 2)
        let g = max(0, min(1.0, (v - 0.25) * 2))
        let b = max(0, min(1.0, (v - 0.5) * 2))
        return Color(red: r, green: g, blue: b)
    }

    private func loadAudio(from url: URL) {
        isLoading = true

        Task {
            do {
                let audioFile = try AVAudioFile(forReading: url)
                duration = Double(audioFile.length) / audioFile.processingFormat.sampleRate

                // Generate spectrogram data
                let spectrogram = try await generateSpectrogram(from: audioFile)

                await MainActor.run {
                    spectrogramData = spectrogram
                    isLoading = false
                    audioPlayer.loadAudio(from: url)
                }
            } catch {
                await MainActor.run {
                    isLoading = false
                }
            }
        }
    }

    private func generateSpectrogram(from audioFile: AVAudioFile) async throws -> [[Float]] {
        let format = audioFile.processingFormat
        let frameCount = AVAudioFrameCount(audioFile.length)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount)!

        try audioFile.read(into: buffer)

        guard let channelData = buffer.floatChannelData?[0] else {
            return []
        }

        let fftSize = 1024
        let hopSize = 512
        let sampleCount = Int(buffer.frameLength)
        var spectrogram: [[Float]] = []

        let windowSize = fftSize
        var window = [Float](repeating: 0, count: windowSize)
        vDSP_hann_window(&window, vDSP_Length(windowSize), Int32(vDSP_HANN_NORM))

        for start in stride(from: 0, to: sampleCount - fftSize, by: hopSize) {
            var frame = [Float](repeating: 0, count: fftSize)

            // Apply window
            for i in 0..<fftSize {
                frame[i] = channelData[start + i] * window[i]
            }

            // Compute magnitude spectrum (simplified)
            let magnitudes = computeMagnitudeSpectrum(frame)
            spectrogram.append(magnitudes)
        }

        return spectrogram
    }

    private func computeMagnitudeSpectrum(_ frame: [Float]) -> [Float] {
        let n = frame.count
        let log2n = vDSP_Length(log2(Float(n)))

        guard let fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
            return [Float](repeating: -80, count: n / 2)
        }
        defer { vDSP_destroy_fftsetup(fftSetup) }

        // Prepare split complex buffer
        var realp = [Float](repeating: 0, count: n / 2)
        var imagp = [Float](repeating: 0, count: n / 2)

        // Convert to split complex format and perform FFT using proper pointer scopes
        realp.withUnsafeMutableBufferPointer { realpPtr in
            imagp.withUnsafeMutableBufferPointer { imagpPtr in
                var splitComplex = DSPSplitComplex(realp: realpPtr.baseAddress!, imagp: imagpPtr.baseAddress!)

                // Convert input to split complex
                frame.withUnsafeBufferPointer { framePtr in
                    framePtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: n / 2) { complexPtr in
                        vDSP_ctoz(complexPtr, 2, &splitComplex, 1, vDSP_Length(n / 2))
                    }
                }

                // Perform FFT
                vDSP_fft_zrip(fftSetup, &splitComplex, 1, log2n, FFTDirection(kFFTDirection_Forward))

                // Scale the result
                var scale: Float = 1.0 / Float(n)
                vDSP_vsmul(realpPtr.baseAddress!, 1, &scale, realpPtr.baseAddress!, 1, vDSP_Length(n / 2))
                vDSP_vsmul(imagpPtr.baseAddress!, 1, &scale, imagpPtr.baseAddress!, 1, vDSP_Length(n / 2))
            }
        }

        // Calculate magnitudes in dB
        var magnitudes = [Float](repeating: 0, count: n / 2)
        realp.withUnsafeMutableBufferPointer { realpPtr in
            imagp.withUnsafeMutableBufferPointer { imagpPtr in
                var splitComplex = DSPSplitComplex(realp: realpPtr.baseAddress!, imagp: imagpPtr.baseAddress!)
                vDSP_zvabs(&splitComplex, 1, &magnitudes, 1, vDSP_Length(n / 2))
            }
        }

        // Convert to dB
        var one: Float = 1e-10
        vDSP_vsadd(magnitudes, 1, &one, &magnitudes, 1, vDSP_Length(n / 2))
        var twentyOverLn10: Float = 8.685889638  // 20 / ln(10)
        vvlogf(&magnitudes, magnitudes, [Int32(n / 2)])
        vDSP_vsmul(magnitudes, 1, &twentyOverLn10, &magnitudes, 1, vDSP_Length(n / 2))

        return magnitudes
    }

    private func formatTime(_ seconds: Double) -> String {
        let mins = Int(seconds) / 60
        let secs = Int(seconds) % 60
        return String(format: "%d:%02d", mins, secs)
    }
}

struct TimeScaleView: View {
    let duration: Double

    var body: some View {
        GeometryReader { geometry in
            Canvas { context, size in
                let width = size.width
                let tickCount = max(1, Int(duration / 10) + 1)

                for i in 0...tickCount {
                    let x = width * CGFloat(i) / CGFloat(tickCount)
                    let time = duration * Double(i) / Double(tickCount)

                    // Tick
                    var tickPath = Path()
                    tickPath.move(to: CGPoint(x: x, y: 0))
                    tickPath.addLine(to: CGPoint(x: x, y: 5))
                    context.stroke(tickPath, with: .color(.gray), lineWidth: 1)

                    // Label
                    let label = formatTime(time)
                    context.draw(
                        Text(label).font(.caption2).foregroundColor(.gray),
                        at: CGPoint(x: x, y: 15)
                    )
                }
            }
        }
        .background(Color(NSColor.controlBackgroundColor))
    }

    private func formatTime(_ seconds: Double) -> String {
        let mins = Int(seconds) / 60
        let secs = Int(seconds) % 60
        return String(format: "%d:%02d", mins, secs)
    }
}

class AudioPlayerController: ObservableObject {
    private var audioPlayer: AVAudioPlayer?

    @Published var currentTime: Double = 0
    @Published var isPlaying: Bool = false

    private var timer: Timer?

    func loadAudio(from url: URL) {
        do {
            audioPlayer = try AVAudioPlayer(contentsOf: url)
            audioPlayer?.prepareToPlay()
        } catch {
            print("Failed to load audio: \(error)")
        }
    }

    func play() {
        audioPlayer?.play()
        isPlaying = true
        startTimer()
    }

    func pause() {
        audioPlayer?.pause()
        isPlaying = false
        stopTimer()
    }

    func stop() {
        audioPlayer?.stop()
        audioPlayer?.currentTime = 0
        currentTime = 0
        isPlaying = false
        stopTimer()
    }

    func seek(to time: Double) {
        audioPlayer?.currentTime = time
        currentTime = time
    }

    private func startTimer() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            let newTime = self.audioPlayer?.currentTime ?? 0
            let stillPlaying = self.audioPlayer?.isPlaying ?? false

            DispatchQueue.main.async {
                self.currentTime = newTime
                if !stillPlaying {
                    self.isPlaying = false
                    self.stopTimer()
                }
            }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }
}

#Preview {
    SpectrogramView(audioURL: nil)
        .frame(width: 600, height: 400)
}
