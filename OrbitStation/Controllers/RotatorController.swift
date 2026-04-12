import Foundation
import Network

class RotatorController: ObservableObject {
    @Published var isConnected = false
    @Published var isMoving = false
    @Published var currentAzimuth: Double = 0
    @Published var currentElevation: Double = 0
    @Published var targetAzimuth: Double = 0
    @Published var targetElevation: Double = 0

    private var connection: NWConnection?
    private var serialPort: Int32 = -1
    private var currentProtocol: RotatorProtocol = .rotctld
    private var trackingTimer: Timer?
    private var isTracking = false

    private var satellite: Satellite?
    private var groundStation: GroundStation?
    private var propagator: SGP4Propagator?

    func connect(host: String, port: Int) {
        currentProtocol = .rotctld

        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(integerLiteral: UInt16(port)))
        connection = NWConnection(to: endpoint, using: .tcp)

        connection?.stateUpdateHandler = { [weak self] state in
            DispatchQueue.main.async {
                switch state {
                case .ready:
                    self?.isConnected = true
                    self?.getPosition()
                case .failed, .cancelled:
                    self?.isConnected = false
                default:
                    break
                }
            }
        }

        connection?.start(queue: .global())
    }

    func connect(serialPort path: String, baudRate: Int, protocol rotProtocol: RotatorProtocol) {
        currentProtocol = rotProtocol

        serialPort = open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)

        if serialPort == -1 {
            return
        }

        var options = termios()
        tcgetattr(serialPort, &options)

        let speed: speed_t
        switch baudRate {
        case 4800: speed = speed_t(B4800)
        case 9600: speed = speed_t(B9600)
        case 19200: speed = speed_t(B19200)
        default: speed = speed_t(B9600)
        }

        cfsetispeed(&options, speed)
        cfsetospeed(&options, speed)

        options.c_cflag |= UInt(CS8 | CLOCAL | CREAD)
        options.c_iflag &= ~UInt(ICRNL | IXON)
        options.c_oflag &= ~UInt(OPOST)
        options.c_lflag &= ~UInt(ICANON | ECHO | ECHOE | ISIG)

        tcsetattr(serialPort, TCSANOW, &options)

        isConnected = true
    }

    func disconnect() {
        stopTracking()

        connection?.cancel()
        connection = nil

        if serialPort != -1 {
            close(serialPort)
            serialPort = -1
        }

        isConnected = false
    }

    func setPosition(azimuth: Double, elevation: Double) {
        guard isConnected else { return }

        targetAzimuth = azimuth
        targetElevation = elevation
        isMoving = true

        let command: String

        switch currentProtocol {
        case .rotctld:
            command = "P \(String(format: "%.1f", azimuth)) \(String(format: "%.1f", elevation))\n"
        case .gs232:
            // Yaesu GS-232 format: W<az><el>
            command = String(format: "W%03d %03d\r", Int(azimuth), Int(elevation))
        case .gs232b:
            // GS-232B format
            command = String(format: "W%03d %02d\r", Int(azimuth), Int(elevation))
        case .easycomm:
            // EasyComm II format
            command = String(format: "AZ%.1f EL%.1f\n", azimuth, elevation)
        case .spid:
            // SPID protocol (ROT2Prog)
            let azCmd = Int(azimuth * 10) + 3600
            let elCmd = Int(elevation * 10) + 3600
            command = String(format: "W%04d%04d", azCmd, elCmd)
        }

        sendCommand(command)

        // Poll for movement completion
        startPositionPolling()
    }

    func stop() {
        guard isConnected else { return }

        let command: String

        switch currentProtocol {
        case .rotctld:
            command = "S\n"
        case .gs232, .gs232b:
            command = "S\r"
        case .easycomm:
            command = "SA SE\n"
        case .spid:
            command = "S"
        }

        sendCommand(command)
        isMoving = false
        stopPositionPolling()
    }

    func park() {
        let parkAz = UserDefaults.standard.double(forKey: "parkAzimuth")
        let parkEl = UserDefaults.standard.double(forKey: "parkElevation")
        setPosition(azimuth: parkAz, elevation: parkEl)
    }

    func getPosition() {
        guard isConnected else { return }

        switch currentProtocol {
        case .rotctld:
            sendCommand("p\n") { [weak self] response in
                self?.parseRotctldPosition(response)
            }
        case .gs232, .gs232b:
            sendCommand("C2\r") { [weak self] response in
                self?.parseGS232Position(response)
            }
        case .easycomm:
            sendCommand("AZ EL\n") { [weak self] response in
                self?.parseEasycommPosition(response)
            }
        case .spid:
            sendCommand("C2") { [weak self] response in
                self?.parseSpidPosition(response)
            }
        }
    }

    // MARK: - Tracking

    func startTracking() {
        isTracking = true
        trackingTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.updateTracking()
        }
    }

    func stopTracking() {
        isTracking = false
        trackingTimer?.invalidate()
        trackingTimer = nil
    }

    func setTrackingTarget(satellite: Satellite, groundStation: GroundStation) {
        self.satellite = satellite
        self.groundStation = groundStation

        if let tle = satellite.tle {
            self.propagator = SGP4Propagator(tle: tle)
        }
    }

    private func updateTracking() {
        guard isTracking,
              let propagator = propagator,
              let groundStation = groundStation else { return }

        if let position = propagator.getPosition(at: Date(), from: groundStation) {
            // Only track if satellite is above horizon
            if position.elevation > 0 {
                setPosition(azimuth: position.azimuth, elevation: position.elevation)
            }
        }
    }

    // MARK: - Private

    private var positionPollTimer: Timer?

    private func startPositionPolling() {
        positionPollTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            self?.getPosition()

            // Check if we've reached target
            if let self = self {
                let azDiff = abs(self.currentAzimuth - self.targetAzimuth)
                let elDiff = abs(self.currentElevation - self.targetElevation)

                if azDiff < 2 && elDiff < 2 {
                    self.isMoving = false
                    self.stopPositionPolling()
                }
            }
        }
    }

    private func stopPositionPolling() {
        positionPollTimer?.invalidate()
        positionPollTimer = nil
    }

    private func sendCommand(_ command: String, completion: ((String) -> Void)? = nil) {
        if let connection = connection {
            let data = command.data(using: .utf8)!
            connection.send(content: data, completion: .contentProcessed { error in
                if error != nil { return }

                if completion != nil {
                    connection.receive(minimumIncompleteLength: 1, maximumLength: 256) { data, _, _, _ in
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
                usleep(100000) // Wait 100ms for response
                var buffer = [UInt8](repeating: 0, count: 64)
                let bytesRead = read(serialPort, &buffer, buffer.count)
                if bytesRead > 0 {
                    let response = String(bytes: buffer.prefix(bytesRead), encoding: .utf8) ?? ""
                    completion?(response)
                }
            }
        }
    }

    private func parseRotctldPosition(_ response: String) {
        let lines = response.components(separatedBy: .newlines)
        if lines.count >= 2,
           let az = Double(lines[0].trimmingCharacters(in: .whitespaces)),
           let el = Double(lines[1].trimmingCharacters(in: .whitespaces)) {
            DispatchQueue.main.async {
                self.currentAzimuth = az
                self.currentElevation = el
            }
        }
    }

    private func parseGS232Position(_ response: String) {
        // Format: +0nnn +0nnn (azimuth, elevation)
        let pattern = #"\+0(\d{3})\s+\+0(\d{2,3})"#
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: response, range: NSRange(response.startIndex..., in: response)) {
            if let azRange = Range(match.range(at: 1), in: response),
               let elRange = Range(match.range(at: 2), in: response),
               let az = Double(response[azRange]),
               let el = Double(response[elRange]) {
                DispatchQueue.main.async {
                    self.currentAzimuth = az
                    self.currentElevation = el
                }
            }
        }
    }

    private func parseEasycommPosition(_ response: String) {
        // Format: AZnnn.n ELnnn.n
        let pattern = #"AZ([\d.]+)\s+EL([\d.]+)"#
        if let regex = try? NSRegularExpression(pattern: pattern),
           let match = regex.firstMatch(in: response, range: NSRange(response.startIndex..., in: response)) {
            if let azRange = Range(match.range(at: 1), in: response),
               let elRange = Range(match.range(at: 2), in: response),
               let az = Double(response[azRange]),
               let el = Double(response[elRange]) {
                DispatchQueue.main.async {
                    self.currentAzimuth = az
                    self.currentElevation = el
                }
            }
        }
    }

    private func parseSpidPosition(_ response: String) {
        // SPID returns 4 bytes for each of azimuth and elevation
        // Value = (byte value - 360) / 10
        guard response.count >= 8 else { return }

        let bytes = Array(response.utf8)
        if bytes.count >= 8 {
            let azValue = (Int(bytes[0]) << 8 | Int(bytes[1])) - 3600
            let elValue = (Int(bytes[4]) << 8 | Int(bytes[5])) - 3600

            DispatchQueue.main.async {
                self.currentAzimuth = Double(azValue) / 10
                self.currentElevation = Double(elValue) / 10
            }
        }
    }
}

enum RotatorProtocol: String, CaseIterable, Identifiable {
    case rotctld = "rotctld"
    case gs232 = "Yaesu GS-232"
    case gs232b = "Yaesu GS-232B"
    case easycomm = "EasyComm II"
    case spid = "SPID (ROT2Prog)"

    var id: String { rawValue }
}
