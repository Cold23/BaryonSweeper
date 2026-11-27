import Darwin
import Foundation

/// A serial port opened raw at 19200 baud, 8 data bits, even parity, 2 stop bits, without flow
/// control: the settings of the PSP battery line.
public final class SerialPort {
    public enum EchoResult: Equatable {
        case ok
        case silent
        case garbled([UInt8])
    }

    public struct Disconnected: Error {}

    public let path: String
    private var fd: Int32

    public init(path: String) throws {
        self.path = path
        fd = Darwin.open(path, O_RDWR | O_NOCTTY | O_NONBLOCK)
        guard fd >= 0 else {
            let code = errno
            switch code {
            case EBUSY:
                throw SweeperError("\(path) is in use by another app. Quit pysweeper or any serial monitor and try again.")
            case ENOENT, ENXIO:
                throw SweeperError("\(path) is not connected any more.")
            default:
                throw SweeperError("Cannot open \(path): \(String(cString: strerror(code))).")
            }
        }
        do {
            try configure()
        } catch {
            Darwin.close(fd)
            fd = -1
            throw error
        }
    }

    deinit { close() }

    private func configure() throws {
        _ = ioctl(fd, TIOCEXCL)
        var options = termios()
        guard tcgetattr(fd, &options) == 0 else { throw posixError("read the settings of") }
        cfmakeraw(&options)
        options.c_cflag &= ~tcflag_t(CSIZE | PARODD | CRTSCTS)
        options.c_cflag |= tcflag_t(CS8 | PARENB | CSTOPB | CREAD | CLOCAL)
        options.c_iflag &= ~tcflag_t(IXON | IXOFF | IXANY | INPCK | ISTRIP)
        options.c_cc.16 = 0   // VMIN
        options.c_cc.17 = 0   // VTIME
        cfsetspeed(&options, speed_t(B19200))
        guard tcsetattr(fd, TCSANOW, &options) == 0 else { throw posixError("configure") }
        tcflush(fd, TCIOFLUSH)
    }

    private func posixError(_ action: String) -> SweeperError {
        SweeperError("Cannot \(action) \(path): \(String(cString: strerror(errno))).")
    }

    public func close() {
        if fd >= 0 {
            Darwin.close(fd)
            fd = -1
        }
    }

    public func discardPendingInput() {
        tcflush(fd, TCIOFLUSH)
    }

    /// Waits up to `timeout` milliseconds for input. Returns an empty array on timeout and throws
    /// `Disconnected` when the adapter was unplugged.
    public func read(timeout: Int32) throws -> [UInt8] {
        var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        let ready = poll(&pfd, 1, timeout)
        if ready < 0 {
            if errno == EINTR { return [] }
            throw posixError("read from")
        }
        guard ready > 0 else { return [] }
        if pfd.revents & Int16(POLLNVAL | POLLERR | POLLHUP) != 0 && pfd.revents & Int16(POLLIN) == 0 {
            throw Disconnected()
        }
        var buffer = [UInt8](repeating: 0, count: 1024)
        let count = Darwin.read(fd, &buffer, buffer.count)
        if count > 0 { return Array(buffer[0..<count]) }
        if count == 0 {
            if pfd.revents & Int16(POLLHUP) != 0 || access(path, F_OK) != 0 { throw Disconnected() }
            return []
        }
        switch errno {
        case EAGAIN, EINTR: return []
        case ENXIO, EIO, ENODEV, EBADF: throw Disconnected()
        default: throw posixError("read from")
        }
    }

    public func write(_ bytes: [UInt8]) throws {
        var offset = 0
        while offset < bytes.count {
            let written = bytes[offset...].withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
            if written > 0 {
                offset += written
                continue
            }
            switch errno {
            case EAGAIN, EINTR:
                var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                _ = poll(&pfd, 1, 100)
            case ENXIO, EIO, ENODEV, EBADF:
                throw Disconnected()
            default:
                throw posixError("write to")
            }
        }
    }

    /// pysweeper's adapter check. On a one-wire adapter TX and RX share the line through the
    /// diode, so everything sent must come straight back.
    public func echoTest() throws -> EchoResult {
        discardPendingInput()
        let probe = Array("The quick brown fox jumps over the lazy dog. 1234567890\n".utf8)
        try write(probe)
        var received: [UInt8] = []
        let deadline = Date().addingTimeInterval(1)
        while received.count < probe.count, !received.contains(0x0A) {
            let remaining = Int32(deadline.timeIntervalSinceNow * 1000)
            guard remaining > 0 else { break }
            received += try read(timeout: remaining)
        }
        if received.isEmpty { return .silent }
        let line = received.firstIndex(of: 0x0A).map { Array(received[...$0]) } ?? received
        return line == probe ? .ok : .garbled(received)
    }
}
