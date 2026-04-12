import Foundation
import Accelerate

/// RTL-SDR Controller with librtlsdr bindings
/// Note: Requires librtlsdr to be installed and a bridging header for full hardware support.
/// Without native bindings, this implementation provides a simulation mode for UI development.
class RTLSDRController: ObservableObject, SDRController {
    @Published var isRunning = false
    @Published var spectrumData: [Float] = []
    @Published var deviceCount = 0
    @Published var deviceName = ""
    @Published var errorMessage: String?
    @Published var signalStrength: Float = 0

    // Device parameters
    private var centerFrequency: Double = 145_800_000
    private var sampleRate: Int = 2_400_000
    private var gain: Double = 30
    private var agcEnabled = false
    private var deviceIndex: UInt32 = 0
    private var ppmCorrection: Int = 0

    // Streaming state
    private var receiveThread: Thread?
    private var shouldContinue = false
    private var isHardwareAvailable = false

    // Ring buffer for IQ samples
    private let bufferSize = 262144 // 256KB ring buffer
    private var ringBuffer: [UInt8]
    private var writeIndex = 0
    private var readIndex = 0
    private let bufferLock = NSLock()

    // Sample callback for recording
    var sampleCallback: (([UInt8]) -> Void)?

    // FFT setup for spectrum display
    private var fftSetup: vDSP_DFT_Setup?
    private let fftSize = 2048

    // Device handle (would be rtlsdr_dev_t* in real implementation)
    private var deviceHandle: UnsafeMutableRawPointer?

    init() {
        ringBuffer = [UInt8](repeating: 0, count: bufferSize)
        setupFFT()
        checkHardwareAvailability()
    }

    deinit {
        // Stop streaming without dispatching to main queue
        shouldContinue = false
        receiveThread?.cancel()
        receiveThread = nil

        // Close device directly if open
        if let handle = deviceHandle, isHardwareAvailable {
            if let libHandle = dlopen("librtlsdr.dylib", RTLD_NOW) ??
                              dlopen("/opt/homebrew/lib/librtlsdr.dylib", RTLD_NOW) ??
                              dlopen("/usr/local/lib/librtlsdr.dylib", RTLD_NOW) {
                typealias CloseFunc = @convention(c) (UnsafeMutableRawPointer) -> Int32
                if let sym = dlsym(libHandle, "rtlsdr_close") {
                    let func_ptr = unsafeBitCast(sym, to: CloseFunc.self)
                    _ = func_ptr(handle)
                }
                dlclose(libHandle)
            }
        }

        if let setup = fftSetup {
            vDSP_DFT_DestroySetup(setup)
        }
    }

    // MARK: - Hardware Detection

    private func checkHardwareAvailability() {
        // Check if librtlsdr is available
        // In a real implementation, this would use dlopen to check for librtlsdr.dylib
        // or use a Swift package that wraps librtlsdr

        // For now, check if we can load the library
        if let handle = dlopen("librtlsdr.dylib", RTLD_NOW) {
            dlclose(handle)
            isHardwareAvailable = true
        } else if let handle = dlopen("/opt/homebrew/lib/librtlsdr.dylib", RTLD_NOW) {
            dlclose(handle)
            isHardwareAvailable = true
        } else if let handle = dlopen("/usr/local/lib/librtlsdr.dylib", RTLD_NOW) {
            dlclose(handle)
            isHardwareAvailable = true
        } else {
            isHardwareAvailable = false
            print("librtlsdr not found - running in simulation mode")
        }
    }

    func detectDevices() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else { return }

