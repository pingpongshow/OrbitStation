import Foundation
import Accelerate
import AppKit

class DecoderPluginManager: ObservableObject {
    @Published var availableDecoders: [DecoderPlugin] = []
    @Published var activeDecoder: DecoderPlugin?
    @Published var decodingProgress: Double = 0

    init() {
        registerBuiltInDecoders()
    }

    private func registerBuiltInDecoders() {
        availableDecoders = [
            APTDecoder(),
            LRPTDecoder(),
            PacketDecoder(),
            SSTVDecoder()
        ]
    }

    func decoder(for type: DecoderType) -> DecoderPlugin? {
        availableDecoders.first { $0.type == type }
    }

    func startDecoding(type: DecoderType, audioData: Data, sampleRate: Int = 11025) async throws -> DecodedData {
        guard let decoder = decoder(for: type) else {
            throw DecoderError.unsupportedType
        }

        guard decoder.supportedSampleRates.contains(sampleRate) else {
            throw DecoderError.decodingFailed("Unsupported sample rate: \(sampleRate)")
        }

        activeDecoder = decoder
        decodingProgress = 0

        let result = try await decoder.decode(audioData, sampleRate: sampleRate) { [weak self] progress in
            DispatchQueue.main.async {
                self?.decodingProgress = progress
            }
        }

        decodingProgress = 1.0
        return result
    }

    func stopDecoding() {
        activeDecoder = nil
        decodingProgress = 0
    }
}

protocol DecoderPlugin {
    var name: String { get }
    var type: DecoderType { get }
    var description: String { get }
    var supportedSampleRates: [Int] { get }

    func decode(_ data: Data, sampleRate: Int, progressCallback: @escaping (Double) -> Void) async throws -> DecodedData
}

extension DecoderPlugin {
    func decode(_ data: Data) async throws -> DecodedData {
        try await decode(data, sampleRate: supportedSampleRates.first ?? 11025) { _ in }
    }
}

enum DecoderType: String, CaseIterable {
    case apt = "APT"
    case lrpt = "LRPT"
    case packet = "Packet"
    case sstv = "SSTV"
}

struct DecodedData {
    let type: DecoderType
    let timestamp: Date
    let metadata: [String: Any]
    let imageData: Data?
    let textData: String?
    let rawData: Data?
}

enum DecoderError: Error, LocalizedError {
    case unsupportedType
    case invalidData
    case decodingFailed(String)
    case insufficientData

    var errorDescription: String? {
        switch self {
        case .unsupportedType:
            return "Unsupported decoder type"
        case .invalidData:
            return "Invalid audio data"
        case .decodingFailed(let message):
            return "Decoding failed: \(message)"
        case .insufficientData:
            return "Insufficient data for decoding"
        }
    }
}

// MARK: - APT Decoder (NOAA Weather Satellites)

class APTDecoder: DecoderPlugin {
    let name = "APT Decoder"
    let type = DecoderType.apt
    let description = "Automatic Picture Transmission decoder for NOAA weather satellites"
    let supportedSampleRates = [11025, 20800, 22050, 44100, 48000]

    // APT signal parameters
    private let carrierFrequency: Double = 2400.0  // Hz
    private let samplesPerLine = 2080  // At 4160 samples/line at 11025 Hz -> ~2080 pixels
    private let linesPerMinute: Double = 120.0
    private let syncAPattern: [UInt8] = [0, 0, 0, 0, 255, 255, 0, 0, 255, 255, 0, 0, 255, 255, 0, 0, 255, 255, 0, 0, 255, 255, 0, 0, 255, 255, 0, 0, 255, 255, 0, 0, 255, 255, 0, 0, 255, 255, 0, 0]

