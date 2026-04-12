import SwiftUI

struct SDRView: View {
    @EnvironmentObject var appState: AppState
    @StateObject private var rtlController = RTLSDRController()
    @StateObject private var plutoController = PlutoSDRController()
    @StateObject private var demodulator = SDRDemodulator()

    @State private var selectedSDR: SDRType = .rtlsdr
    @State private var centerFrequency: Double = 145_800_000
    @State private var sampleRate: Int = 2_400_000
    @State private var gain: Double = 30
    @State private var isRunning = false

    // Audio controls
    @State private var audioEnabled = false
    @State private var audioVolume: Float = 0.7
    @State private var demodMode: SDRDemodulator.DemodulationMode = .fm

    var activeController: any SDRController {
        switch selectedSDR {
        case .rtlsdr:
            return rtlController
        case .plutosdr:
            return plutoController
        default:
            return rtlController
        }
    }

    var body: some View {
        VSplitView {
            // Controls and waterfall
            HSplitView {
                // SDR Controls
                VStack(spacing: 16) {
                    // SDR Selection and status
                    GroupBox("SDR Device") {
                        VStack(spacing: 12) {
                            HStack {
                                Picker("Device", selection: $selectedSDR) {
                                    Text("RTL-SDR").tag(SDRType.rtlsdr)
                                    Text("PlutoSDR").tag(SDRType.plutosdr)
                                }
                                .pickerStyle(.segmented)
                                .frame(width: 200)

                                Spacer()

                                Circle()
                                    .fill(isRunning ? Color.green : Color.red)
                                    .frame(width: 10, height: 10)

                                Text(isRunning ? "Running" : "Stopped")
                                    .foregroundColor(.secondary)
                            }

                            HStack {
                                Button(isRunning ? "Stop" : "Start") {
                                    toggleSDR()
                                }
                                .buttonStyle(.bordered)
                                .tint(isRunning ? .red : .green)

                                Button("Detect Devices") {
                                    detectDevices()
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    // Frequency control
                    GroupBox("Frequency") {
                        VStack(spacing: 12) {
                            HStack {
                                Text(formatFrequency(centerFrequency))
                                    .font(.system(size: 32, weight: .bold, design: .monospaced))

                                Spacer()

                                VStack(alignment: .trailing) {
                                    Text("Sample Rate")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                    Text(formatSampleRate(sampleRate))
                                        .font(.caption.monospacedDigit())
                                }
                            }

                            Divider()

                            // Frequency adjustment
                            HStack {
                                Button("-1M") { adjustFrequency(-1_000_000) }
                                Button("-100k") { adjustFrequency(-100_000) }
                                Button("-10k") { adjustFrequency(-10_000) }
                                Button("-1k") { adjustFrequency(-1_000) }

                                Spacer()

                                Button("+1k") { adjustFrequency(1_000) }
                                Button("+10k") { adjustFrequency(10_000) }
                                Button("+100k") { adjustFrequency(100_000) }
                                Button("+1M") { adjustFrequency(1_000_000) }
                            }
                            .buttonStyle(.bordered)
                            .font(.caption)
                        }
                        .padding(.vertical, 4)
                    }

                    // Gain control
                    GroupBox("Gain") {
                        VStack(spacing: 8) {
                            HStack {
                                Text("RF Gain")
                                Slider(value: $gain, in: 0...50, step: 1)
                                Text("\(Int(gain)) dB")
                                    .monospacedDigit()
                                    .frame(width: 50)
                            }

                            Toggle("AGC", isOn: .constant(false))
                        }
                        .padding(.vertical, 4)
                    }

                    // Audio demodulation controls
                    GroupBox("Audio") {
                        VStack(spacing: 12) {
                            HStack {
                                Toggle("Enable Audio", isOn: $audioEnabled)
                                    .toggleStyle(.switch)

                                Spacer()

                                if audioEnabled && demodulator.isPlaying {
                                    // Audio level meter
                                    HStack(spacing: 2) {
                                        ForEach(0..<10, id: \.self) { i in
                                            Rectangle()
                                                .fill(audioLevelColor(i))
                                                .frame(width: 6, height: 12)
                                                .opacity(Float(i) / 10 < demodulator.audioLevel ? 1.0 : 0.2)
                                        }
                                    }
                                }
                            }

                            Divider()

                            HStack {
                                Text("Mode")
                                Picker("Mode", selection: $demodMode) {
                                    ForEach(SDRDemodulator.DemodulationMode.allCases) { mode in
                                        Text(mode.rawValue).tag(mode)
                                    }
                                }
                                .pickerStyle(.segmented)
                                .frame(width: 250)
                            }

                            HStack {
                                Text("Volume")
                                Slider(value: $audioVolume, in: 0...1)
                                Image(systemName: volumeIcon)
                                    .frame(width: 20)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .onChange(of: audioEnabled) { _, enabled in
                        toggleAudio(enabled: enabled)
                    }
                    .onChange(of: demodMode) { _, mode in
                        demodulator.setMode(mode)
                    }
                    .onChange(of: audioVolume) { _, volume in
                        demodulator.setVolume(volume)
                    }

                    // Sample rate
                    GroupBox("Sample Rate") {
                        Picker("Rate", selection: $sampleRate) {
                            Text("1.024 MHz").tag(1_024_000)
                            Text("2.048 MHz").tag(2_048_000)
                            Text("2.4 MHz").tag(2_400_000)
                            Text("3.2 MHz").tag(3_200_000)
                        }
                        .pickerStyle(.segmented)
                        .padding(.vertical, 4)
                    }

                    Spacer()
                }
                .padding()
                .frame(minWidth: 380)

                // Waterfall display
                VStack(spacing: 0) {
                    WaterfallView(
                        centerFrequency: centerFrequency,
                        sampleRate: Double(sampleRate),
                        spectrumData: rtlController.spectrumData
                    )
                }
                .frame(minWidth: 400)
            }

            // Recording controls
            HStack {
                GroupBox("Recording") {
                    HStack {
                        Button {
                            appState.isRecording.toggle()
                        } label: {
                            Label(appState.isRecording ? "Stop Recording" : "Start Recording",
                                  systemImage: appState.isRecording ? "stop.circle.fill" : "record.circle")
                        }
                        .buttonStyle(.bordered)
                        .tint(appState.isRecording ? .red : .orange)

                        Divider()
                            .frame(height: 20)

                        Picker("Format", selection: $appState.recordingFormat) {
                            ForEach(RecordingFormat.allCases) { format in
                                Text(format.rawValue).tag(format)
                            }
                        }
                        .frame(width: 100)

                        Picker("IQ", selection: $appState.iqFormat) {
                            ForEach(IQFormat.allCases) { format in
                                Text(format.fileExtension).tag(format)
                            }
                        }
                        .frame(width: 100)

                        Spacer()

                        if appState.isRecording {
                            HStack {
                                Circle()
                                    .fill(Color.red)
                                    .frame(width: 8, height: 8)
                                Text("Recording...")
                                    .foregroundColor(.red)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            .padding()
            .frame(height: 80)
        }
        .onChange(of: centerFrequency) { _, newValue in
            if isRunning {
                rtlController.setFrequency(newValue)
            }
        }
        .onChange(of: gain) { _, newValue in
            if isRunning {
                rtlController.setGain(newValue)
            }
        }
        .onChange(of: sampleRate) { _, newValue in
            demodulator.setSampleRate(Double(newValue))
        }
        .onAppear {
            setupDemodulator()
        }
    }

    private var volumeIcon: String {
        if audioVolume == 0 {
            return "speaker.slash"
        } else if audioVolume < 0.33 {
            return "speaker.wave.1"
        } else if audioVolume < 0.66 {
            return "speaker.wave.2"
        } else {
            return "speaker.wave.3"
        }
    }

    private func audioLevelColor(_ index: Int) -> Color {
        if index < 6 {
            return .green
        } else if index < 8 {
            return .yellow
        } else {
            return .red
        }
    }

    private func setupDemodulator() {
        // Configure demodulator
        demodulator.setSampleRate(Double(sampleRate))
        demodulator.setMode(demodMode)
        demodulator.setVolume(audioVolume)

        // Connect RTL-SDR sample callback to demodulator
        rtlController.sampleCallback = { [weak demodulator] samples in
            demodulator?.processUInt8IQ(samples)
        }
    }

    private func toggleAudio(enabled: Bool) {
        if enabled {
            do {
                try demodulator.startAudio()
            } catch {
                print("Failed to start audio: \(error)")
                audioEnabled = false
            }
        } else {
            demodulator.stopAudio()
        }
    }

    private func toggleSDR() {
        if isRunning {
            rtlController.stop()
            isRunning = false
            if audioEnabled {
                demodulator.stopAudio()
                audioEnabled = false
            }
        } else {
            rtlController.start(frequency: centerFrequency, sampleRate: sampleRate, gain: gain)
            isRunning = true
        }
    }

    private func detectDevices() {
        rtlController.detectDevices()
    }

    private func adjustFrequency(_ delta: Double) {
        centerFrequency += delta
    }

    private func formatFrequency(_ freq: Double) -> String {
        if freq >= 1_000_000_000 {
            return String(format: "%.6f GHz", freq / 1_000_000_000)
        } else {
            return String(format: "%.6f MHz", freq / 1_000_000)
        }
    }

    private func formatSampleRate(_ rate: Int) -> String {
        if rate >= 1_000_000 {
            return String(format: "%.3f MHz", Double(rate) / 1_000_000)
        } else {
            return String(format: "%.0f kHz", Double(rate) / 1_000)
        }
    }
}

protocol SDRController: ObservableObject {
    var isRunning: Bool { get }
    var spectrumData: [Float] { get }

    func start(frequency: Double, sampleRate: Int, gain: Double)
    func stop()
    func setFrequency(_ frequency: Double)
    func setGain(_ gain: Double)
}

#Preview {
    SDRView()
        .environmentObject(AppState())
}
