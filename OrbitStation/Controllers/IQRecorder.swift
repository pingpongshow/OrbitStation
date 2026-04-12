import Foundation

class IQRecorder: ObservableObject {
    @Published var isRecording = false
    @Published var recordedSamples: Int64 = 0
    @Published var recordingDuration: TimeInterval = 0
    @Published var fileSize: Int64 = 0

    private var outputFile: FileHandle?
    private var recordingURL: URL?
    private var startTime: Date?
    private var sampleRate: Int = 0
    private var format: IQFormat = .cf32

    private let settings: AppSettings

    init(settings: AppSettings = .shared) {
        self.settings = settings
    }

    func startRecording(satellite: Satellite, sampleRate: Int, format: IQFormat) throws {
        self.sampleRate = sampleRate
        self.format = format

        let filename = settings.generateFilename(for: satellite)
        let recordingPath = URL(fileURLWithPath: settings.recordingPath)

        // Create directory if needed
        try? FileManager.default.createDirectory(at: recordingPath, withIntermediateDirectories: true)

        recordingURL = recordingPath.appendingPathComponent("\(filename).\(format.fileExtension)")

        guard let url = recordingURL else { return }

        // Create file
        FileManager.default.createFile(atPath: url.path, contents: nil)
        outputFile = try FileHandle(forWritingTo: url)

        // Write header if needed (e.g., for some formats)
        writeHeader()

        isRecording = true
        startTime = Date()
        recordedSamples = 0
        fileSize = 0
    }

    func stopRecording() -> URL? {
        guard isRecording else { return nil }

        // Update header with final size if needed
        finalizeHeader()

        try? outputFile?.close()
        outputFile = nil

        isRecording = false

        let url = recordingURL
        recordingURL = nil

        return url
    }

    // Write raw IQ samples (from SDR)
    func writeSamples(_ samples: [UInt8]) {
        guard isRecording, let file = outputFile else { return }

        let data: Data

        switch format {
        case .cu8:
            // Already in CU8 format (RTL-SDR native)
            data = Data(samples)

        case .cs16:
            // Convert to signed 16-bit
            data = convertCU8ToCS16(samples)

        case .cf32:
            // Convert to complex float 32
            data = convertCU8ToCF32(samples)
        }

        file.write(data)

        let sampleCount = samples.count / 2  // I/Q pairs
        recordedSamples += Int64(sampleCount)
        fileSize += Int64(data.count)

        if let start = startTime {
            DispatchQueue.main.async {
                self.recordingDuration = Date().timeIntervalSince(start)
            }
        }
    }

    // Write float IQ samples
    func writeSamples(_ samples: [Float]) {
        guard isRecording, let file = outputFile else { return }

        let data: Data

        switch format {
        case .cf32:
            data = samples.withUnsafeBytes { Data($0) }

        case .cs16:
            // Convert float to signed 16-bit
            data = convertFloatToCS16(samples)

        case .cu8:
            // Convert float to unsigned 8-bit
            data = convertFloatToCU8(samples)
        }

        file.write(data)

        let sampleCount = samples.count / 2
        recordedSamples += Int64(sampleCount)
        fileSize += Int64(data.count)

        if let start = startTime {
            DispatchQueue.main.async {
                self.recordingDuration = Date().timeIntervalSince(start)
            }
        }
    }

    // MARK: - Format Conversion

    private func convertCU8ToCS16(_ samples: [UInt8]) -> Data {
        var output = [Int16](repeating: 0, count: samples.count)

        for i in 0..<samples.count {
            // Convert 0-255 to -32768 to 32767
            let centered = Int(samples[i]) - 128
            output[i] = Int16(centered * 256)
        }

        return output.withUnsafeBytes { Data($0) }
    }

    private func convertCU8ToCF32(_ samples: [UInt8]) -> Data {
        var output = [Float](repeating: 0, count: samples.count)

        for i in 0..<samples.count {
            // Convert 0-255 to -1.0 to 1.0
            output[i] = (Float(samples[i]) - 127.5) / 127.5
        }

        return output.withUnsafeBytes { Data($0) }
    }

    private func convertFloatToCS16(_ samples: [Float]) -> Data {
        var output = [Int16](repeating: 0, count: samples.count)

        for i in 0..<samples.count {
            // Clamp to -1.0 to 1.0 and convert to 16-bit
            let clamped = max(-1.0, min(1.0, samples[i]))
            output[i] = Int16(clamped * 32767)
        }

        return output.withUnsafeBytes { Data($0) }
    }

    private func convertFloatToCU8(_ samples: [Float]) -> Data {
        var output = [UInt8](repeating: 0, count: samples.count)

        for i in 0..<samples.count {
            // Convert -1.0 to 1.0 to 0-255
            let clamped = max(-1.0, min(1.0, samples[i]))
            output[i] = UInt8((clamped + 1.0) * 127.5)
        }

        return Data(output)
    }

    // MARK: - Header

    private func writeHeader() {
        // Most IQ formats are headerless, but we could write metadata
        // For example, a simple text header or SigMF metadata

        // Create companion metadata file
        guard let url = recordingURL else { return }
        let metadataURL = url.deletingPathExtension().appendingPathExtension("json")

        let metadata: [String: Any] = [
            "format": format.rawValue,
            "sampleRate": sampleRate,
            "startTime": ISO8601DateFormatter().string(from: Date()),
            "version": "1.0"
        ]

        if let data = try? JSONSerialization.data(withJSONObject: metadata, options: .prettyPrinted) {
            try? data.write(to: metadataURL)
        }
    }

    private func finalizeHeader() {
        // Update metadata file with final information
        guard let url = recordingURL else { return }
        let metadataURL = url.deletingPathExtension().appendingPathExtension("json")

        guard FileManager.default.fileExists(atPath: metadataURL.path),
              let data = FileManager.default.contents(atPath: metadataURL.path),
              var metadata = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return
        }

        metadata["endTime"] = ISO8601DateFormatter().string(from: Date())
        metadata["samples"] = recordedSamples
        metadata["fileSize"] = fileSize
        metadata["duration"] = recordingDuration

        if let updatedData = try? JSONSerialization.data(withJSONObject: metadata, options: .prettyPrinted) {
            try? updatedData.write(to: metadataURL)
        }
    }
}