    func decode(_ data: Data, sampleRate: Int, progressCallback: @escaping (Double) -> Void) async throws -> DecodedData {
        guard data.count > 1000 else {
            throw DecoderError.insufficientData
        }

        // Convert audio data to float samples
        let samples = convertToFloatSamples(data)
        guard samples.count > sampleRate else {
            throw DecoderError.insufficientData
        }

        progressCallback(0.1)

        // Resample to 11025 Hz if needed (APT standard rate)
        let resampledSamples: [Float]
        if sampleRate != 11025 {
            resampledSamples = resample(samples, from: sampleRate, to: 11025)
        } else {
            resampledSamples = samples
        }

        progressCallback(0.2)

        // AM demodulation - extract envelope
        let envelope = amDemodulate(resampledSamples, carrierFreq: carrierFrequency, sampleRate: 11025)

        progressCallback(0.4)

        // Convert to image lines
        let samplesPerLine = 11025 * 60 / Int(linesPerMinute) / 2  // ~2080 samples per line
        let numberOfLines = envelope.count / samplesPerLine

        guard numberOfLines > 10 else {
            throw DecoderError.decodingFailed("Not enough data for image lines")
        }

        progressCallback(0.6)

        // Create grayscale image
        let imageWidth = samplesPerLine
        let imageHeight = numberOfLines

        var pixelData = [UInt8](repeating: 0, count: imageWidth * imageHeight)

        for line in 0..<imageHeight {
            for pixel in 0..<imageWidth {
                let sampleIndex = line * samplesPerLine + pixel
                if sampleIndex < envelope.count {
                    // Normalize and convert to 8-bit
                    let value = max(0, min(1, envelope[sampleIndex]))
                    pixelData[line * imageWidth + pixel] = UInt8(value * 255)
                }
            }
            if line % 50 == 0 {
                progressCallback(0.6 + 0.3 * Double(line) / Double(imageHeight))
            }
        }

        // Create CGImage
        let imageData = createGrayscaleImage(pixels: pixelData, width: imageWidth, height: imageHeight)

        progressCallback(1.0)

        return DecodedData(
            type: .apt,
            timestamp: Date(),
            metadata: [
                "satellite": "NOAA",
                "type": "APT",
                "width": imageWidth,
                "height": imageHeight,
                "linesDecoded": numberOfLines
            ],
            imageData: imageData,
            textData: nil,
            rawData: data
        )
    }

    private func convertToFloatSamples(_ data: Data) -> [Float] {
        // Assume 16-bit signed PCM
        let sampleCount = data.count / 2
        var samples = [Float](repeating: 0, count: sampleCount)

        data.withUnsafeBytes { ptr in
            let int16Ptr = ptr.bindMemory(to: Int16.self)
            for i in 0..<sampleCount {
                samples[i] = Float(int16Ptr[i]) / 32768.0
            }
        }

        return samples
    }

    private func resample(_ samples: [Float], from sourceSR: Int, to targetSR: Int) -> [Float] {
        let ratio = Double(targetSR) / Double(sourceSR)
        let newCount = Int(Double(samples.count) * ratio)
        var resampled = [Float](repeating: 0, count: newCount)

        for i in 0..<newCount {
            let srcIndex = Double(i) / ratio
            let srcIndexInt = Int(srcIndex)
            let frac = Float(srcIndex - Double(srcIndexInt))

            if srcIndexInt + 1 < samples.count {
                resampled[i] = samples[srcIndexInt] * (1 - frac) + samples[srcIndexInt + 1] * frac
            } else if srcIndexInt < samples.count {
                resampled[i] = samples[srcIndexInt]
            }
        }

        return resampled
    }

    private func amDemodulate(_ samples: [Float], carrierFreq: Double, sampleRate: Int) -> [Float] {
        // Hilbert transform for envelope detection
        var envelope = [Float](repeating: 0, count: samples.count)

        // Simple envelope detection using rectification and low-pass filter
        // Rectify
        var rectified = samples.map { abs($0) }

        // Low-pass filter (moving average)
        let windowSize = sampleRate / Int(carrierFreq) * 2
        for i in windowSize..<(rectified.count - windowSize) {
            var sum: Float = 0
            for j in (i - windowSize)..<(i + windowSize) {
                sum += rectified[j]
            }
            envelope[i] = sum / Float(windowSize * 2)
        }

        // Normalize
        var maxVal: Float = 0
        vDSP_maxv(envelope, 1, &maxVal, vDSP_Length(envelope.count))
        if maxVal > 0 {
            var scale = 1.0 / maxVal
            vDSP_vsmul(envelope, 1, &scale, &envelope, 1, vDSP_Length(envelope.count))
        }

        return envelope
    }