            if self.isHardwareAvailable {
                // Call librtlsdr to get device count
                let count = self.rtlsdrGetDeviceCount()

                DispatchQueue.main.async {
                    self.deviceCount = Int(count)
                    if count > 0 {
                        self.deviceName = self.rtlsdrGetDeviceName(0)
                    } else {
                        self.deviceName = "No devices found"
                    }
                }
            } else {
                DispatchQueue.main.async {
                    self.deviceCount = 0
                    self.deviceName = "librtlsdr not installed"
                    self.errorMessage = "Install librtlsdr: brew install librtlsdr"
                }
            }
        }
    }

    // MARK: - librtlsdr Wrapper Functions

    private func rtlsdrGetDeviceCount() -> UInt32 {
        guard isHardwareAvailable else { return 0 }

        typealias GetDeviceCountFunc = @convention(c) () -> UInt32

        guard let libHandle = dlopen("librtlsdr.dylib", RTLD_NOW) ??
                              dlopen("/opt/homebrew/lib/librtlsdr.dylib", RTLD_NOW) ??
                              dlopen("/usr/local/lib/librtlsdr.dylib", RTLD_NOW) else {
            return 0
        }
        defer { dlclose(libHandle) }

        guard let sym = dlsym(libHandle, "rtlsdr_get_device_count") else { return 0 }
        let func_ptr = unsafeBitCast(sym, to: GetDeviceCountFunc.self)

        return func_ptr()
    }

    private func rtlsdrGetDeviceName(_ index: UInt32) -> String {
        guard isHardwareAvailable else { return "Unknown" }

        typealias GetDeviceNameFunc = @convention(c) (UInt32) -> UnsafePointer<CChar>?

        guard let libHandle = dlopen("librtlsdr.dylib", RTLD_NOW) ??
                              dlopen("/opt/homebrew/lib/librtlsdr.dylib", RTLD_NOW) ??
                              dlopen("/usr/local/lib/librtlsdr.dylib", RTLD_NOW) else {
            return "Unknown"
        }
        defer { dlclose(libHandle) }

        guard let sym = dlsym(libHandle, "rtlsdr_get_device_name") else { return "Unknown" }
        let func_ptr = unsafeBitCast(sym, to: GetDeviceNameFunc.self)

        if let namePtr = func_ptr(index) {
            return String(cString: namePtr)
        }
        return "Unknown"
    }

    // MARK: - Device Control

    func connect() {
        guard !isRunning else { return }

        if isHardwareAvailable {
            let result = openDevice()
            if result != 0 {
                DispatchQueue.main.async {
                    self.errorMessage = "Failed to open RTL-SDR device (error: \(result))"
                }
                return
            }

            // Configure device
            configureSampleRate()
            configureFrequency()
            configureGain()
            configurePPM()

            // Reset buffer
            resetBuffer()
        } else {
            print("Running in simulation mode")
        }
    }

    func disconnect() {
        stop()
        closeDevice()
    }

    private func openDevice() -> Int32 {
        guard isHardwareAvailable else { return -1 }

        typealias OpenFunc = @convention(c) (UnsafeMutablePointer<UnsafeMutableRawPointer?>, UInt32) -> Int32

        guard let libHandle = dlopen("librtlsdr.dylib", RTLD_NOW) ??
                              dlopen("/opt/homebrew/lib/librtlsdr.dylib", RTLD_NOW) ??
                              dlopen("/usr/local/lib/librtlsdr.dylib", RTLD_NOW) else {
            return -1
        }
        defer { dlclose(libHandle) }

        guard let sym = dlsym(libHandle, "rtlsdr_open") else { return -1 }
        let func_ptr = unsafeBitCast(sym, to: OpenFunc.self)

        var handle: UnsafeMutableRawPointer?
        let result = func_ptr(&handle, deviceIndex)

        if result == 0 {
            deviceHandle = handle
        }

        return result
    }

    private func closeDevice() {
        guard let handle = deviceHandle, isHardwareAvailable else { return }

        typealias CloseFunc = @convention(c) (UnsafeMutableRawPointer) -> Int32

        guard let libHandle = dlopen("librtlsdr.dylib", RTLD_NOW) ??
                              dlopen("/opt/homebrew/lib/librtlsdr.dylib", RTLD_NOW) ??
                              dlopen("/usr/local/lib/librtlsdr.dylib", RTLD_NOW) else {
            return
        }
        defer { dlclose(libHandle) }

        guard let sym = dlsym(libHandle, "rtlsdr_close") else { return }
        let func_ptr = unsafeBitCast(sym, to: CloseFunc.self)

        _ = func_ptr(handle)
        deviceHandle = nil
    }

    private func resetBuffer() {
        guard let handle = deviceHandle, isHardwareAvailable else { return }

        typealias ResetBufferFunc = @convention(c) (UnsafeMutableRawPointer) -> Int32

        guard let libHandle = dlopen("librtlsdr.dylib", RTLD_NOW) ??
                              dlopen("/opt/homebrew/lib/librtlsdr.dylib", RTLD_NOW) ??
                              dlopen("/usr/local/lib/librtlsdr.dylib", RTLD_NOW) else {
            return
        }
        defer { dlclose(libHandle) }

        guard let sym = dlsym(libHandle, "rtlsdr_reset_buffer") else { return }
        let func_ptr = unsafeBitCast(sym, to: ResetBufferFunc.self)

        _ = func_ptr(handle)
    }

    // MARK: - Configuration

    private func configureSampleRate() {
        guard let handle = deviceHandle, isHardwareAvailable else { return }

        typealias SetSampleRateFunc = @convention(c) (UnsafeMutableRawPointer, UInt32) -> Int32

        guard let libHandle = dlopen("librtlsdr.dylib", RTLD_NOW) ??
                              dlopen("/opt/homebrew/lib/librtlsdr.dylib", RTLD_NOW) ??
                              dlopen("/usr/local/lib/librtlsdr.dylib", RTLD_NOW) else {
            return
        }
        defer { dlclose(libHandle) }

        guard let sym = dlsym(libHandle, "rtlsdr_set_sample_rate") else { return }
        let func_ptr = unsafeBitCast(sym, to: SetSampleRateFunc.self)

        _ = func_ptr(handle, UInt32(sampleRate))
    }

    private func configureFrequency() {
        guard let handle = deviceHandle, isHardwareAvailable else { return }

        typealias SetFreqFunc = @convention(c) (UnsafeMutableRawPointer, UInt32) -> Int32

        guard let libHandle = dlopen("librtlsdr.dylib", RTLD_NOW) ??
                              dlopen("/opt/homebrew/lib/librtlsdr.dylib", RTLD_NOW) ??
                              dlopen("/usr/local/lib/librtlsdr.dylib", RTLD_NOW) else {
            return
        }
        defer { dlclose(libHandle) }

        guard let sym = dlsym(libHandle, "rtlsdr_set_center_freq") else { return }
        let func_ptr = unsafeBitCast(sym, to: SetFreqFunc.self)

        _ = func_ptr(handle, UInt32(centerFrequency))
    }

    private func configureGain() {
        guard let handle = deviceHandle, isHardwareAvailable else { return }

        typealias SetGainModeFunc = @convention(c) (UnsafeMutableRawPointer, Int32) -> Int32
        typealias SetGainFunc = @convention(c) (UnsafeMutableRawPointer, Int32) -> Int32

        guard let libHandle = dlopen("librtlsdr.dylib", RTLD_NOW) ??
                              dlopen("/opt/homebrew/lib/librtlsdr.dylib", RTLD_NOW) ??
                              dlopen("/usr/local/lib/librtlsdr.dylib", RTLD_NOW) else {
            return
        }
        defer { dlclose(libHandle) }

        // Set manual gain mode (1 = manual, 0 = auto)
        if let sym = dlsym(libHandle, "rtlsdr_set_tuner_gain_mode") {
            let func_ptr = unsafeBitCast(sym, to: SetGainModeFunc.self)
            _ = func_ptr(handle, agcEnabled ? 0 : 1)
        }

        // Set gain value (in tenths of dB)
        if !agcEnabled, let sym = dlsym(libHandle, "rtlsdr_set_tuner_gain") {
            let func_ptr = unsafeBitCast(sym, to: SetGainFunc.self)
            _ = func_ptr(handle, Int32(gain * 10))
        }
    }

    private func configurePPM() {
        guard let handle = deviceHandle, isHardwareAvailable else { return }

        typealias SetPPMFunc = @convention(c) (UnsafeMutableRawPointer, Int32) -> Int32

        guard let libHandle = dlopen("librtlsdr.dylib", RTLD_NOW) ??
                              dlopen("/opt/homebrew/lib/librtlsdr.dylib", RTLD_NOW) ??
                              dlopen("/usr/local/lib/librtlsdr.dylib", RTLD_NOW) else {
            return
        }
        defer { dlclose(libHandle) }

        guard let sym = dlsym(libHandle, "rtlsdr_set_freq_correction") else { return }
        let func_ptr = unsafeBitCast(sym, to: SetPPMFunc.self)

        _ = func_ptr(handle, Int32(ppmCorrection))
    }

    // MARK: - Streaming Control

    func start(frequency: Double, sampleRate: Int, gain: Double) {
        self.centerFrequency = frequency
        self.sampleRate = sampleRate
        self.gain = gain

        connect()
        startStreaming()
    }

    func stop() {
        stopStreaming()
        disconnect()
    }

    func startStreaming() {
        guard !isRunning else { return }

        shouldContinue = true
        isRunning = true

        receiveThread = Thread { [weak self] in
            self?.receiveLoop()
        }
        receiveThread?.qualityOfService = .userInteractive
        receiveThread?.name = "RTL-SDR Receive Thread"
        receiveThread?.start()
    }

    func stopStreaming() {
        shouldContinue = false

        if isHardwareAvailable, let handle = deviceHandle {
            // Cancel async read if in progress
            cancelAsyncRead(handle)
        }

        receiveThread?.cancel()
        receiveThread = nil

        DispatchQueue.main.async {
            self.isRunning = false
        }
    }

    private func cancelAsyncRead(_ handle: UnsafeMutableRawPointer) {
        typealias CancelAsyncFunc = @convention(c) (UnsafeMutableRawPointer) -> Int32

        guard let libHandle = dlopen("librtlsdr.dylib", RTLD_NOW) ??
                              dlopen("/opt/homebrew/lib/librtlsdr.dylib", RTLD_NOW) ??
                              dlopen("/usr/local/lib/librtlsdr.dylib", RTLD_NOW) else {
            return
        }
        defer { dlclose(libHandle) }

        guard let sym = dlsym(libHandle, "rtlsdr_cancel_async") else { return }
        let func_ptr = unsafeBitCast(sym, to: CancelAsyncFunc.self)

        _ = func_ptr(handle)
    }

    // MARK: - Receive Loop

    private func receiveLoop() {
        if isHardwareAvailable && deviceHandle != nil {
            hardwareReceiveLoop()
        } else {
            simulatedReceiveLoop()
        }
    }

    private func hardwareReceiveLoop() {
        guard let handle = deviceHandle else { return }

        let readSize = 16384
        var buffer = [UInt8](repeating: 0, count: readSize)

        typealias ReadSyncFunc = @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<UInt8>, Int32, UnsafeMutablePointer<Int32>) -> Int32

        guard let libHandle = dlopen("librtlsdr.dylib", RTLD_NOW) ??
                              dlopen("/opt/homebrew/lib/librtlsdr.dylib", RTLD_NOW) ??
                              dlopen("/usr/local/lib/librtlsdr.dylib", RTLD_NOW) else {
            return
        }
        defer { dlclose(libHandle) }

        guard let sym = dlsym(libHandle, "rtlsdr_read_sync") else { return }
        let readFunc = unsafeBitCast(sym, to: ReadSyncFunc.self)

        while shouldContinue {
            var bytesRead: Int32 = 0
            let result = readFunc(handle, &buffer, Int32(readSize), &bytesRead)

            if result == 0 && bytesRead > 0 {
                let samples = Array(buffer[0..<Int(bytesRead)])
                processSamples(samples)
            } else if result != 0 {
                DispatchQueue.main.async {
                    self.errorMessage = "Read error: \(result)"
                }
                break
            }
        }
    }

    private func simulatedReceiveLoop() {
        // Generate simulated IQ samples for testing/demo
        while shouldContinue {
            let sampleCount = fftSize * 2
            var samples = [UInt8](repeating: 0, count: sampleCount)

            // Generate noise with optional simulated signal
            let time = Date().timeIntervalSince1970
            for i in stride(from: 0, to: sampleCount, by: 2) {
                // Base noise
                let noiseI = Float.random(in: -0.3...0.3)
                let noiseQ = Float.random(in: -0.3...0.3)

                // Add a simulated carrier at center
                let phase = Float(time * 1000 + Double(i / 2)) * 0.01
                let signalI = sin(phase) * 0.5
                let signalQ = cos(phase) * 0.5

                // Convert to unsigned 8-bit
                let i_sample = UInt8(clamping: Int((noiseI + signalI + 1.0) * 127.5))
                let q_sample = UInt8(clamping: Int((noiseQ + signalQ + 1.0) * 127.5))

                samples[i] = i_sample
                samples[i + 1] = q_sample
            }

            processSamples(samples)
            Thread.sleep(forTimeInterval: 0.05)
        }
    }

    private func processSamples(_ samples: [UInt8]) {
        // Store in ring buffer
        bufferLock.lock()
        for sample in samples {
            ringBuffer[writeIndex] = sample
            writeIndex = (writeIndex + 1) % bufferSize
        }
        bufferLock.unlock()

        // Call sample callback for recording
        sampleCallback?(samples)

        // Convert to float for spectrum analysis
        var floatSamples = samples.map { (Float($0) - 127.5) / 127.5 }

        // Calculate signal strength (RMS)
        var sumSquared: Float = 0
        vDSP_svesq(floatSamples, 1, &sumSquared, vDSP_Length(floatSamples.count))
        let rms = sqrt(sumSquared / Float(floatSamples.count))
        let dbfs = 20 * log10(max(rms, 0.00001))

        // Compute spectrum for display
        let spectrum = computeSpectrum(&floatSamples)

        DispatchQueue.main.async { [weak self] in
            self?.spectrumData = spectrum
            self?.signalStrength = dbfs
        }
    }

    // MARK: - Public Configuration Methods

    func setFrequency(_ frequency: Double) {
        centerFrequency = frequency
        if isRunning && deviceHandle != nil {
            configureFrequency()
        }
    }

    func setGain(_ newGain: Double) {
        self.gain = newGain
        if isRunning && deviceHandle != nil {
            configureGain()
        }
    }

    func setSampleRate(_ rate: Double) {
        self.sampleRate = Int(rate)
        if isRunning && deviceHandle != nil {
            configureSampleRate()
        }
    }

    func setAGC(_ enabled: Bool) {
        agcEnabled = enabled
        if isRunning && deviceHandle != nil {
            configureGain()
        }
    }

    func setPPMCorrection(_ ppm: Int) {
        ppmCorrection = ppm
        if isRunning && deviceHandle != nil {
            configurePPM()
        }
    }

    func setDeviceIndex(_ index: UInt32) {
        deviceIndex = index
    }

    // MARK: - FFT Processing

    private func setupFFT() {
        fftSetup = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(fftSize), .FORWARD)
    }

    private func computeSpectrum(_ samples: inout [Float]) -> [Float] {
        guard let fftSetup = fftSetup, samples.count >= fftSize * 2 else { return [] }

        // Separate I and Q channels
        var realPart = [Float](repeating: 0, count: fftSize)
        var imagPart = [Float](repeating: 0, count: fftSize)

        for i in 0..<fftSize {
            realPart[i] = samples[i * 2]
            imagPart[i] = samples[i * 2 + 1]
        }

        // Apply Blackman-Harris window for better sidelobe suppression
        var window = [Float](repeating: 0, count: fftSize)
        vDSP_blkman_window(&window, vDSP_Length(fftSize), 0)
        vDSP_vmul(realPart, 1, window, 1, &realPart, 1, vDSP_Length(fftSize))
        vDSP_vmul(imagPart, 1, window, 1, &imagPart, 1, vDSP_Length(fftSize))

        // Perform FFT
        var outputReal = [Float](repeating: 0, count: fftSize)
        var outputImag = [Float](repeating: 0, count: fftSize)

        realPart.withUnsafeBufferPointer { realPtr in
            imagPart.withUnsafeBufferPointer { imagPtr in
                outputReal.withUnsafeMutableBufferPointer { outRealPtr in
                    outputImag.withUnsafeMutableBufferPointer { outImagPtr in
                        vDSP_DFT_Execute(fftSetup,
                                         realPtr.baseAddress!,
                                         imagPtr.baseAddress!,
                                         outRealPtr.baseAddress!,
                                         outImagPtr.baseAddress!)
                    }
                }
            }
        }

        // Calculate magnitude
        var magnitudes = [Float](repeating: 0, count: fftSize)
        var splitComplex = DSPSplitComplex(realp: &outputReal, imagp: &outputImag)
        vDSP_zvabs(&splitComplex, 1, &magnitudes, 1, vDSP_Length(fftSize))

        // Convert to dB with reference level
        var one: Float = 1.0
        vDSP_vdbcon(magnitudes, 1, &one, &magnitudes, 1, vDSP_Length(fftSize), 0)

        // Normalize to reasonable display range
        var minDB: Float = -100
        var maxDB: Float = 0
        vDSP_vclip(magnitudes, 1, &minDB, &maxDB, &magnitudes, 1, vDSP_Length(fftSize))

        // FFT shift (move DC to center)
        let halfSize = fftSize / 2
        var shifted = [Float](repeating: 0, count: fftSize)
        for i in 0..<halfSize {
            shifted[i] = magnitudes[halfSize + i]
            shifted[halfSize + i] = magnitudes[i]
        }

        return shifted
    }

    // MARK: - Sample Access

    /// Get raw IQ samples from ring buffer
    func getRawSamples(count: Int) -> [UInt8]? {
        guard isRunning else { return nil }

        bufferLock.lock()
        defer { bufferLock.unlock() }

        let available = (writeIndex - readIndex + bufferSize) % bufferSize
        guard available >= count else { return nil }

        var samples = [UInt8](repeating: 0, count: count)
        for i in 0..<count {
            samples[i] = ringBuffer[(readIndex + i) % bufferSize]
        }
        readIndex = (readIndex + count) % bufferSize

        return samples
    }

    /// Get available gain values for the tuner
    func getAvailableGains() -> [Int] {
        guard let handle = deviceHandle, isHardwareAvailable else {
            // Return typical RTL-SDR gain values
            return [0, 9, 14, 27, 37, 77, 87, 125, 144, 157, 166, 197, 207, 229, 254, 280, 297, 328, 338, 364, 372, 386, 402, 421, 434, 439, 445, 480, 496]
        }

        typealias GetGainsFunc = @convention(c) (UnsafeMutableRawPointer, UnsafeMutablePointer<Int32>?) -> Int32

        guard let libHandle = dlopen("librtlsdr.dylib", RTLD_NOW) ??
                              dlopen("/opt/homebrew/lib/librtlsdr.dylib", RTLD_NOW) ??
                              dlopen("/usr/local/lib/librtlsdr.dylib", RTLD_NOW) else {
            return []
        }
        defer { dlclose(libHandle) }

        guard let sym = dlsym(libHandle, "rtlsdr_get_tuner_gains") else { return [] }
        let func_ptr = unsafeBitCast(sym, to: GetGainsFunc.self)

        // First call to get count
        let count = func_ptr(handle, nil)
        guard count > 0 else { return [] }

        // Second call to get values
        var gains = [Int32](repeating: 0, count: Int(count))
        _ = gains.withUnsafeMutableBufferPointer { ptr in
            func_ptr(handle, ptr.baseAddress)
        }

        return gains.map { Int($0) }
    }
}
