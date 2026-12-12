import Foundation
import Darwin

enum SerialError: LocalizedError {
    case open(String)
    case busy
    case configure(String)

    var errorDescription: String? {
        switch self {
        case .open(let msg): return "Couldn't open port: \(msg)"
        case .busy: return "The port is in use by another app (a slicer, Pronterface, OctoPrint or a second copy of Junction). Close it there and connect again."
        case .configure(let msg): return "Couldn't configure port: \(msg)"
        }
    }
}

/// Minimal POSIX serial port (8N1, raw mode, no flow control) with line-based reads.
/// All I/O happens on a private queue; callbacks fire on that queue.
final class SerialPort {
    let path: String
    var onLine: ((String) -> Void)?
    var onClose: ((String) -> Void)?

    private var fd: Int32 = -1
    private var source: DispatchSourceRead?
    private let queue = DispatchQueue(label: "junction.serial")
    private var buffer = Data()

    /// `_IO('t', 13)` from <sys/ttycom.h>; Swift can't import the macro.
    static let TIOCEXCL: UInt = 0x2000_740D

    init(path: String) {
        self.path = path
    }

    /// USB-serial devices that look like a 3D printer (CH340 on the Ender 3 V2 shows up as cu.usbserial-*).
    static func availablePorts() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: "/dev")) ?? []
        let prefixes = ["cu.usbserial", "cu.wchusbserial", "cu.usbmodem", "cu.SLAB"]
        return names
            .filter { name in prefixes.contains { name.hasPrefix($0) } }
            .sorted()
            .map { "/dev/" + $0 }
    }

    func open(baud: Int32 = Int32(B115200)) throws {
        let handle = Darwin.open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard handle >= 0 else {
            if errno == EBUSY { throw SerialError.busy }
            throw SerialError.open(String(cString: strerror(errno)))
        }
        // Claim the port for Junction alone (TIOCEXCL), so a second app gets "port busy"
        // instead of silently sharing, and splitting, the printer's replies. Released on close.
        _ = ioctl(handle, SerialPort.TIOCEXCL)

        var t = termios()
        guard tcgetattr(handle, &t) == 0 else {
            let msg = String(cString: strerror(errno))
            Darwin.close(handle)
            throw SerialError.configure(msg)
        }
        cfmakeraw(&t)
        cfsetispeed(&t, speed_t(baud))
        cfsetospeed(&t, speed_t(baud))
        t.c_cflag |= tcflag_t(CLOCAL | CREAD)
        t.c_cflag &= ~tcflag_t(CCTS_OFLOW | CRTS_IFLOW)
        // Don't drop DTR/RTS when the port closes, including when Junction quits or crashes.
        // Some printer boards reset on that edge, which would kill an SD print.
        t.c_cflag &= ~tcflag_t(HUPCL)
        guard tcsetattr(handle, TCSANOW, &t) == 0 else {
            let msg = String(cString: strerror(errno))
            Darwin.close(handle)
            throw SerialError.configure(msg)
        }

        fd = handle
        let src = DispatchSource.makeReadSource(fileDescriptor: handle, queue: queue)
        src.setEventHandler { [weak self] in self?.readAvailable() }
        src.setCancelHandler { Darwin.close(handle) }
        source = src
        src.resume()
    }

    func send(_ line: String) {
        queue.async { [weak self] in
            guard let self, self.fd >= 0 else { return }
            let bytes = Array((line + "\n").utf8)
            _ = bytes.withUnsafeBufferPointer { Darwin.write(self.fd, $0.baseAddress, $0.count) }
        }
    }

    func close() {
        queue.async { [weak self] in self?.closeOnQueue() }
    }

    // MARK: - Private (serial queue)

    private func closeOnQueue() {
        source?.cancel()
        source = nil
        fd = -1
        buffer.removeAll()
    }

    private func readAvailable() {
        guard fd >= 0 else { return }
        var chunk = [UInt8](repeating: 0, count: 4096)
        let n = Darwin.read(fd, &chunk, chunk.count)
        if n > 0 {
            buffer.append(contentsOf: chunk[0..<n])
            while let nl = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer[buffer.startIndex..<nl]
                let line = String(decoding: lineData, as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                buffer.removeSubrange(buffer.startIndex...nl)
                if !line.isEmpty { onLine?(line) }
            }
        } else if n == 0 || (errno != EAGAIN && errno != EINTR) {
            let reason = n == 0 ? "Printer disconnected" : String(cString: strerror(errno))
            closeOnQueue()
            onClose?(reason)
        }
    }
}