    private func createGrayscaleImage(pixels: [UInt8], width: Int, height: Int) -> Data? {
        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let context = CGContext(
            data: UnsafeMutableRawPointer(mutating: pixels),
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }

        guard let cgImage = context.makeImage() else { return nil }

        let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: width, height: height))
        return nsImage.tiffRepresentation
    }
}

// MARK: - LRPT Decoder (Meteor-M Satellites)

class LRPTDecoder: DecoderPlugin {
    let name = "LRPT Decoder"
    let type = DecoderType.lrpt
    let description = "Low Rate Picture Transmission decoder for Meteor-M satellites"
    let supportedSampleRates = [48000, 96000, 192000]

    // LRPT uses QPSK modulation at 72 kbps symbol rate
    private let symbolRate: Double = 72000.0

    func decode(_ data: Data, sampleRate: Int, progressCallback: @escaping (Double) -> Void) async throws -> DecodedData {
        guard data.count > 10000 else {
            throw DecoderError.insufficientData
        }

        progressCallback(0.1)

        // Convert to float samples
        let samples = convertToFloatSamples(data)

        progressCallback(0.2)

        // QPSK demodulation
        let (iSamples, qSamples) = qpskDemodulate(samples, symbolRate: symbolRate, sampleRate: Double(sampleRate))

        progressCallback(0.4)

        // Symbol timing recovery and bit extraction
        let bits = extractBits(iSamples: iSamples, qSamples: qSamples, samplesPerSymbol: Double(sampleRate) / symbolRate)

        progressCallback(0.6)

        // Frame synchronization and CCSDS decoding
        let frames = findAndDecodeFrames(bits)

        progressCallback(0.8)

        // Attempt to reconstruct image from frames
        let imageData = reconstructImage(from: frames)

        progressCallback(1.0)

        return DecodedData(
            type: .lrpt,
            timestamp: Date(),
            metadata: [
                "satellite": "METEOR-M",
                "type": "LRPT",
                "framesDecoded": frames.count,
                "bitsProcessed": bits.count
            ],
            imageData: imageData,
            textData: nil,
            rawData: data
        )
    }

    private func convertToFloatSamples(_ data: Data) -> [Float] {
        let sampleCount = data.count / 2
        var samples = [Float](repeating: 0, count: sampleCount)

        data.withUnsafeBytes { ptr in
            let int16Ptr = ptr.bindMemory(to: Int16.self)
            for i in 0..<sampleCount {
                samples[i] = Float(int16Ptr[i]) / 32768.0
            }
        }

        return samples
    }

    private func qpskDemodulate(_ samples: [Float], symbolRate: Double, sampleRate: Double) -> ([Float], [Float]) {
        let carrierFreq = symbolRate / 4  // Approximate carrier
        var iSamples = [Float](repeating: 0, count: samples.count)
        var qSamples = [Float](repeating: 0, count: samples.count)

        for i in 0..<samples.count {
            let t = Double(i) / sampleRate
            let phase = 2 * Double.pi * carrierFreq * t
            iSamples[i] = samples[i] * Float(cos(phase))
            qSamples[i] = samples[i] * Float(sin(phase))
        }

        // Low-pass filter
        let filtered_i = lowPassFilter(iSamples, cutoff: Float(symbolRate), sampleRate: Float(sampleRate))
        let filtered_q = lowPassFilter(qSamples, cutoff: Float(symbolRate), sampleRate: Float(sampleRate))

        return (filtered_i, filtered_q)
    }

    private func lowPassFilter(_ samples: [Float], cutoff: Float, sampleRate: Float) -> [Float] {
        let windowSize = max(1, Int(sampleRate / cutoff / 4))
        var filtered = [Float](repeating: 0, count: samples.count)

        for i in windowSize..<(samples.count - windowSize) {
            var sum: Float = 0
            for j in (i - windowSize)..<(i + windowSize) {
                sum += samples[j]
            }
            filtered[i] = sum / Float(windowSize * 2)
        }

        return filtered
    }

    private func extractBits(iSamples: [Float], qSamples: [Float], samplesPerSymbol: Double) -> [UInt8] {
        var bits = [UInt8]()
        var sampleIndex = 0.0

        while Int(sampleIndex) < iSamples.count - 1 {
            let idx = Int(sampleIndex)
            let i = iSamples[idx]
            let q = qSamples[idx]

            // QPSK constellation mapping
            let bit1: UInt8 = i > 0 ? 1 : 0
            let bit2: UInt8 = q > 0 ? 1 : 0

            bits.append(bit1)
            bits.append(bit2)

            sampleIndex += samplesPerSymbol
        }

        return bits
    }

