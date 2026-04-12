import Foundation
import IOKit
import IOKit.serial

class GPSManager: ObservableObject {
    @Published var isConnected = false
    @Published var currentLocation: GroundStation?
    @Published var availablePorts: [String] = []
    @Published var lastError: String?

    private var serialPort: Int32 = -1
    private var readThread: Thread?
    private var shouldContinueReading = false

    private var portPath: String?
    private var baudRate: Int = 9600

    init() {
        scanForGPSDevices()
    }

    deinit {
        disconnect()
    }

    func scanForGPSDevices() {
        availablePorts = []

        // Use IOKit to find serial ports
        var serialPortIterator: io_iterator_t = 0
        let matchingDict = IOServiceMatching(kIOSerialBSDServiceValue)

        let kernResult = IOServiceGetMatchingServices(kIOMainPortDefault, matchingDict, &serialPortIterator)

        if kernResult == KERN_SUCCESS {
            var serialService: io_object_t = IOIteratorNext(serialPortIterator)

            while serialService != 0 {
                if let bsdPath = IORegistryEntryCreateCFProperty(
                    serialService,
                    kIOCalloutDeviceKey as CFString,
                    kCFAllocatorDefault,
                    0
                )?.takeUnretainedValue() as? String {
                    // Filter for likely GPS devices
                    if bsdPath.contains("usbserial") ||
                        bsdPath.contains("cu.") ||
                        bsdPath.contains("GPS") {
                        availablePorts.append(bsdPath)
                    }
                }

                IOObjectRelease(serialService)
                serialService = IOIteratorNext(serialPortIterator)
            }

            IOObjectRelease(serialPortIterator)
        }
    }

    func connect(to port: String, baudRate: Int = 9600) {
        self.portPath = port
        self.baudRate = baudRate

        serialPort = open(port, O_RDWR | O_NOCTTY | O_NONBLOCK)

        if serialPort == -1 {
            lastError = "Failed to open port: \(port)"
            return
        }

        // Configure serial port
        var options = termios()
        tcgetattr(serialPort, &options)

        // Set baud rate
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

        // Configure for raw input
        options.c_cflag |= UInt(CS8 | CLOCAL | CREAD)
        options.c_iflag &= ~UInt(ICRNL | IXON)
        options.c_oflag &= ~UInt(OPOST)
        options.c_lflag &= ~UInt(ICANON | ECHO | ECHOE | ISIG)

        // Set timeouts
        options.c_cc.16 = 1  // VMIN
        options.c_cc.17 = 10 // VTIME (1 second timeout)

        tcsetattr(serialPort, TCSANOW, &options)

        isConnected = true
        shouldContinueReading = true

        // Start reading thread
        readThread = Thread { [weak self] in
            self?.readLoop()
        }
        readThread?.start()
    }

    func disconnect() {
        shouldContinueReading = false

        if serialPort != -1 {
            close(serialPort)
            serialPort = -1
        }

        isConnected = false
    }

    private func readLoop() {
        var buffer = [UInt8](repeating: 0, count: 256)
        var lineBuffer = ""

        while shouldContinueReading && serialPort != -1 {
            let bytesRead = read(serialPort, &buffer, buffer.count)

            if bytesRead > 0 {
                let data = Data(bytes: buffer, count: bytesRead)
                if let str = String(data: data, encoding: .ascii) {
                    lineBuffer += str

                    // Process complete lines
                    while let newlineIndex = lineBuffer.firstIndex(of: "\n") {
                        let line = String(lineBuffer[..<newlineIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
                        lineBuffer = String(lineBuffer[lineBuffer.index(after: newlineIndex)...])

                        processNMEASentence(line)
                    }
                }
            }

            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    private func processNMEASentence(_ sentence: String) {
        guard sentence.hasPrefix("$") else { return }

        // Validate checksum
        guard validateNMEAChecksum(sentence) else { return }

        let components = sentence.split(separator: ",").map(String.init)
        guard !components.isEmpty else { return }

        let sentenceType = components[0]

        switch sentenceType {
        case "$GPGGA", "$GNGGA":
            parseGGA(components)
        case "$GPRMC", "$GNRMC":
            parseRMC(components)
        default:
            break
        }
    }

    private func validateNMEAChecksum(_ sentence: String) -> Bool {
        guard let asteriskIndex = sentence.firstIndex(of: "*") else { return false }

        let data = String(sentence[sentence.index(after: sentence.startIndex)..<asteriskIndex])
        let checksumStr = String(sentence[sentence.index(after: asteriskIndex)...]).trimmingCharacters(in: .whitespacesAndNewlines)

        guard let providedChecksum = UInt8(checksumStr, radix: 16) else { return false }

        var calculatedChecksum: UInt8 = 0
        for char in data.utf8 {
            calculatedChecksum ^= char
        }

        return calculatedChecksum == providedChecksum
    }

    private func parseGGA(_ components: [String]) {
        // $GPGGA,time,lat,N/S,lon,E/W,quality,numSats,hdop,alt,M,geoid,M,dgpsAge,dgpsId*checksum
        guard components.count >= 10 else { return }

        guard let latitude = parseNMEACoordinate(components[2], direction: components[3]),
              let longitude = parseNMEACoordinate(components[4], direction: components[5]),
              let altitude = Double(components[9]) else { return }

        DispatchQueue.main.async { [weak self] in
            self?.currentLocation = GroundStation(
                name: "GPS Location",
                latitude: latitude,
                longitude: longitude,
                altitude: altitude
            )
        }
    }

    private func parseRMC(_ components: [String]) {
        // $GPRMC,time,status,lat,N/S,lon,E/W,speed,course,date,magVar,E/W*checksum
        guard components.count >= 7 else { return }
        guard components[2] == "A" else { return } // A = valid fix

        guard let latitude = parseNMEACoordinate(components[3], direction: components[4]),
              let longitude = parseNMEACoordinate(components[5], direction: components[6]) else { return }

        DispatchQueue.main.async { [weak self] in
            if self?.currentLocation == nil {
                self?.currentLocation = GroundStation(
                    name: "GPS Location",
                    latitude: latitude,
                    longitude: longitude,
                    altitude: 0
                )
            }
        }
    }

    private func parseNMEACoordinate(_ value: String, direction: String) -> Double? {
        guard !value.isEmpty else { return nil }

        // NMEA format: DDMM.MMMM or DDDMM.MMMM
        let dotIndex = value.firstIndex(of: ".") ?? value.endIndex
        let degreeDigits = value.distance(from: value.startIndex, to: dotIndex) > 4 ? 3 : 2

        guard let degrees = Double(String(value.prefix(degreeDigits))),
              let minutes = Double(String(value.dropFirst(degreeDigits))) else { return nil }

        var coordinate = degrees + minutes / 60.0

        if direction == "S" || direction == "W" {
            coordinate = -coordinate
        }

        return coordinate
    }
}
