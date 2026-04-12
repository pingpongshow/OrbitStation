import Foundation
import Network

class CATController: ObservableObject {
    @Published var isConnected = false
    @Published var currentFrequency: Double = 0
    @Published var currentMode: RadioMode = .fm
    @Published var dopplerEnabled = true
    @Published var correctUplink = true
    @Published var correctDownlink = true
    @Published var errorMessage: String?

    // CI-V Configuration (configurable for different Icom radios)
    @Published var civAddress: UInt8 = 0x00  // Configurable radio CI-V address
    @Published var civControllerAddress: UInt8 = 0xE0  // Controller address (usually 0xE0)

    private var connection: NWConnection?
    private var serialPort: Int32 = -1
    private var currentProtocol: CATProtocol = .hamlib

    // Common CI-V addresses for Icom radios
    static let commonCIVAddresses: [(name: String, address: UInt8)] = [
        ("IC-705", 0xA4),
        ("IC-7300", 0x94),
        ("IC-7610", 0x98),
        ("IC-7851", 0x8E),
        ("IC-9700", 0xA2),
        ("IC-R8600", 0x96),
        ("IC-R30", 0x9C),
        ("IC-910H", 0x60),
        ("IC-821H", 0x4C),
        ("IC-2820H", 0x4E),
        ("IC-820H", 0x42),
        ("IC-275", 0x10),
        ("IC-475", 0x14),
        ("Auto Detect", 0x00)
    ]

    var formattedFrequency: String {
        if currentFrequency == 0 {
            return "----.------"
        }
        return String(format: "%.6f", currentFrequency / 1_000_000)
    }

    // MARK: - Connection Methods

    func connect(host: String, port: Int) {
        currentProtocol = .hamlib
        errorMessage = nil

        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(integerLiteral: UInt16(port)))
        connection = NWConnection(to: endpoint, using: .tcp)

        connection?.stateUpdateHandler = { [weak self] state in
            DispatchQueue.main.async {
                switch state {
                case .ready:
                    self?.isConnected = true
                    self?.getFrequency()
                    self?.getMode()
                case .failed(let error):
                    self?.isConnected = false
                    self?.errorMessage = "Connection failed: \(error.localizedDescription)"
                case .cancelled:
                    self?.isConnected = false
                default:
                    break
                }
            }
        }