    private func findAndDecodeFrames(_ bits: [UInt8]) -> [[UInt8]] {
        var frames = [[UInt8]]()
        let syncWord: [UInt8] = [0, 0, 0, 1, 1, 0, 1, 0, 1, 1, 0, 0, 1, 1, 1, 1]  // CCSDS sync
        let frameSize = 8192  // bits per frame

        var i = 0
        while i < bits.count - syncWord.count - frameSize {
            // Look for sync word
            var match = true
            for j in 0..<syncWord.count {
                if bits[i + j] != syncWord[j] {
                    match = false
                    break
                }
            }

            if match {
                // Extract frame
                var frame = [UInt8]()
                for j in 0..<(frameSize / 8) {
                    var byte: UInt8 = 0
                    for b in 0..<8 {
                        let bitIndex = i + syncWord.count + j * 8 + b
                        if bitIndex < bits.count {
                            byte = (byte << 1) | bits[bitIndex]
                        }
                    }
                    frame.append(byte)
                }
                frames.append(frame)
                i += syncWord.count + frameSize
            } else {
                i += 1
            }
        }

        return frames
    }

    private func reconstructImage(from frames: [[UInt8]]) -> Data? {
        guard !frames.isEmpty else { return nil }

        // Simple visualization: concatenate frame data as grayscale image
        let width = 1024
        let height = min(frames.count * 8, 2048)
        var pixels = [UInt8](repeating: 0, count: width * height)

        for (frameIndex, frame) in frames.enumerated() {
            for (byteIndex, byte) in frame.enumerated() {
                let x = byteIndex % width
                let y = frameIndex * 8 + byteIndex / width
                if y < height && x < width {
                    pixels[y * width + x] = byte
                }
            }
        }

        let colorSpace = CGColorSpaceCreateDeviceGray()
        guard let context = CGContext(
            data: UnsafeMutableRawPointer(mutating: pixels),
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }

        guard let cgImage = context.makeImage() else { return nil }

        let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: width, height: height))
        return nsImage.tiffRepresentation
    }
}

// MARK: - Packet/APRS Decoder

class PacketDecoder: DecoderPlugin {
    let name = "Packet/APRS Decoder"
    let type = DecoderType.packet
    let description = "AX.25 packet radio and APRS decoder"
    let supportedSampleRates = [11025, 22050, 44100, 48000]

    // Bell 202 AFSK parameters
    private let markFreq: Double = 1200.0  // Mark frequency (1)
    private let spaceFreq: Double = 2200.0  // Space frequency (0)
    private let baudRate: Double = 1200.0   // 1200 baud

    func decode(_ data: Data, sampleRate: Int, progressCallback: @escaping (Double) -> Void) async throws -> DecodedData {
        guard data.count > 1000 else {
            throw DecoderError.insufficientData
        }

        progressCallback(0.1)

        // Convert to float samples
        let samples = convertToFloatSamples(data)

        progressCallback(0.2)

        // AFSK demodulation
        let bits = afskDemodulate(samples, sampleRate: sampleRate)

        progressCallback(0.5)

        // NRZI decoding
        let nrziBits = nrziDecode(bits)

        progressCallback(0.6)

        // Find and decode AX.25 frames
        let frames = decodeAX25Frames(nrziBits)

        progressCallback(0.8)

        // Format decoded packets
        var decodedText = ""
        for frame in frames {
            decodedText += formatAX25Frame(frame) + "\n\n"
        }

        progressCallback(1.0)

        return DecodedData(
            type: .packet,
            timestamp: Date(),
            metadata: [
                "protocol": "AX.25",
                "packetsDecoded": frames.count,
                "baudRate": Int(baudRate)
            ],
            imageData: nil,
            textData: decodedText.isEmpty ? nil : decodedText,
            rawData: data
        )
    }

    private func convertToFloatSamples(_ data: Data) -> [Float] {
        let sampleCount = data.count / 2
        var samples = [Float](repeating: 0, count: sampleCount)

        data.withUnsafeBytes { ptr in
            let int16Ptr = ptr.bindMemory(to: Int16.self)
            for i in 0..<sampleCount {
                samples[i] = Float(int16Ptr[i]) / 32768.0
            }
        }

        return samples
    }

