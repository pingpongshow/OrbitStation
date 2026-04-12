import Foundation
import Accelerate
import AVFoundation
import AudioToolbox

/// SDR Demodulator for converting IQ samples to audio
/// Supports AM, FM, USB, LSB, and FM-N modes
class SDRDemodulator: ObservableObject {
    @Published var isPlaying = false
    @Published var audioLevel: Float = 0
    @Published var currentMode: DemodulationMode = .fm

    // Audio output
    private var audioEngine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var mixerNode: AVAudioMixerNode?

    // Demodulation parameters
    private var sampleRate: Double = 2_400_000
    private var audioSampleRate: Double = 48000
    private var decimationFactor: Int = 50

    // FM demodulation state
    private var lastPhase: Float = 0

    // SSB demodulation (Hilbert transform / Weaver method)
    private var bfoFrequency: Double = 1500  // Beat frequency oscillator
    private var bfoPhase: Double = 0
    private var filterCoeffs: [Float] = []

    // Low-pass filter state
    private var filterTaps = 64
    private var lpfBuffer: [Float] = []

    // Audio buffer
    private let bufferLock = NSLock()
    private var audioBuffer: [Float] = []
    private let maxBufferSize = 48000 * 2  // 2 seconds of audio

    // AGC state
    private var agcGain: Float = 1.0
    private var agcTarget: Float = 0.5
    private var agcAttack: Float = 0.1
    private var agcDecay: Float = 0.01

    enum DemodulationMode: String, CaseIterable, Identifiable {
        case am = "AM"
        case fm = "FM"
        case fmn = "FM-N"
        case usb = "USB"
        case lsb = "LSB"

        var id: String { rawValue }

        var bandwidth: Double {
            switch self {
            case .am: return 10000
            case .fm: return 150000
            case .fmn: return 12500
            case .usb, .lsb: return 3000
            }
        }
    }

    init() {
        setupFilters()
    }

    deinit {
        stopAudio()
    }

    // MARK: - Configuration

    func setSampleRate(_ rate: Double) {
        sampleRate = rate
        decimationFactor = Int(sampleRate / audioSampleRate)
        if decimationFactor < 1 { decimationFactor = 1 }
        setupFilters()
    }

    func setMode(_ mode: DemodulationMode) {
        currentMode = mode
        setupFilters()
    }

    func setBFO(_ frequency: Double) {
        bfoFrequency = frequency
    }

    private func setupFilters() {
        // Design low-pass filter for decimation
        let cutoff = Float(audioSampleRate / 2 / sampleRate)
        filterCoeffs = designLowPassFilter(cutoff: cutoff, taps: filterTaps)
        lpfBuffer = [Float](repeating: 0, count: filterTaps)
    }

    private func designLowPassFilter(cutoff: Float, taps: Int) -> [Float] {
        var coeffs = [Float](repeating: 0, count: taps)
        let m = taps - 1
        let fc = cutoff

        for i in 0..<taps {
            let n = Float(i) - Float(m) / 2
            if n == 0 {
                coeffs[i] = 2 * fc
            } else {
                coeffs[i] = sin(2 * .pi * fc * n) / (.pi * n)
            }

            // Apply Hamming window
            let window = 0.54 - 0.46 * cos(2 * .pi * Float(i) / Float(m))
            coeffs[i] *= window
        }

        // Normalize
        var sum: Float = 0
        vDSP_sve(coeffs, 1, &sum, vDSP_Length(taps))
        var normFactor = 1.0 / sum
        vDSP_vsmul(coeffs, 1, &normFactor, &coeffs, 1, vDSP_Length(taps))

        return coeffs
    }

    // MARK: - Audio Engine

    func startAudio() throws {
        guard !isPlaying else { return }

        audioEngine = AVAudioEngine()
        playerNode = AVAudioPlayerNode()
        mixerNode = AVAudioMixerNode()

        guard let engine = audioEngine,
              let player = playerNode,
              let mixer = mixerNode else { return }

        engine.attach(player)
        engine.attach(mixer)

        let format = AVAudioFormat(standardFormatWithSampleRate: audioSampleRate, channels: 1)!

        engine.connect(player, to: mixer, format: format)
        engine.connect(mixer, to: engine.mainMixerNode, format: format)

        try engine.start()
        player.play()

        isPlaying = true

        // Start buffer scheduling
        scheduleAudioBuffers()
    }

