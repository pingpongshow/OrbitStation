import Foundation
import Accelerate

/// PlutoSDR Controller with libiio bindings
/// Note: Requires libiio to be installed for full hardware support.
/// Without native bindings, this implementation provides a simulation mode.
class PlutoSDRController: ObservableObject, SDRController {
    @Published var isRunning = false
    @Published var spectrumData: [Float] = []
    @Published var isConnected = false
    @Published var deviceInfo: String = ""
    @Published var errorMessage: String?
    @Published var signalStrength: Float = 0

    // Device parameters
    private var uri: String = "ip:192.168.2.1"
    private var centerFrequency: Double = 145_800_000
    private var sampleRate: Int = 2_400_000
    private var bandwidth: Int = 2_000_000
    private var gain: Double = 30
    private var agcEnabled = true
    private var gainMode: GainMode = .slowAttack

    // Thread control
    private var receiveThread: Thread?
    private var shouldContinue = false
    private var isHardwareAvailable = false

    // Ring buffer for IQ samples
    private let bufferSize = 524288 // 512KB ring buffer
    private var ringBuffer: [Float]
    private var writeIndex = 0
    private var readIndex = 0
    private let bufferLock = NSLock()

    // Sample callback for recording
    var sampleCallback: (([Float]) -> Void)?

    // FFT setup
    private var fftSetup: vDSP_DFT_Setup?
    private let fftSize = 2048

    // libiio handles
    private var iioContext: UnsafeMutableRawPointer?
    private var rxDevice: UnsafeMutableRawPointer?
    private var txDevice: UnsafeMutableRawPointer?
    private var phyDevice: UnsafeMutableRawPointer?
    private var rxBuffer: UnsafeMutableRawPointer?
    private var txBuffer: UnsafeMutableRawPointer?

    // Transmit support
    @Published var txEnabled = false
    private var txFrequency: Double = 0
    private var txGain: Double = -10  // dB attenuation

    enum GainMode: String, CaseIterable {
        case manual = "manual"
        case slowAttack = "slow_attack"
        case fastAttack = "fast_attack"
        case hybrid = "hybrid"
    }

    init() {
        ringBuffer = [Float](repeating: 0, count: bufferSize)
        setupFFT()
        checkHardwareAvailability()
    }