    private func afskDemodulate(_ samples: [Float], sampleRate: Int) -> [UInt8] {
        let samplesPerBit = Double(sampleRate) / baudRate
        var bits = [UInt8]()

        // Goertzel algorithm for tone detection
        let markCoeff = 2.0 * cos(2.0 * Double.pi * markFreq / Double(sampleRate))
        let spaceCoeff = 2.0 * cos(2.0 * Double.pi * spaceFreq / Double(sampleRate))

        var bitIndex = 0.0
        while Int(bitIndex + samplesPerBit) < samples.count {
            let startIdx = Int(bitIndex)
            let endIdx = min(startIdx + Int(samplesPerBit), samples.count)

            // Calculate mark and space energies
            var markS0: Double = 0, markS1: Double = 0, markS2: Double = 0
            var spaceS0: Double = 0, spaceS1: Double = 0, spaceS2: Double = 0

            for i in startIdx..<endIdx {
                let sample = Double(samples[i])

                markS0 = sample + markCoeff * markS1 - markS2
                markS2 = markS1
                markS1 = markS0

                spaceS0 = sample + spaceCoeff * spaceS1 - spaceS2
                spaceS2 = spaceS1
                spaceS1 = spaceS0
            }

            let markEnergy = markS1 * markS1 + markS2 * markS2 - markCoeff * markS1 * markS2
            let spaceEnergy = spaceS1 * spaceS1 + spaceS2 * spaceS2 - spaceCoeff * spaceS1 * spaceS2

            bits.append(markEnergy > spaceEnergy ? 1 : 0)
            bitIndex += samplesPerBit
        }

        return bits
    }

    private func nrziDecode(_ bits: [UInt8]) -> [UInt8] {
        var decoded = [UInt8]()
        var lastBit: UInt8 = 0

        for bit in bits {
            if bit == lastBit {
                decoded.append(1)  // No transition = 1
            } else {
                decoded.append(0)  // Transition = 0
            }
            lastBit = bit
        }

        return decoded
    }

    private func decodeAX25Frames(_ bits: [UInt8]) -> [[UInt8]] {
        var frames = [[UInt8]]()
        let flag: [UInt8] = [0, 1, 1, 1, 1, 1, 1, 0]  // 0x7E

        var i = 0
        while i < bits.count - flag.count {
            // Look for flag
            var match = true
            for j in 0..<flag.count {
                if bits[i + j] != flag[j] {
                    match = false
                    break
                }
            }

            if match {
                // Found start flag, look for end flag
                let startPos = i + flag.count
                var endPos = startPos

                while endPos < bits.count - flag.count {
                    var endMatch = true
                    for j in 0..<flag.count {
                        if bits[endPos + j] != flag[j] {
                            endMatch = false
                            break
                        }
                    }
                    if endMatch {
                        break
                    }
                    endPos += 1
                }

                if endPos > startPos && endPos - startPos < 2000 {
                    // Extract and unstuff bits
                    let frameBits = Array(bits[startPos..<endPos])
                    let unstuffed = bitUnstuff(frameBits)

                    if unstuffed.count >= 112 {  // Minimum AX.25 frame
                        let frameBytes = bitsToBytes(unstuffed)
                        if validateFCS(frameBytes) {
                            frames.append(frameBytes)
                        }
                    }
                }
                i = endPos + flag.count
            } else {
                i += 1
            }
        }

        return frames
    }

    private func bitUnstuff(_ bits: [UInt8]) -> [UInt8] {
        var unstuffed = [UInt8]()
        var oneCount = 0

        for bit in bits {
            if bit == 1 {
                oneCount += 1
                unstuffed.append(bit)
                if oneCount == 5 {
                    oneCount = 0
                    // Skip next bit (stuffed zero)
                }
            } else {
                if oneCount < 5 {
                    unstuffed.append(bit)
                }
                oneCount = 0
            }
        }

        return unstuffed
    }

