import Foundation
import AVFoundation
import CoreAudio
import AudioToolbox

class AudioRecorder: ObservableObject {
    @Published var isRecording = false
    @Published var recordingDuration: TimeInterval = 0
    @Published var audioLevel: Float = 0
    @Published var availableDevices: [AudioDevice] = []
    @Published var selectedDeviceID: AudioDeviceID?
    @Published var errorMessage: String?

    private var audioEngine: AVAudioEngine?
    private var audioFile: AVAudioFile?
    private var recordingURL: URL?
    private var startTime: Date?
    private var levelTimer: Timer?

    private let settings: AppSettings

    init(settings: AppSettings = .shared) {
        self.settings = settings
        refreshDevices()
    }

    // MARK: - Device Enumeration

    func refreshDevices() {
        availableDevices = Self.getAudioInputDevices()

        // Select default device if none selected
        if selectedDeviceID == nil, let defaultDevice = getDefaultInputDevice() {
            selectedDeviceID = defaultDevice
        }
    }

    static func getAudioInputDevices() -> [AudioDevice] {
        var devices: [AudioDevice] = []

        // Get the property address for all devices
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        // Get the size of the device list
        var dataSize: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            &dataSize
        )

        guard status == noErr else { return devices }

        // Get the device IDs
        let deviceCount = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var deviceIDs = [AudioDeviceID](repeating: 0, count: deviceCount)