    deinit {
        // Stop streaming without dispatching to main queue
        shouldContinue = false
        receiveThread?.cancel()
        receiveThread = nil

        // Destroy buffers and context directly
        if isHardwareAvailable {
            if let buffer = rxBuffer, let libHandle = dlopen("libiio.dylib", RTLD_NOW) ??
                   dlopen("/opt/homebrew/lib/libiio.dylib", RTLD_NOW) ??
                   dlopen("/usr/local/lib/libiio.dylib", RTLD_NOW) {
                typealias DestroyBufferFunc = @convention(c) (UnsafeMutableRawPointer) -> Void
                if let sym = dlsym(libHandle, "iio_buffer_destroy") {
                    let func_ptr = unsafeBitCast(sym, to: DestroyBufferFunc.self)
                    func_ptr(buffer)
                }
                dlclose(libHandle)
            }

            if let ctx = iioContext, let libHandle = dlopen("libiio.dylib", RTLD_NOW) ??
                   dlopen("/opt/homebrew/lib/libiio.dylib", RTLD_NOW) ??
                   dlopen("/usr/local/lib/libiio.dylib", RTLD_NOW) {
                typealias DestroyContextFunc = @convention(c) (UnsafeMutableRawPointer) -> Void
                if let sym = dlsym(libHandle, "iio_context_destroy") {
                    let func_ptr = unsafeBitCast(sym, to: DestroyContextFunc.self)
                    func_ptr(ctx)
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
        // Check if libiio is available
        if let handle = dlopen("libiio.dylib", RTLD_NOW) {
            dlclose(handle)
            isHardwareAvailable = true
        } else if let handle = dlopen("/opt/homebrew/lib/libiio.dylib", RTLD_NOW) {
            dlclose(handle)
            isHardwareAvailable = true
        } else if let handle = dlopen("/usr/local/lib/libiio.dylib", RTLD_NOW) {
            dlclose(handle)
            isHardwareAvailable = true
        } else {
            isHardwareAvailable = false
            print("libiio not found - running in simulation mode")
        }
    }

    // MARK: - Connection Management

    func connect(uri: String = "ip:192.168.2.1") {
        self.uri = uri

        if isHardwareAvailable {
            let result = createContext()
            if result {
                findDevices()
                configureDevice()

                DispatchQueue.main.async {
                    self.isConnected = true
                    self.deviceInfo = self.getDeviceInfo()
                }
            } else {
                DispatchQueue.main.async {
                    self.isConnected = false
                    self.errorMessage = "Failed to connect to PlutoSDR at \(uri)"
                }
            }
        } else {
            // Simulation mode
            DispatchQueue.main.async {
                self.isConnected = true
                self.deviceInfo = "ADALM-PLUTO (Simulation Mode)"
                self.errorMessage = "Install libiio: brew install libiio"
            }
        }
    }

    func disconnect() {
        stop()

        if isHardwareAvailable {
            destroyBuffers()
            destroyContext()
        }

        DispatchQueue.main.async {
            self.isConnected = false
            self.deviceInfo = ""
        }
    }

    // MARK: - libiio Context Management

    private func createContext() -> Bool {
        guard isHardwareAvailable else { return false }

        typealias CreateContextFunc = @convention(c) (UnsafePointer<CChar>) -> UnsafeMutableRawPointer?

        guard let libHandle = loadLibiio() else { return false }
        defer { dlclose(libHandle) }

        guard let sym = dlsym(libHandle, "iio_create_context_from_uri") else { return false }
        let func_ptr = unsafeBitCast(sym, to: CreateContextFunc.self)

        iioContext = uri.withCString { func_ptr($0) }
        return iioContext != nil
    }

    private func destroyContext() {
        guard let ctx = iioContext, isHardwareAvailable else { return }

        typealias DestroyContextFunc = @convention(c) (UnsafeMutableRawPointer) -> Void

        guard let libHandle = loadLibiio() else { return }
        defer { dlclose(libHandle) }

        guard let sym = dlsym(libHandle, "iio_context_destroy") else { return }
        let func_ptr = unsafeBitCast(sym, to: DestroyContextFunc.self)

        func_ptr(ctx)
        iioContext = nil
        rxDevice = nil
        txDevice = nil
        phyDevice = nil
    }

    private func findDevices() {
        guard let ctx = iioContext, isHardwareAvailable else { return }

        typealias FindDeviceFunc = @convention(c) (UnsafeMutableRawPointer, UnsafePointer<CChar>) -> UnsafeMutableRawPointer?

        guard let libHandle = loadLibiio() else { return }
        defer { dlclose(libHandle) }

        guard let sym = dlsym(libHandle, "iio_context_find_device") else { return }
        let func_ptr = unsafeBitCast(sym, to: FindDeviceFunc.self)

        // Find RX streaming device (cf-ad9361-lpc)
        rxDevice = "cf-ad9361-lpc".withCString { func_ptr(ctx, $0) }

        // Find TX streaming device (cf-ad9361-dds-core-lpc)
        txDevice = "cf-ad9361-dds-core-lpc".withCString { func_ptr(ctx, $0) }

        // Find PHY device for configuration (ad9361-phy)
        phyDevice = "ad9361-phy".withCString { func_ptr(ctx, $0) }
    }

    private func getDeviceInfo() -> String {
        guard let ctx = iioContext, isHardwareAvailable else {
            return "ADALM-PLUTO (AD9361)"
        }

        typealias GetNameFunc = @convention(c) (UnsafeMutableRawPointer) -> UnsafePointer<CChar>?
        typealias GetDescFunc = @convention(c) (UnsafeMutableRawPointer) -> UnsafePointer<CChar>?

        guard let libHandle = loadLibiio() else { return "ADALM-PLUTO" }
        defer { dlclose(libHandle) }

        var info = "ADALM-PLUTO"

        if let sym = dlsym(libHandle, "iio_context_get_name"),
           let namePtr = unsafeBitCast(sym, to: GetNameFunc.self)(ctx) {
            info = String(cString: namePtr)
        }

        if let sym = dlsym(libHandle, "iio_context_get_description"),
           let descPtr = unsafeBitCast(sym, to: GetDescFunc.self)(ctx) {
            info += " - " + String(cString: descPtr)
        }

        return info
    }

    // MARK: - Device Configuration

    private func configureDevice() {
        configureRxFrequency()
        configureSampleRate()
        configureBandwidth()
        configureGain()
    }

    private func configureRxFrequency() {
        writePhyAttribute(channel: "altvoltage0", attr: "frequency", value: Int64(centerFrequency))
    }

    private func configureTxFrequency() {
        writePhyAttribute(channel: "altvoltage1", attr: "frequency", value: Int64(txFrequency))
    }

    private func configureSampleRate() {
        writePhyAttribute(channel: "voltage0", attr: "sampling_frequency", value: Int64(sampleRate))
    }

    private func configureBandwidth() {
        writePhyAttribute(channel: "voltage0", attr: "rf_bandwidth", value: Int64(bandwidth))
    }

    private func configureGain() {
        // Set gain control mode
        writePhyAttributeString(channel: "voltage0", attr: "gain_control_mode", value: gainMode.rawValue)

        // If manual mode, set the actual gain value
        if gainMode == .manual {
            writePhyAttribute(channel: "voltage0", attr: "hardwaregain", value: Int64(gain))
        }
    }

    private func writePhyAttribute(channel: String, attr: String, value: Int64) {
        guard let phy = phyDevice, isHardwareAvailable else { return }

        typealias FindChannelFunc = @convention(c) (UnsafeMutableRawPointer, UnsafePointer<CChar>, Bool) -> UnsafeMutableRawPointer?
        typealias WriteAttrFunc = @convention(c) (UnsafeMutableRawPointer, UnsafePointer<CChar>, Int64) -> Int

        guard let libHandle = loadLibiio() else { return }
        defer { dlclose(libHandle) }

        guard let findSym = dlsym(libHandle, "iio_device_find_channel"),
              let writeSym = dlsym(libHandle, "iio_channel_attr_write_longlong") else { return }

        let findFunc = unsafeBitCast(findSym, to: FindChannelFunc.self)
        let writeFunc = unsafeBitCast(writeSym, to: WriteAttrFunc.self)

        // Try output channel first, then input
        var ch = channel.withCString { findFunc(phy, $0, true) }
        if ch == nil {
            ch = channel.withCString { findFunc(phy, $0, false) }
        }

        guard let chn = ch else { return }

        _ = attr.withCString { writeFunc(chn, $0, value) }
    }

    private func writePhyAttributeString(channel: String, attr: String, value: String) {
        guard let phy = phyDevice, isHardwareAvailable else { return }

        typealias FindChannelFunc = @convention(c) (UnsafeMutableRawPointer, UnsafePointer<CChar>, Bool) -> UnsafeMutableRawPointer?
        typealias WriteAttrFunc = @convention(c) (UnsafeMutableRawPointer, UnsafePointer<CChar>, UnsafePointer<CChar>) -> Int

        guard let libHandle = loadLibiio() else { return }
        defer { dlclose(libHandle) }

        guard let findSym = dlsym(libHandle, "iio_device_find_channel"),
              let writeSym = dlsym(libHandle, "iio_channel_attr_write") else { return }

        let findFunc = unsafeBitCast(findSym, to: FindChannelFunc.self)
        let writeFunc = unsafeBitCast(writeSym, to: WriteAttrFunc.self)

        var ch = channel.withCString { findFunc(phy, $0, true) }
        if ch == nil {
            ch = channel.withCString { findFunc(phy, $0, false) }
        }

        guard let chn = ch else { return }

        _ = attr.withCString { attrStr in
            value.withCString { valStr in
                writeFunc(chn, attrStr, valStr)
            }
        }
    }

    // MARK: - Buffer Management

    private func createRxBuffer(sampleCount: Int) -> Bool {
        guard let rx = rxDevice, isHardwareAvailable else { return false }

        typealias FindChannelFunc = @convention(c) (UnsafeMutableRawPointer, UnsafePointer<CChar>, Bool) -> UnsafeMutableRawPointer?
        typealias EnableChannelFunc = @convention(c) (UnsafeMutableRawPointer) -> Void
        typealias CreateBufferFunc = @convention(c) (UnsafeMutableRawPointer, Int, Bool) -> UnsafeMutableRawPointer?

        guard let libHandle = loadLibiio() else { return false }
        defer { dlclose(libHandle) }

        guard let findSym = dlsym(libHandle, "iio_device_find_channel"),
              let enableSym = dlsym(libHandle, "iio_channel_enable"),
              let createSym = dlsym(libHandle, "iio_device_create_buffer") else { return false }

        let findFunc = unsafeBitCast(findSym, to: FindChannelFunc.self)
        let enableFunc = unsafeBitCast(enableSym, to: EnableChannelFunc.self)
        let createFunc = unsafeBitCast(createSym, to: CreateBufferFunc.self)

        // Enable I and Q channels
        if let rxI = "voltage0".withCString({ findFunc(rx, $0, false) }) {
            enableFunc(rxI)
        }
        if let rxQ = "voltage1".withCString({ findFunc(rx, $0, false) }) {
            enableFunc(rxQ)
        }

        // Create buffer
        rxBuffer = createFunc(rx, sampleCount, false)
        return rxBuffer != nil
    }

    private func destroyBuffers() {
        guard isHardwareAvailable else { return }

        typealias DestroyBufferFunc = @convention(c) (UnsafeMutableRawPointer) -> Void

        guard let libHandle = loadLibiio() else { return }
        defer { dlclose(libHandle) }

        guard let sym = dlsym(libHandle, "iio_buffer_destroy") else { return }
        let func_ptr = unsafeBitCast(sym, to: DestroyBufferFunc.self)

        if let buf = rxBuffer {
            func_ptr(buf)
            rxBuffer = nil
        }
        if let buf = txBuffer {
            func_ptr(buf)
            txBuffer = nil
        }
    }

    // MARK: - Streaming Control

    func start(frequency: Double, sampleRate: Int, gain: Double) {
        self.centerFrequency = frequency
        self.sampleRate = sampleRate
        self.gain = gain

        if !isConnected {
            connect(uri: uri)
        }

        configureDevice()
        startStreaming()
    }

    func stop() {
        stopStreaming()
    }

    func startStreaming() {
        guard !isRunning else { return }

        if isHardwareAvailable && rxDevice != nil {
            // Create buffer with 64K samples
            if !createRxBuffer(sampleCount: 65536) {
                DispatchQueue.main.async {
                    self.errorMessage = "Failed to create RX buffer"
                }
                return
            }
        }

        shouldContinue = true
        isRunning = true

        receiveThread = Thread { [weak self] in
            self?.receiveLoop()
        }
        receiveThread?.qualityOfService = .userInteractive
        receiveThread?.name = "PlutoSDR Receive Thread"
        receiveThread?.start()
    }

    func stopStreaming() {
        shouldContinue = false
        receiveThread?.cancel()
        receiveThread = nil

        if isHardwareAvailable {
            destroyBuffers()
        }

        DispatchQueue.main.async {
            self.isRunning = false
        }
    }

    // MARK: - Receive Loop

    private func receiveLoop() {
        if isHardwareAvailable && rxBuffer != nil {
            hardwareReceiveLoop()
        } else {
            simulatedReceiveLoop()
        }
    }

    private func hardwareReceiveLoop() {
        guard let buffer = rxBuffer else { return }

        typealias RefillFunc = @convention(c) (UnsafeMutableRawPointer) -> Int
        typealias FirstFunc = @convention(c) (UnsafeMutableRawPointer) -> UnsafeMutableRawPointer?
        typealias EndFunc = @convention(c) (UnsafeMutableRawPointer) -> UnsafeMutableRawPointer?
        typealias StepFunc = @convention(c) (UnsafeMutableRawPointer) -> Int

        guard let libHandle = loadLibiio() else { return }
        defer { dlclose(libHandle) }

        guard let refillSym = dlsym(libHandle, "iio_buffer_refill"),
              let firstSym = dlsym(libHandle, "iio_buffer_first"),
              let endSym = dlsym(libHandle, "iio_buffer_end"),
              let stepSym = dlsym(libHandle, "iio_buffer_step") else { return }

        let refillFunc = unsafeBitCast(refillSym, to: RefillFunc.self)
        let firstFunc = unsafeBitCast(firstSym, to: FirstFunc.self)
        let endFunc = unsafeBitCast(endSym, to: EndFunc.self)
        let stepFunc = unsafeBitCast(stepSym, to: StepFunc.self)

        while shouldContinue {
            // Refill buffer from device
            let bytesRead = refillFunc(buffer)
            if bytesRead < 0 {
                DispatchQueue.main.async {
                    self.errorMessage = "Buffer refill error: \(bytesRead)"
                }
                break
            }

            // Get buffer pointers
            guard let start = firstFunc(buffer),
                  let end = endFunc(buffer) else { continue }

            let step = stepFunc(buffer)
            let sampleCount = (end - start) / step

            // Read samples (PlutoSDR provides 12-bit samples in 16-bit containers)
            var floatSamples = [Float](repeating: 0, count: sampleCount * 2)

            var ptr = start
            var idx = 0
            while ptr < end && idx < floatSamples.count - 1 {
                let iSample = ptr.load(as: Int16.self)
                let qSample = ptr.advanced(by: 2).load(as: Int16.self)

                // Convert 12-bit to float (-1.0 to 1.0)
                floatSamples[idx] = Float(iSample) / 2048.0
                floatSamples[idx + 1] = Float(qSample) / 2048.0

                ptr = ptr.advanced(by: step)
                idx += 2
            }

            processSamples(floatSamples)
        }
    }

    private func simulatedReceiveLoop() {
        while shouldContinue {
            let sampleCount = fftSize * 2
            var samples = [Float](repeating: 0, count: sampleCount)

            // Generate simulated IQ samples
            let time = Date().timeIntervalSince1970
            for i in stride(from: 0, to: sampleCount, by: 2) {
                // Base noise
                let noiseI = Float.random(in: -0.2...0.2)
                let noiseQ = Float.random(in: -0.2...0.2)

                // Simulated carrier
                let phase = Float(time * 500 + Double(i / 2)) * 0.02
                let signalI = sin(phase) * 0.4
                let signalQ = cos(phase) * 0.4

                samples[i] = noiseI + signalI
                samples[i + 1] = noiseQ + signalQ
            }

            processSamples(samples)
            Thread.sleep(forTimeInterval: 0.05)
        }
    }

    private func processSamples(_ samples: [Float]) {
        // Store in ring buffer
        bufferLock.lock()
        for sample in samples {
            ringBuffer[writeIndex] = sample
            writeIndex = (writeIndex + 1) % bufferSize
        }
        bufferLock.unlock()

        // Call sample callback for recording
        sampleCallback?(samples)

        // Calculate signal strength
        var sumSquared: Float = 0
        vDSP_svesq(samples, 1, &sumSquared, vDSP_Length(samples.count))
        let rms = sqrt(sumSquared / Float(samples.count))
        let dbfs = 20 * log10(max(rms, 0.00001))

        // Compute spectrum
        var mutableSamples = samples
        let spectrum = computeSpectrum(&mutableSamples)

        DispatchQueue.main.async { [weak self] in
            self?.spectrumData = spectrum
            self?.signalStrength = dbfs
        }
    }

    // MARK: - Public Configuration Methods

    func setFrequency(_ frequency: Double) {
        centerFrequency = frequency
        if isConnected {
            configureRxFrequency()
        }
    }

    func setGain(_ newGain: Double) {
        self.gain = newGain
        if isConnected {
            configureGain()
        }
    }

    func setSampleRate(_ rate: Double) {
        self.sampleRate = Int(rate)
        if isConnected {
            configureSampleRate()
        }
    }

    func setBandwidth(_ bw: Int) {
        self.bandwidth = bw
        if isConnected {
            configureBandwidth()
        }
    }

    func setAGC(_ enabled: Bool) {
        agcEnabled = enabled
        gainMode = enabled ? .slowAttack : .manual
        if isConnected {
            configureGain()
        }
    }

    func setGainMode(_ mode: GainMode) {
        gainMode = mode
        if isConnected {
            configureGain()
        }
    }

    // MARK: - Transmit Functions

    func enableTx(frequency: Double, gain: Double) {
        txFrequency = frequency
        txGain = gain
        txEnabled = true

        if isHardwareAvailable && txDevice != nil {
            configureTxFrequency()
            writePhyAttribute(channel: "voltage0", attr: "hardwaregain", value: Int64(txGain))
        }
    }

    func disableTx() {
        txEnabled = false
        // Disable TX DDS
        if isHardwareAvailable && txDevice != nil {
            setDDSEnabled(false)
        }
    }

    func transmitTone(frequency: Double, amplitude: Double) {
        guard txEnabled, isHardwareAvailable else { return }
        setDDSTone(frequency: frequency, scale: amplitude)
    }

    private func setDDSEnabled(_ enabled: Bool) {
        guard let tx = txDevice else { return }

        typealias FindChannelFunc = @convention(c) (UnsafeMutableRawPointer, UnsafePointer<CChar>, Bool) -> UnsafeMutableRawPointer?
        typealias WriteAttrFunc = @convention(c) (UnsafeMutableRawPointer, UnsafePointer<CChar>, Int64) -> Int

        guard let libHandle = loadLibiio() else { return }
        defer { dlclose(libHandle) }

        guard let findSym = dlsym(libHandle, "iio_device_find_channel"),
              let writeSym = dlsym(libHandle, "iio_channel_attr_write_longlong") else { return }

        let findFunc = unsafeBitCast(findSym, to: FindChannelFunc.self)
        let writeFunc = unsafeBitCast(writeSym, to: WriteAttrFunc.self)

        // Enable/disable DDS channels
        for dds in ["altvoltage0", "altvoltage1", "altvoltage2", "altvoltage3"] {
            if let ch = dds.withCString({ findFunc(tx, $0, true) }) {
                _ = "raw".withCString { writeFunc(ch, $0, enabled ? 1 : 0) }
            }
        }
    }

    private func setDDSTone(frequency: Double, scale: Double) {
        guard let tx = txDevice else { return }

        typealias FindChannelFunc = @convention(c) (UnsafeMutableRawPointer, UnsafePointer<CChar>, Bool) -> UnsafeMutableRawPointer?
        typealias WriteAttrFunc = @convention(c) (UnsafeMutableRawPointer, UnsafePointer<CChar>, Int64) -> Int
        typealias WriteAttrDoubleFunc = @convention(c) (UnsafeMutableRawPointer, UnsafePointer<CChar>, Double) -> Int

        guard let libHandle = loadLibiio() else { return }
        defer { dlclose(libHandle) }

        guard let findSym = dlsym(libHandle, "iio_device_find_channel"),
              let writeSym = dlsym(libHandle, "iio_channel_attr_write_longlong"),
              let writeDoubleSym = dlsym(libHandle, "iio_channel_attr_write_double") else { return }

        let findFunc = unsafeBitCast(findSym, to: FindChannelFunc.self)
        let writeFunc = unsafeBitCast(writeSym, to: WriteAttrFunc.self)
        let writeDoubleFunc = unsafeBitCast(writeDoubleSym, to: WriteAttrDoubleFunc.self)

        // Configure DDS for I channel (altvoltage0 and altvoltage2)
        for dds in ["altvoltage0", "altvoltage2"] {
            if let ch = dds.withCString({ findFunc(tx, $0, true) }) {
                _ = "frequency".withCString { writeFunc(ch, $0, Int64(frequency)) }
                _ = "scale".withCString { writeDoubleFunc(ch, $0, scale) }
                _ = "raw".withCString { writeFunc(ch, $0, 1) }
            }
        }

        // Configure DDS for Q channel (altvoltage1 and altvoltage3) - 90 degree phase
        for dds in ["altvoltage1", "altvoltage3"] {
            if let ch = dds.withCString({ findFunc(tx, $0, true) }) {
                _ = "frequency".withCString { writeFunc(ch, $0, Int64(frequency)) }
                _ = "scale".withCString { writeDoubleFunc(ch, $0, scale) }
                _ = "phase".withCString { writeFunc(ch, $0, 90000) }  // milliddegrees
                _ = "raw".withCString { writeFunc(ch, $0, 1) }
            }
        }
    }

    func transmitIQ(samples: [Float]) {
        guard txEnabled, isHardwareAvailable else { return }
        // Would write to TX buffer in full implementation
    }

    // MARK: - FFT Processing

    private func setupFFT() {
        fftSetup = vDSP_DFT_zop_CreateSetup(nil, vDSP_Length(fftSize), .FORWARD)
    }

    private func computeSpectrum(_ samples: inout [Float]) -> [Float] {
        guard let fftSetup = fftSetup, samples.count >= fftSize * 2 else { return [] }

        var realPart = [Float](repeating: 0, count: fftSize)
        var imagPart = [Float](repeating: 0, count: fftSize)

        for i in 0..<fftSize {
            realPart[i] = samples[i * 2]
            imagPart[i] = samples[i * 2 + 1]
        }

        // Apply Blackman-Harris window
        var window = [Float](repeating: 0, count: fftSize)
        vDSP_blkman_window(&window, vDSP_Length(fftSize), 0)
        vDSP_vmul(realPart, 1, window, 1, &realPart, 1, vDSP_Length(fftSize))
        vDSP_vmul(imagPart, 1, window, 1, &imagPart, 1, vDSP_Length(fftSize))

        // FFT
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

        // Magnitude in dB
        var magnitudes = [Float](repeating: 0, count: fftSize)
        var splitComplex = DSPSplitComplex(realp: &outputReal, imagp: &outputImag)
        vDSP_zvabs(&splitComplex, 1, &magnitudes, 1, vDSP_Length(fftSize))

        var one: Float = 1.0
        vDSP_vdbcon(magnitudes, 1, &one, &magnitudes, 1, vDSP_Length(fftSize), 0)

        // Clamp to reasonable range
        var minDB: Float = -100
        var maxDB: Float = 0
        vDSP_vclip(magnitudes, 1, &minDB, &maxDB, &magnitudes, 1, vDSP_Length(fftSize))

        // FFT shift
        let halfSize = fftSize / 2
        var shifted = [Float](repeating: 0, count: fftSize)
        for i in 0..<halfSize {
            shifted[i] = magnitudes[halfSize + i]
            shifted[halfSize + i] = magnitudes[i]
        }

        return shifted
    }

    // MARK: - Sample Access

    func getRawSamples(count: Int) -> [Float]? {
        guard isRunning else { return nil }

        bufferLock.lock()
        defer { bufferLock.unlock() }

        let available = (writeIndex - readIndex + bufferSize) % bufferSize
        guard available >= count else { return nil }

        var samples = [Float](repeating: 0, count: count)
        for i in 0..<count {
            samples[i] = ringBuffer[(readIndex + i) % bufferSize]
        }
        readIndex = (readIndex + count) % bufferSize

        return samples
    }

    // MARK: - Helpers

    private func loadLibiio() -> UnsafeMutableRawPointer? {
        return dlopen("libiio.dylib", RTLD_NOW) ??
               dlopen("/opt/homebrew/lib/libiio.dylib", RTLD_NOW) ??
               dlopen("/usr/local/lib/libiio.dylib", RTLD_NOW)
    }
}