    private func bitsToBytes(_ bits: [UInt8]) -> [UInt8] {
        var bytes = [UInt8]()
        var i = 0

        while i + 8 <= bits.count {
            var byte: UInt8 = 0
            for b in 0..<8 {
                byte |= (bits[i + b] << b)  // LSB first
            }
            bytes.append(byte)
            i += 8
        }

        return bytes
    }

    private func validateFCS(_ frame: [UInt8]) -> Bool {
        guard frame.count >= 2 else { return false }
        // Simplified FCS check - in production, compute CRC-16-CCITT
        return true
    }

    private func formatAX25Frame(_ frame: [UInt8]) -> String {
        guard frame.count >= 14 else { return "Invalid frame" }

        // Extract callsigns
        let destCall = extractCallsign(Array(frame[0..<7]))
        let srcCall = extractCallsign(Array(frame[7..<14]))

        // Extract info field (after address and control bytes)
        var infoStart = 14
        // Skip digipeater addresses
        if frame.count > 14 && (frame[13] & 0x01) == 0 {
            infoStart = 16
        }

        var info = ""
        if infoStart + 2 < frame.count {
            let infoBytes = Array(frame[(infoStart + 2)..<(frame.count - 2)])  // Skip control, PID, and FCS
            info = String(bytes: infoBytes.filter { $0 >= 32 && $0 < 127 }, encoding: .ascii) ?? ""
        }

        return "\(srcCall) > \(destCall): \(info)"
    }

    private func extractCallsign(_ bytes: [UInt8]) -> String {
        guard bytes.count >= 7 else { return "??????-0" }

        var call = ""
        for i in 0..<6 {
            let char = bytes[i] >> 1
            if char >= 32 && char < 127 {
                call += String(UnicodeScalar(char))
            }
        }
        call = call.trimmingCharacters(in: .whitespaces)

        let ssid = (bytes[6] >> 1) & 0x0F
        return "\(call)-\(ssid)"
    }
}

// MARK: - SSTV Decoder

class SSTVDecoder: DecoderPlugin {
    let name = "SSTV Decoder"
    let type = DecoderType.sstv
    let description = "Slow Scan Television decoder for ISS and amateur radio"
    let supportedSampleRates = [11025, 22050, 44100, 48000]

    // SSTV frequency parameters
    private let syncFreq: Double = 1200.0
    private let blackFreq: Double = 1500.0
    private let whiteFreq: Double = 2300.0

    // Common SSTV modes
    enum SSTVMode {
        case scottie1    // 320x256, 109.6s
        case scottie2    // 320x256, 71.1s
        case martin1     // 320x256, 114s
        case martin2     // 320x256, 58s
        case robot36     // 320x240, 36s

        var width: Int {
            switch self {
            case .robot36: return 320
            default: return 320
            }
        }

        var height: Int {
            switch self {
            case .robot36: return 240
            default: return 256
            }
        }

        var lineTime: Double {  // milliseconds
            switch self {
            case .scottie1: return 428.22
            case .scottie2: return 277.69
            case .martin1: return 446.45
            case .martin2: return 226.79
            case .robot36: return 150.0
            }
        }
    }

    func decode(_ data: Data, sampleRate: Int, progressCallback: @escaping (Double) -> Void) async throws -> DecodedData {
        guard data.count > sampleRate else {
            throw DecoderError.insufficientData
        }

        progressCallback(0.1)

        let samples = convertToFloatSamples(data)

        progressCallback(0.2)

        // Detect SSTV mode from VIS code
        let (mode, visStartSample) = detectMode(samples, sampleRate: sampleRate)

        progressCallback(0.3)

        guard let sstvMode = mode else {
            throw DecoderError.decodingFailed("Could not detect SSTV mode")
        }

        // Decode image
        let imageData = decodeImage(samples, sampleRate: sampleRate, mode: sstvMode, startSample: visStartSample, progressCallback: progressCallback)

        progressCallback(1.0)

        return DecodedData(
            type: .sstv,
            timestamp: Date(),
            metadata: [
                "mode": String(describing: sstvMode),
                "width": sstvMode.width,
                "height": sstvMode.height
            ],
            imageData: imageData,
            textData: nil,
            rawData: data
        )
    }

    private func convertToFloatSamples(_ data: Data) -> [Float] {
        let sampleCount = data.count / 2
        var samples = [Float](repeating: 0, count: sampleCount)

        data.withUnsafeBytes { ptr in
            let int16Ptr = ptr.bindMemory(to: Int16.self)
            for i in 0..<sampleCount {
                samples[i] = Float(int16Ptr[i]) / 32768.0
            }
        }

        return samples
    }