        status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            &dataSize,
            &deviceIDs
        )

        guard status == noErr else { return devices }

        // Filter for input devices and get their names
        for deviceID in deviceIDs {
            if hasInputChannels(deviceID: deviceID) {
                if let name = getDeviceName(deviceID: deviceID) {
                    let device = AudioDevice(
                        id: deviceID,
                        name: name,
                        sampleRate: getDeviceSampleRate(deviceID: deviceID),
                        inputChannels: getInputChannelCount(deviceID: deviceID)
                    )
                    devices.append(device)
                }
            }
        }

        return devices
    }

    private static func hasInputChannels(deviceID: AudioDeviceID) -> Bool {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        let status = AudioObjectGetPropertyDataSize(deviceID, &propertyAddress, 0, nil, &dataSize)

        guard status == noErr, dataSize > 0 else { return false }

        let bufferListPointer = UnsafeMutablePointer<AudioBufferList>.allocate(capacity: 1)
        defer { bufferListPointer.deallocate() }

        var size = dataSize
        let result = AudioObjectGetPropertyData(deviceID, &propertyAddress, 0, nil, &size, bufferListPointer)

        guard result == noErr else { return false }

        let bufferList = bufferListPointer.pointee
        return bufferList.mNumberBuffers > 0
    }

    private static func getDeviceName(deviceID: AudioDeviceID) -> String? {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceNameCFString,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var name: CFString?
        var dataSize = UInt32(MemoryLayout<CFString?>.size)

        let status = AudioObjectGetPropertyData(
            deviceID,
            &propertyAddress,
            0,
            nil,
            &dataSize,
            &name
        )

        guard status == noErr, let deviceName = name else { return nil }
        return deviceName as String
    }

    private static func getDeviceSampleRate(deviceID: AudioDeviceID) -> Double {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var sampleRate: Float64 = 0
        var dataSize = UInt32(MemoryLayout<Float64>.size)

        let status = AudioObjectGetPropertyData(
            deviceID,
            &propertyAddress,
            0,
            nil,
            &dataSize,
            &sampleRate
        )

        return status == noErr ? sampleRate : 44100.0
    }

    private static func getInputChannelCount(deviceID: AudioDeviceID) -> Int {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )

        var dataSize: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(deviceID, &propertyAddress, 0, nil, &dataSize)

        guard status == noErr, dataSize > 0 else { return 0 }

        let bufferListPointer = UnsafeMutablePointer<AudioBufferList>.allocate(capacity: Int(dataSize))
        defer { bufferListPointer.deallocate() }

        status = AudioObjectGetPropertyData(deviceID, &propertyAddress, 0, nil, &dataSize, bufferListPointer)

        guard status == noErr else { return 0 }

        let bufferList = UnsafeMutableAudioBufferListPointer(bufferListPointer)
        var channelCount = 0

        for buffer in bufferList {
            channelCount += Int(buffer.mNumberChannels)
        }

        return channelCount
    }

    private func getDefaultInputDevice() -> AudioDeviceID? {
        var propertyAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )

        var deviceID: AudioDeviceID = 0
        var dataSize = UInt32(MemoryLayout<AudioDeviceID>.size)

        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &propertyAddress,
            0,
            nil,
            &dataSize,
            &deviceID
        )

        return status == noErr ? deviceID : nil
    }

    // MARK: - Device Selection

    func selectDevice(_ deviceID: AudioDeviceID) {
        selectedDeviceID = deviceID

        // If currently recording, restart with new device
        if isRecording {
            // Would need to stop and restart recording
            print("Device changed while recording - changes will apply on next recording")
        }
    }

    private func setAudioEngineInputDevice(_ deviceID: AudioDeviceID) throws {
        guard let audioEngine = audioEngine else { return }

        // Get the audio unit from the input node
        let inputNode = audioEngine.inputNode
        let audioUnit = inputNode.audioUnit!

        // Set the device on the audio unit
        var deviceIDValue = deviceID
        let status = AudioUnitSetProperty(
            audioUnit,
            kAudioOutputUnitProperty_CurrentDevice,
            kAudioUnitScope_Global,
            0,
            &deviceIDValue,
            UInt32(MemoryLayout<AudioDeviceID>.size)
        )

        if status != noErr {
            throw RecorderError.deviceSelectionFailed
        }
    }

    // MARK: - Recording

    func startRecording(satellite: Satellite, format: RecordingFormat = .wav) throws {
        errorMessage = nil

        let filename = settings.generateFilename(for: satellite)
        let fileExtension = format == .wav ? "wav" : "flac"
        let recordingPath = URL(fileURLWithPath: settings.recordingPath)

        // Create directory if needed
        try FileManager.default.createDirectory(at: recordingPath, withIntermediateDirectories: true)

        recordingURL = recordingPath.appendingPathComponent("\(filename).\(fileExtension)")

        guard let url = recordingURL else {
            throw RecorderError.recordingFailed
        }

        // Setup audio engine
        audioEngine = AVAudioEngine()
        guard let audioEngine = audioEngine else {
            throw RecorderError.recordingFailed
        }

        // Set input device if specified
        if let deviceID = selectedDeviceID {
            try setAudioEngineInputDevice(deviceID)
        }

        let inputNode = audioEngine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)

        // Validate input format
        guard inputFormat.sampleRate > 0 && inputFormat.channelCount > 0 else {
            throw RecorderError.noInputDevice
        }

        // Create output format
        let outputSettings: [String: Any]
        if format == .wav {
            outputSettings = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: inputFormat.sampleRate,
                AVNumberOfChannelsKey: min(inputFormat.channelCount, 2), // Limit to stereo
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsFloatKey: false
            ]
        } else {
            outputSettings = [
                AVFormatIDKey: kAudioFormatFLAC,
                AVSampleRateKey: inputFormat.sampleRate,
                AVNumberOfChannelsKey: min(inputFormat.channelCount, 2)
            ]
        }

        // Create audio file
        audioFile = try AVAudioFile(forWriting: url, settings: outputSettings)

        // Install tap
        inputNode.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) { [weak self] buffer, time in
            self?.processAudioBuffer(buffer, format: inputFormat)
        }

        // Start engine
        try audioEngine.start()

        isRecording = true
        startTime = Date()
        startLevelMonitoring()

        print("Started recording to: \(url.path)")
    }

    func stopRecording() -> URL? {
        guard isRecording else { return nil }

        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine?.stop()
        audioEngine = nil

        stopLevelMonitoring()

        isRecording = false
        recordingDuration = 0
        audioLevel = 0

        let url = recordingURL
        audioFile = nil
        recordingURL = nil

        if let recordedURL = url {
            print("Stopped recording: \(recordedURL.path)")
        }

        return url
    }

    private func processAudioBuffer(_ buffer: AVAudioPCMBuffer, format: AVAudioFormat) {
        guard let audioFile = audioFile else { return }

        // Convert format if needed and write
        if let convertedBuffer = convertBuffer(buffer, to: audioFile.processingFormat) {
            do {
                try audioFile.write(from: convertedBuffer)
            } catch {
                DispatchQueue.main.async {
                    self.errorMessage = "Error writing audio: \(error.localizedDescription)"
                }
            }
        }

        // Calculate audio level
        calculateAudioLevel(buffer)

        // Update duration
        if let start = startTime {
            DispatchQueue.main.async {
                self.recordingDuration = Date().timeIntervalSince(start)
            }
        }
    }

    private func convertBuffer(_ buffer: AVAudioPCMBuffer, to format: AVAudioFormat) -> AVAudioPCMBuffer? {
        // If formats match, return original
        if buffer.format == format {
            return buffer
        }

        guard let converter = AVAudioConverter(from: buffer.format, to: format) else { return nil }

        let frameCapacity = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate)
        guard let convertedBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCapacity) else {
            return nil
        }

        var error: NSError?
        var inputConsumed = false

        let inputBlock: AVAudioConverterInputBlock = { inNumPackets, outStatus in
            if inputConsumed {
                outStatus.pointee = .noDataNow
                return nil
            }
            inputConsumed = true
            outStatus.pointee = .haveData
            return buffer
        }

        converter.convert(to: convertedBuffer, error: &error, withInputFrom: inputBlock)

        return error == nil ? convertedBuffer : nil
    }

    private func calculateAudioLevel(_ buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData?[0] else { return }

        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return }

        var sum: Float = 0

        for i in 0..<frameLength {
            let sample = channelData[i]
            sum += sample * sample
        }

        let rms = sqrt(sum / Float(frameLength))
        let level = 20 * log10(max(rms, 0.000001))

        DispatchQueue.main.async {
            // Normalize to 0-1 range (assuming -60dB floor)
            self.audioLevel = max(0, min(1, (level + 60) / 60))
        }
    }

    private func startLevelMonitoring() {
        levelTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            // Level is updated in processAudioBuffer
            // This timer just keeps the UI responsive
            _ = self?.isRecording
        }
    }

    private func stopLevelMonitoring() {
        levelTimer?.invalidate()
        levelTimer = nil
    }

    // MARK: - Legacy Compatibility

    static var availableInputDevices: [AudioDevice] {
        return getAudioInputDevices()
    }
}

// MARK: - Audio Device Model

struct AudioDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let name: String
    let sampleRate: Double
    let inputChannels: Int

    var description: String {
        "\(name) (\(Int(sampleRate)) Hz, \(inputChannels) ch)"
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: AudioDevice, rhs: AudioDevice) -> Bool {
        lhs.id == rhs.id
    }
}

// MARK: - Errors

enum RecorderError: Error, LocalizedError {
    case invalidFormat
    case noInputDevice
    case recordingFailed
    case deviceSelectionFailed

    var errorDescription: String? {
        switch self {
        case .invalidFormat:
            return "Invalid audio format"
        case .noInputDevice:
            return "No audio input device available"
        case .recordingFailed:
            return "Failed to start recording"
        case .deviceSelectionFailed:
            return "Failed to select audio device"
        }
    }
}
