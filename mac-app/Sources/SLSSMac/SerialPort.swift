import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Minimal POSIX serial port wrapper — no external deps (no ORSSerial/pyserial
/// equivalent needed). Opens /dev/cu.usbserial-* at 9600 8N1, matching the
/// Windows-side capture (see archive/porting-segway-battery-app.md).
final class SerialPort {
    private var fd: Int32 = -1

    enum SerialError: Error {
        case openFailed(String)
        case configFailed
    }

    /// Finds the first FTDI-style /dev/cu.usbserial-* device.
    static func autoDetectPort() -> String? {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(atPath: "/dev") else { return nil }
        let candidates = entries.filter { $0.hasPrefix("cu.usbserial") || $0.hasPrefix("cu.usbmodem") }
        guard let first = candidates.sorted().first else { return nil }
        return "/dev/" + first
    }

    func open(path: String, baud: speed_t = speed_t(B9600)) throws {
        fd = Darwin.open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard fd >= 0 else {
            throw SerialError.openFailed(String(cString: strerror(errno)))
        }

        var tty = termios()
        if tcgetattr(fd, &tty) != 0 {
            throw SerialError.configFailed
        }

        cfmakeraw(&tty)
        cfsetispeed(&tty, baud)
        cfsetospeed(&tty, baud)

        tty.c_cflag |= tcflag_t(CS8 | CLOCAL | CREAD)
        tty.c_cflag &= ~tcflag_t(PARENB | CSTOPB | CSIZE)
        tty.c_cflag |= tcflag_t(CS8)
        tty.c_iflag &= ~tcflag_t(IXON | IXOFF | IXANY)
        tty.c_lflag &= ~tcflag_t(ICANON | ECHO | ECHOE | ISIG)
        tty.c_oflag &= ~tcflag_t(OPOST)

        // Non-blocking reads with our own timeout loop (see readLine below).
        tty.c_cc.16 = 0 // VMIN
        tty.c_cc.17 = 0 // VTIME

        if tcsetattr(fd, TCSANOW, &tty) != 0 {
            throw SerialError.configFailed
        }

        // Clear O_NONBLOCK now that the port is configured — we do our own
        // timeout-based polling in readLine.
        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags & ~O_NONBLOCK)
    }

    func write(_ command: String) {
        let bytes = Array((command + "\r").utf8)
        bytes.withUnsafeBufferPointer { buf in
            _ = Darwin.write(fd, buf.baseAddress, buf.count)
        }
    }

    /// Reads until '\r' or timeout, mirroring the Python prototype's read_line().
    func readLine(timeout: TimeInterval = 2.0) -> String? {
        guard fd >= 0 else { return nil }
        var buffer = [UInt8]()
        let deadline = Date().addingTimeInterval(timeout)
        var pollBuf = [UInt8](repeating: 0, count: 256)

        while Date() < deadline {
            let n = pollBuf.withUnsafeMutableBytes { ptr -> Int in
                Darwin.read(fd, ptr.baseAddress, 256)
            }
            if n > 0 {
                buffer.append(contentsOf: pollBuf[0..<n])
                if buffer.contains(13) { // '\r'
                    return String(decoding: buffer, as: UTF8.self)
                }
            } else {
                usleep(20_000) // 20ms poll interval, avoid busy-spin
            }
        }
        return buffer.isEmpty ? nil : String(decoding: buffer, as: UTF8.self)
    }

    func close() {
        if fd >= 0 {
            Darwin.close(fd)
            fd = -1
        }
    }

    deinit { close() }
}