    func stopAudio() {
        playerNode?.stop()
        audioEngine?.stop()
        audioEngine = nil
        playerNode = nil
        mixerNode = nil
        isPlaying = false
    }

    func setVolume(_ volume: Float) {
        mixerNode?.outputVolume = volume
    }

    private func scheduleAudioBuffers() {
        guard isPlaying, let player = playerNode else { return }

        let format = AVAudioFormat(standardFormatWithSampleRate: audioSampleRate, channels: 1)!
        let frameCount: AVAudioFrameCount = 1024

        // Schedule audio in a loop
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            while self?.isPlaying == true {
                guard let self = self else { return }

                // Get audio from buffer
                let samples = self.getAudioSamples(count: Int(frameCount))

                if !samples.isEmpty {
                    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount) else {
                        continue
                    }
                    buffer.frameLength = min(AVAudioFrameCount(samples.count), frameCount)

                    if let channelData = buffer.floatChannelData?[0] {
                        for i in 0..<Int(buffer.frameLength) {
                            channelData[i] = samples[i]
                        }
                    }

                    player.scheduleBuffer(buffer)
                }

                usleep(10000) // 10ms sleep
            }
        }
    }

    private func getAudioSamples(count: Int) -> [Float] {
        bufferLock.lock()
        defer { bufferLock.unlock() }

        let available = min(count, audioBuffer.count)
        if available == 0 { return [] }

        let samples = Array(audioBuffer.prefix(available))
        audioBuffer.removeFirst(available)
        return samples
    }

    // MARK: - IQ Sample Processing

    /// Process IQ samples from SDR
    func processIQSamples(_ iSamples: [Float], _ qSamples: [Float]) {
        guard iSamples.count == qSamples.count else { return }

        let audio: [Float]

        switch currentMode {
        case .am:
            audio = demodulateAM(iSamples, qSamples)
        case .fm, .fmn:
            audio = demodulateFM(iSamples, qSamples)
        case .usb:
            audio = demodulateSSB(iSamples, qSamples, sideband: .upper)
        case .lsb:
            audio = demodulateSSB(iSamples, qSamples, sideband: .lower)
        }

        // Apply AGC
        let agcAudio = applyAGC(audio)

        // Add to buffer
        bufferLock.lock()
        audioBuffer.append(contentsOf: agcAudio)
        if audioBuffer.count > maxBufferSize {
            audioBuffer.removeFirst(audioBuffer.count - maxBufferSize)
        }
        bufferLock.unlock()

        // Update audio level
        updateAudioLevel(agcAudio)
    }

    /// Process interleaved IQ samples (I, Q, I, Q, ...)
    func processInterleavedIQ(_ samples: [Float]) {
        let count = samples.count / 2
        var iSamples = [Float](repeating: 0, count: count)
        var qSamples = [Float](repeating: 0, count: count)

        for i in 0..<count {
            iSamples[i] = samples[i * 2]
            qSamples[i] = samples[i * 2 + 1]
        }

        processIQSamples(iSamples, qSamples)
    }

    /// Process uint8 IQ samples (RTL-SDR format)
    func processUInt8IQ(_ samples: [UInt8]) {
        let count = samples.count / 2
        var iSamples = [Float](repeating: 0, count: count)
        var qSamples = [Float](repeating: 0, count: count)

        for i in 0..<count {
            iSamples[i] = (Float(samples[i * 2]) - 127.5) / 127.5
            qSamples[i] = (Float(samples[i * 2 + 1]) - 127.5) / 127.5
        }

        processIQSamples(iSamples, qSamples)
    }

    // MARK: - Demodulation Methods

    private func demodulateAM(_ i: [Float], _ q: [Float]) -> [Float] {
        // AM demodulation: envelope detection
        // audio = sqrt(I^2 + Q^2)
        var magnitude = [Float](repeating: 0, count: i.count)

        for idx in 0..<i.count {
            magnitude[idx] = sqrt(i[idx] * i[idx] + q[idx] * q[idx])
        }

        // Remove DC offset
        var mean: Float = 0
        vDSP_meanv(magnitude, 1, &mean, vDSP_Length(magnitude.count))
        var negativeMean = -mean
        vDSP_vsadd(magnitude, 1, &negativeMean, &magnitude, 1, vDSP_Length(magnitude.count))

        // Decimate to audio rate
        return decimate(magnitude)
    }

    private func demodulateFM(_ i: [Float], _ q: [Float]) -> [Float] {
        // FM demodulation: phase differentiation
        // audio = d(atan2(Q, I))/dt
        var audio = [Float](repeating: 0, count: i.count)

        for idx in 0..<i.count {
            let phase = atan2(q[idx], i[idx])
            var diff = phase - lastPhase

            // Wrap phase difference to [-π, π]
            while diff > .pi { diff -= 2 * .pi }
            while diff < -.pi { diff += 2 * .pi }

            audio[idx] = diff / .pi  // Normalize
            lastPhase = phase
        }

        // Decimate to audio rate
        return decimate(audio)
    }

    enum Sideband {
        case upper
        case lower
    }

    private func demodulateSSB(_ i: [Float], _ q: [Float], sideband: Sideband) -> [Float] {
        // SSB demodulation using Weaver method
        // Mix with BFO and filter
        var audio = [Float](repeating: 0, count: i.count)

        let phaseIncrement = 2 * Double.pi * bfoFrequency / sampleRate

        for idx in 0..<i.count {
            let bfoI = Float(cos(bfoPhase))
            let bfoQ = Float(sin(bfoPhase))

            // Mix with BFO
            let mixedI = i[idx] * bfoI - q[idx] * bfoQ
            let mixedQ = i[idx] * bfoQ + q[idx] * bfoI

            // Select sideband
            switch sideband {
            case .upper:
                audio[idx] = mixedI + mixedQ
            case .lower:
                audio[idx] = mixedI - mixedQ
            }

            bfoPhase += phaseIncrement
            if bfoPhase > 2 * Double.pi {
                bfoPhase -= 2 * Double.pi
            }
        }

        // Decimate to audio rate
        return decimate(audio)
    }

    // MARK: - Signal Processing Helpers

    private func decimate(_ input: [Float]) -> [Float] {
        // Apply low-pass filter and decimate
        let filteredCount = input.count / decimationFactor
        var output = [Float](repeating: 0, count: filteredCount)

        // Simple decimation with averaging
        for i in 0..<filteredCount {
            var sum: Float = 0
            for j in 0..<decimationFactor {
                let idx = i * decimationFactor + j
                if idx < input.count {
                    sum += input[idx]
                }
            }
            output[i] = sum / Float(decimationFactor)
        }

        return output
    }

    private func applyAGC(_ input: [Float]) -> [Float] {
        var output = [Float](repeating: 0, count: input.count)

        for i in 0..<input.count {
            let amplified = input[i] * agcGain
            output[i] = max(-1.0, min(1.0, amplified))

            // Update AGC gain
            let magnitude = abs(amplified)
            if magnitude > agcTarget {
                agcGain -= agcAttack * (magnitude - agcTarget)
            } else {
                agcGain += agcDecay * (agcTarget - magnitude)
            }

            // Clamp gain
            agcGain = max(0.01, min(100.0, agcGain))
        }

        return output
    }

    private func updateAudioLevel(_ samples: [Float]) {
        guard !samples.isEmpty else { return }

        var sum: Float = 0
        vDSP_svesq(samples, 1, &sum, vDSP_Length(samples.count))
        let rms = sqrt(sum / Float(samples.count))
        let db = 20 * log10(max(rms, 0.00001))

        DispatchQueue.main.async {
            self.audioLevel = max(0, min(1, (db + 60) / 60))
        }
    }
}

// MARK: - SDRController Protocol Extension

protocol SDRAudioCapable {
    var sampleCallback: (([UInt8]) -> Void)? { get set }
}

extension RTLSDRController {
    func connectDemodulator(_ demodulator: SDRDemodulator) {
        sampleCallback = { samples in
            demodulator.processUInt8IQ(samples)
        }
    }
}