        connection?.start(queue: .global())
    }

    func connect(serialPort path: String, baudRate: Int, protocol catProtocol: CATProtocol) {
        currentProtocol = catProtocol
        errorMessage = nil

        serialPort = open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)

        if serialPort == -1 {
            errorMessage = "Failed to open serial port: \(path)"
            return
        }

        // Configure serial port
        var options = termios()
        tcgetattr(serialPort, &options)

        let speed: speed_t
        switch baudRate {
        case 4800: speed = speed_t(B4800)
        case 9600: speed = speed_t(B9600)
        case 19200: speed = speed_t(B19200)
        case 38400: speed = speed_t(B38400)
        case 57600: speed = speed_t(B57600)
        case 115200: speed = speed_t(B115200)
        default: speed = speed_t(B9600)
        }

        cfsetispeed(&options, speed)
        cfsetospeed(&options, speed)

        // 8N1 configuration
        options.c_cflag |= UInt(CS8 | CLOCAL | CREAD)
        options.c_cflag &= ~UInt(PARENB | CSTOPB | CSIZE)
        options.c_cflag |= UInt(CS8)
        options.c_iflag &= ~UInt(ICRNL | IXON | IXOFF | IXANY)
        options.c_oflag &= ~UInt(OPOST)
        options.c_lflag &= ~UInt(ICANON | ECHO | ECHOE | ISIG)

        tcsetattr(serialPort, TCSANOW, &options)
        tcflush(serialPort, TCIOFLUSH)

        isConnected = true

        // For CI-V, try to auto-detect address if set to 0x00
        if catProtocol == .civ && civAddress == 0x00 {
            autoDetectCIVAddress()
        }
    }

    func disconnect() {
        connection?.cancel()
        connection = nil

        if serialPort != -1 {
            close(serialPort)
            serialPort = -1
        }

        isConnected = false
        errorMessage = nil
    }

    // MARK: - CI-V Configuration

    func setCIVAddress(_ address: UInt8) {
        civAddress = address
    }

    func setCIVControllerAddress(_ address: UInt8) {
        civControllerAddress = address
    }

    private func autoDetectCIVAddress() {
        // Send a transceive ID request to find the radio
        // CI-V uses 0x00 as broadcast address
        let command: [UInt8] = [0xFE, 0xFE, 0x00, civControllerAddress, 0x19, 0x00, 0xFD]

        guard serialPort != -1 else { return }

        command.withUnsafeBytes { ptr in
            _ = write(serialPort, ptr.baseAddress, command.count)
        }

        // Wait for response
        usleep(100000) // 100ms

        var buffer = [UInt8](repeating: 0, count: 256)
        let bytesRead = read(serialPort, &buffer, buffer.count)

        if bytesRead > 6 {
            // Parse CI-V response to extract radio address
            // Response format: FE FE [ctrl_addr] [radio_addr] ... FD
            for i in 0..<(bytesRead - 3) {
                if buffer[i] == 0xFE && buffer[i+1] == 0xFE {
                    let radioAddr = buffer[i+3]
                    if radioAddr != civControllerAddress && radioAddr != 0x00 {
                        DispatchQueue.main.async {
                            self.civAddress = radioAddr
                            print("Auto-detected CI-V address: 0x\(String(format: "%02X", radioAddr))")
                        }
                        return
                    }
                }
            }
        }
    }

    // MARK: - Frequency Control

    func setFrequency(_ frequency: Double) {
        guard isConnected else { return }

        switch currentProtocol {
        case .hamlib:
            sendCommand("F \(Int(frequency))\n")

        case .civ:
            sendCIVCommand(formatCIVFrequencyCommand(frequency))

        case .yaesu:
            sendCommand(formatYaesuFrequencyCommand(frequency))

        case .kenwood:
            sendCommand("FA\(String(format: "%011d", Int(frequency)));")

        case .elecraft:
            sendCommand("FA\(String(format: "%011d", Int(frequency)));")
        }

        DispatchQueue.main.async {
            self.currentFrequency = frequency
        }
    }

    func setMode(_ mode: RadioMode) {
        guard isConnected else { return }

        switch currentProtocol {
        case .hamlib:
            let modeStr: String
            switch mode {
            case .am: modeStr = "AM"
            case .fm: modeStr = "FM"
            case .usb: modeStr = "USB"
            case .lsb: modeStr = "LSB"
            case .cw: modeStr = "CW"
            case .fmn: modeStr = "FMN"
            case .data: modeStr = "PKTFM"
            }
            sendCommand("M \(modeStr) 0\n")

        case .civ:
            let modeBytes = getCIVModeBytes(mode)
            sendCIVCommand(formatCIVModeCommand(modeBytes))

        case .yaesu:
            let modeNum = getYaesuModeNumber(mode)
            sendCommand("MD0\(modeNum);")

        case .kenwood, .elecraft:
            let modeNum: Int
            switch mode {
            case .lsb: modeNum = 1
            case .usb: modeNum = 2
            case .cw: modeNum = 3
            case .fm: modeNum = 4
            case .am: modeNum = 5
            case .fmn: modeNum = 4
            case .data: modeNum = 7
            }
            sendCommand("MD\(modeNum);")
        }

        DispatchQueue.main.async {
            self.currentMode = mode
        }
    }

    func getFrequency() {
        guard isConnected else { return }

        switch currentProtocol {
        case .hamlib:
            sendCommand("f\n") { [weak self] response in
                if let freq = Double(response.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    DispatchQueue.main.async {
                        self?.currentFrequency = freq
                    }
                }
            }

        case .civ:
            sendCIVCommand(formatCIVReadFrequencyCommand()) { [weak self] response in
                if let freq = self?.parseCIVFrequencyResponse(response) {
                    DispatchQueue.main.async {
                        self?.currentFrequency = freq
                    }
                }
            }

        case .yaesu:
            sendCommand("FA;") { [weak self] response in
                if let range = response.range(of: "FA"),
                   let freq = Double(response[range.upperBound...].prefix(9)) {
                    DispatchQueue.main.async {
                        self?.currentFrequency = freq * 10  // Yaesu returns in 10Hz steps
                    }
                }
            }

        case .kenwood, .elecraft:
            sendCommand("FA;") { [weak self] response in
                if let range = response.range(of: "FA"),
                   let freq = Double(response[range.upperBound...].prefix(11)) {
                    DispatchQueue.main.async {
                        self?.currentFrequency = freq
                    }
                }
            }
        }
    }

    func getMode() {
        guard isConnected else { return }

        switch currentProtocol {
        case .hamlib:
            sendCommand("m\n") { [weak self] response in
                let modeStr = response.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                let mode: RadioMode
                switch modeStr {
                case "AM": mode = .am
                case "FM": mode = .fm
                case "USB": mode = .usb
                case "LSB": mode = .lsb
                case "CW": mode = .cw
                case "FMN": mode = .fmn
                default: mode = .fm
                }
                DispatchQueue.main.async {
                    self?.currentMode = mode
                }
            }

        case .civ:
            sendCIVCommand(formatCIVReadModeCommand()) { [weak self] response in
                if let mode = self?.parseCIVModeResponse(response) {
                    DispatchQueue.main.async {
                        self?.currentMode = mode
                    }
                }
            }

        case .yaesu:
            sendCommand("MD0;") { [weak self] response in
                if let modeChar = response.dropFirst(3).first,
                   let mode = self?.parseYaesuMode(String(modeChar)) {
                    DispatchQueue.main.async {
                        self?.currentMode = mode
                    }
                }
            }

        case .kenwood, .elecraft:
            sendCommand("MD;") { [weak self] response in
                if let modeNum = response.dropFirst(2).first,
                   let mode = self?.parseKenwoodMode(String(modeNum)) {
                    DispatchQueue.main.async {
                        self?.currentMode = mode
                    }
                }
            }
        }
    }

    // MARK: - Command Sending

    private func sendCommand(_ command: String, completion: ((String) -> Void)? = nil) {
        if let connection = connection {
            let data = command.data(using: .utf8)!
            connection.send(content: data, completion: .contentProcessed { error in
                if error != nil { return }

                if completion != nil {
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 1024) { data, _, _, _ in
                        if let data = data, let response = String(data: data, encoding: .utf8) {
                            completion?(response)
                        }
                    }
                }
            })
        } else if serialPort != -1 {
            let data = command.data(using: .utf8)!
            data.withUnsafeBytes { ptr in
                _ = write(serialPort, ptr.baseAddress, data.count)
            }

            if completion != nil {
                usleep(50000) // 50ms delay for response
                var buffer = [UInt8](repeating: 0, count: 256)
                let bytesRead = read(serialPort, &buffer, buffer.count)
                if bytesRead > 0 {
                    let response = String(bytes: buffer.prefix(bytesRead), encoding: .utf8) ?? ""
                    completion?(response)
                }
            }
        }
    }

    private func sendCIVCommand(_ command: [UInt8], completion: (([UInt8]) -> Void)? = nil) {
        guard serialPort != -1 else { return }

        command.withUnsafeBytes { ptr in
            _ = write(serialPort, ptr.baseAddress, command.count)
        }

        if completion != nil {
            usleep(50000) // 50ms delay for response
            var buffer = [UInt8](repeating: 0, count: 256)
            let bytesRead = read(serialPort, &buffer, buffer.count)
            if bytesRead > 0 {
                completion?(Array(buffer.prefix(bytesRead)))
            }
        }
    }

    // MARK: - CI-V Protocol Formatting

    private func formatCIVFrequencyCommand(_ frequency: Double) -> [UInt8] {
        var bytes = [UInt8]()

        // Preamble
        bytes.append(0xFE)
        bytes.append(0xFE)
        bytes.append(civAddress)  // Now using configurable address
        bytes.append(civControllerAddress)
        bytes.append(0x05)  // Set frequency command

        // Frequency in BCD format (5 bytes, least significant first)
        let freq = Int(frequency)
        var f = freq
        for _ in 0..<5 {
            let byte = UInt8((f % 10) | ((f / 10 % 10) << 4))
            bytes.append(byte)
            f /= 100
        }

        bytes.append(0xFD)  // End of message

        return bytes
    }

    private func formatCIVReadFrequencyCommand() -> [UInt8] {
        return [0xFE, 0xFE, civAddress, civControllerAddress, 0x03, 0xFD]
    }

    private func formatCIVModeCommand(_ modeData: [UInt8]) -> [UInt8] {
        var bytes: [UInt8] = [0xFE, 0xFE, civAddress, civControllerAddress, 0x06]
        bytes.append(contentsOf: modeData)
        bytes.append(0xFD)
        return bytes
    }

    private func formatCIVReadModeCommand() -> [UInt8] {
        return [0xFE, 0xFE, civAddress, civControllerAddress, 0x04, 0xFD]
    }

    private func parseCIVFrequencyResponse(_ data: [UInt8]) -> Double? {
        // Find the frequency data in the response
        // Format: FE FE [ctrl] [radio] 03 [freq_bytes] FD (for read response)
        // or: FE FE [ctrl] [radio] 00/05 [freq_bytes] FD (for echo/set)

        guard data.count >= 11 else { return nil }

        var startIndex = 0
        for i in 0..<(data.count - 6) {
            if data[i] == 0xFE && data[i+1] == 0xFE {
                if data[i+4] == 0x03 || data[i+4] == 0x00 || data[i+4] == 0x05 {
                    startIndex = i + 5
                    break
                }
            }
        }

        guard startIndex + 5 <= data.count else { return nil }

        // Parse BCD frequency (5 bytes, LSB first)
        var frequency: Double = 0
        var multiplier: Double = 1

        for i in 0..<5 {
            let byte = data[startIndex + i]
            let lowNibble = Double(byte & 0x0F)
            let highNibble = Double((byte >> 4) & 0x0F)

            frequency += lowNibble * multiplier
            multiplier *= 10
            frequency += highNibble * multiplier
            multiplier *= 10
        }

        return frequency
    }

    private func parseCIVModeResponse(_ data: [UInt8]) -> RadioMode? {
        guard data.count >= 8 else { return nil }

        // Find mode byte in response
        for i in 0..<(data.count - 3) {
            if data[i] == 0xFE && data[i+1] == 0xFE {
                if data[i+4] == 0x04 || data[i+4] == 0x00 || data[i+4] == 0x06 {
                    let modeByte = data[i+5]
                    switch modeByte {
                    case 0x00: return .lsb
                    case 0x01: return .usb
                    case 0x02: return .am
                    case 0x03: return .cw
                    case 0x05: return .fm
                    case 0x06: return .fmn
                    case 0x04, 0x08: return .data
                    default: return .fm
                    }
                }
            }
        }
        return nil
    }

    private func getCIVModeBytes(_ mode: RadioMode) -> [UInt8] {
        switch mode {
        case .lsb: return [0x00, 0x01]  // LSB, filter 1
        case .usb: return [0x01, 0x01]
        case .am: return [0x02, 0x01]
        case .cw: return [0x03, 0x01]
        case .fm: return [0x05, 0x01]
        case .fmn: return [0x06, 0x01]
        case .data: return [0x04, 0x01]
        }
    }

    // MARK: - Yaesu Protocol

    private func formatYaesuFrequencyCommand(_ frequency: Double) -> String {
        // Yaesu CAT command format - frequency in 10Hz steps
        let freqTenHz = Int(frequency / 10)
        return String(format: "FA%09d;", freqTenHz)
    }

    private func getYaesuModeNumber(_ mode: RadioMode) -> Int {
        switch mode {
        case .lsb: return 1
        case .usb: return 2
        case .cw: return 3
        case .fm: return 4
        case .am: return 5
        case .fmn: return 4  // Same as FM
        case .data: return 6  // Data mode
        }
    }

    private func parseYaesuMode(_ modeStr: String) -> RadioMode {
        switch modeStr {
        case "1": return .lsb
        case "2": return .usb
        case "3": return .cw
        case "4": return .fm
        case "5": return .am
        case "6": return .data
        default: return .fm
        }
    }

    // MARK: - Kenwood Protocol

    private func parseKenwoodMode(_ modeStr: String) -> RadioMode {
        switch modeStr {
        case "1": return .lsb
        case "2": return .usb
        case "3": return .cw
        case "4": return .fm
        case "5": return .am
        case "7": return .data
        default: return .fm
        }
    }
}

enum CATProtocol: String, CaseIterable, Identifiable {
    case hamlib = "Hamlib (rigctld)"
    case civ = "CI-V (Icom)"
    case yaesu = "Yaesu CAT"
    case kenwood = "Kenwood"
    case elecraft = "Elecraft"

    var id: String { rawValue }

    var requiresSerialPort: Bool {
        switch self {
        case .hamlib: return false
        case .civ, .yaesu, .kenwood, .elecraft: return true
        }
    }
}