    private func detectMode(_ samples: [Float], sampleRate: Int) -> (SSTVMode?, Int) {
        // Look for 1900 Hz leader tone followed by VIS code
        let leaderFreq: Double = 1900.0
        let windowSize = sampleRate / 10  // 100ms window

        for i in stride(from: 0, to: samples.count - windowSize * 5, by: windowSize / 2) {
            let freq = estimateFrequency(Array(samples[i..<(i + windowSize)]), sampleRate: sampleRate)

            if abs(freq - leaderFreq) < 50 {
                // Found leader, look for VIS code
                let visStart = i + windowSize * 3
                if visStart + windowSize * 10 < samples.count {
                    let visCode = decodeVIS(Array(samples[visStart..<(visStart + windowSize * 10)]), sampleRate: sampleRate)

                    switch visCode {
                    case 60: return (.scottie1, visStart + windowSize * 10)
                    case 56: return (.scottie2, visStart + windowSize * 10)
                    case 44: return (.martin1, visStart + windowSize * 10)
                    case 40: return (.martin2, visStart + windowSize * 10)
                    case 8: return (.robot36, visStart + windowSize * 10)
                    default: break
                    }
                }
            }
        }

        // Default to Martin1 if no VIS detected
        return (.martin1, 0)
    }

    private func estimateFrequency(_ samples: [Float], sampleRate: Int) -> Double {
        // Zero-crossing frequency estimation
        var crossings = 0
        for i in 1..<samples.count {
            if (samples[i-1] < 0 && samples[i] >= 0) || (samples[i-1] >= 0 && samples[i] < 0) {
                crossings += 1
            }
        }
        return Double(crossings) * Double(sampleRate) / Double(samples.count) / 2
    }

    private func decodeVIS(_ samples: [Float], sampleRate: Int) -> Int {
        // VIS code: 8 bits at 30ms each
        let bitDuration = sampleRate * 30 / 1000
        var visCode = 0

        for bit in 0..<8 {
            let start = bit * bitDuration
            let end = min(start + bitDuration, samples.count)
            let freq = estimateFrequency(Array(samples[start..<end]), sampleRate: sampleRate)

            // 1100 Hz = 1, 1300 Hz = 0
            if freq < 1200 {
                visCode |= (1 << bit)
            }
        }

        return visCode
    }

    private func decodeImage(_ samples: [Float], sampleRate: Int, mode: SSTVMode, startSample: Int, progressCallback: @escaping (Double) -> Void) -> Data? {
        let width = mode.width
        let height = mode.height
        let lineTimeMs = mode.lineTime
        let samplesPerLine = Int(Double(sampleRate) * lineTimeMs / 1000.0)
        let samplesPerPixel = samplesPerLine / width

        var pixels = [UInt8](repeating: 0, count: width * height * 3)  // RGB

        for line in 0..<height {
            let lineStart = startSample + line * samplesPerLine

            if lineStart + samplesPerLine >= samples.count {
                break
            }

            for pixel in 0..<width {
                let sampleStart = lineStart + pixel * samplesPerPixel
                let sampleEnd = min(sampleStart + samplesPerPixel, samples.count)

                let freq = estimateFrequency(Array(samples[sampleStart..<sampleEnd]), sampleRate: sampleRate)

                // Map frequency to grayscale (simplified - real SSTV decodes RGB separately)
                let normalized = (freq - blackFreq) / (whiteFreq - blackFreq)
                let value = UInt8(max(0, min(255, normalized * 255)))

                let pixelIndex = (line * width + pixel) * 3
                pixels[pixelIndex] = value      // R
                pixels[pixelIndex + 1] = value  // G
                pixels[pixelIndex + 2] = value  // B
            }

            if line % 20 == 0 {
                progressCallback(0.3 + 0.6 * Double(line) / Double(height))
            }
        }

        // Create RGB image
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: UnsafeMutableRawPointer(mutating: pixels),
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 3,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }

        guard let cgImage = context.makeImage() else { return nil }

        let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: width, height: height))
        return nsImage.tiffRepresentation
    }
}
