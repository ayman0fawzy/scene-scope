import Foundation
import Darwin

struct PtpResult {
    let code: Int
    let data: Data
    let params: [UInt32]

    var ok: Bool { code == 0x2001 || code == 0x2019 }
    var strictlyOk: Bool { code == 0x2001 }
    var isBusy: Bool { code == 0x2019 }
}

struct PtpDeviceInfo: Equatable {
    let manufacturer: String
    let model: String
    let deviceVersion: String
    let serialNumber: String
    let operationsSupported: Set<Int>

    func displayName(fallback: String = "") -> String {
        let m = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let mfg = manufacturer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !m.isEmpty && !mfg.isEmpty && !m.lowercased().hasPrefix(mfg.lowercased()) {
            return "\(mfg) \(m)"
        }
        if !m.isEmpty { return m }
        if !mfg.isEmpty { return mfg }
        return fallback
    }

    static func parse(_ data: Data) -> PtpDeviceInfo? {
        guard data.count >= 12 else { return nil }
        var reader = ByteReader(data)
        _ = reader.readU16() // standardVersion
        _ = reader.readU32() // vendorExtensionId
        _ = reader.readU16() // vendorExtensionVersion
        _ = reader.readPtpString() // vendorExtensionDesc
        _ = reader.readU16() // functionalMode
        let ops = Set(reader.readU16Array())
        reader.skipU16Array() // eventsSupported
        reader.skipU16Array() // devicePropertiesSupported
        reader.skipU16Array() // captureFormats
        reader.skipU16Array() // imageFormats
        let mfg = reader.readPtpString()
        let model = reader.readPtpString()
        let fw = reader.readPtpString()
        let serial = reader.readPtpString()
        return PtpDeviceInfo(
            manufacturer: mfg,
            model: model,
            deviceVersion: fw,
            serialNumber: serial,
            operationsSupported: ops
        )
    }

    static func isNikonZModel(_ model: String?) -> Bool {
        guard let model, !model.isEmpty else { return false }
        return model.range(
            of: #"\bZ\s?(?:[0-9]|fc|f)\b|\bZ\s?[0-9]+(?:II|III|_\d+)?\b"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
    }

    static func isCanonCinemaModel(_ model: String?) -> Bool {
        guard let model, !model.isEmpty else { return false }
        return model.range(
            of: #"\b(?:EOS\s*)?C(?:50|70|80|200|300|400|500)\b"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
    }
}

struct ByteReader {
    let bytes: [UInt8]
    var pos: Int = 0

    init(_ data: Data) {
        self.bytes = [UInt8](data)
    }

    var remaining: Int { max(0, bytes.count - pos) }

    mutating func readU8() -> UInt8? {
        guard pos < bytes.count else { return nil }
        defer { pos += 1 }
        return bytes[pos]
    }

    mutating func readU16() -> Int? {
        guard remaining >= 2 else { return nil }
        let v = Int(bytes[pos]) | (Int(bytes[pos + 1]) << 8)
        pos += 2
        return v
    }

    mutating func readI16() -> Int? {
        guard let u = readU16() else { return nil }
        return Int(Int16(bitPattern: UInt16(u)))
    }

    mutating func readU32() -> UInt32? {
        guard remaining >= 4 else { return nil }
        let v = UInt32(bytes[pos])
            | (UInt32(bytes[pos + 1]) << 8)
            | (UInt32(bytes[pos + 2]) << 16)
            | (UInt32(bytes[pos + 3]) << 24)
        pos += 4
        return v
    }

    mutating func readI32() -> Int32? {
        guard let u = readU32() else { return nil }
        return Int32(bitPattern: u)
    }

    mutating func readU16Array() -> [Int] {
        guard let countU = readU32() else { return [] }
        let count = Int(countU)
        guard count > 0, count <= 2048, remaining >= count * 2 else { return [] }
        var out: [Int] = []
        out.reserveCapacity(count)
        for _ in 0..<count {
            if let v = readU16() { out.append(v) }
        }
        return out
    }

    mutating func skipU16Array() {
        guard let countU = readU32() else {
            pos = bytes.count
            return
        }
        let count = Int(countU)
        guard count >= 0, count <= 2048, remaining >= count * 2 else {
            pos = bytes.count
            return
        }
        pos += count * 2
    }

    mutating func readPtpString() -> String {
        guard let numCharsU = readU8() else { return "" }
        let numChars = Int(numCharsU)
        guard numChars > 0 else { return "" }
        let byteCount = numChars * 2
        guard remaining >= byteCount else {
            pos = bytes.count
            return ""
        }
        let slice = Array(bytes[pos..<(pos + byteCount)])
        pos += byteCount
        let str = String(bytes: slice, encoding: .utf16LittleEndian) ?? ""
        return str.trimmingCharacters(in: CharacterSet(charactersIn: "\0")).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension Data {
    mutating func appendLE(_ v: UInt16) {
        append(UInt8(v & 0xFF))
        append(UInt8((v >> 8) & 0xFF))
    }

    mutating func appendLE(_ v: UInt32) {
        append(UInt8(v & 0xFF))
        append(UInt8((v >> 8) & 0xFF))
        append(UInt8((v >> 16) & 0xFF))
        append(UInt8((v >> 24) & 0xFF))
    }

    mutating func appendLE(_ v: UInt64) {
        for shift in stride(from: 0, to: 64, by: 8) {
            append(UInt8((v >> shift) & 0xFF))
        }
    }

    mutating func appendLE(int32 v: Int32) {
        appendLE(UInt32(bitPattern: v))
    }
}

enum PtpIpError: Error, LocalizedError {
    case socketCreateFailed
    case connectFailed(String)
    case readTimeout
    case eof
    case invalidPacketLength(Int)
    case rejected(Int)
    case unexpectedPacket(Int)
    case eventChannelFailed(Int)

    var errorDescription: String? {
        switch self {
        case .socketCreateFailed: return "Socket creation failed"
        case .connectFailed(let msg): return msg
        case .readTimeout: return "Connection timed out"
        case .eof: return "Camera closed connection"
        case .invalidPacketLength(let n): return "Invalid PTP/IP packet length: \(n)"
        case .rejected(let reason): return "Camera refused connection (reason=\(reason))"
        case .unexpectedPacket(let t): return "Unexpected handshake packet: 0x\(String(t, radix: 16))"
        case .eventChannelFailed(let t): return "Event channel failed: 0x\(String(t, radix: 16))"
        }
    }
}

/// Minimal reliable POSIX TCP socket wrapper with exact read/write timeouts for binary PTP/IP.
final class BlockingTcpSocket {
    private var fd: Int32 = -1
    private let lock = NSLock()

    var isOpen: Bool {
        lock.lock()
        defer { lock.unlock() }
        return fd >= 0
    }

    func connect(host: String, port: Int, connectTimeoutSec: Double = 4.0, ioTimeoutSec: Double = 8.0) throws {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(port).bigEndian

        let converted = host.withCString { cstr -> Int32 in
            inet_pton(AF_INET, cstr, &addr.sin_addr)
        }
        guard converted == 1 else {
            throw PtpIpError.connectFailed("Invalid IPv4 address: \(host)")
        }

        let sock = Darwin.socket(AF_INET, SOCK_STREAM, IPPROTO_TCP)
        guard sock >= 0 else { throw PtpIpError.socketCreateFailed }

        // Prevent SIGPIPE from killing iOS app if camera disconnects mid-write
        var noSigPipe: Int32 = 1
        setsockopt(sock, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var noDelay: Int32 = 1
        setsockopt(sock, IPPROTO_TCP, TCP_NODELAY, &noDelay, socklen_t(MemoryLayout<Int32>.size))

        // Non-blocking connect with poll timeout
        let flags = fcntl(sock, F_GETFL, 0)
        _ = fcntl(sock, F_SETFL, flags | O_NONBLOCK)

        let res = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.connect(sock, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        if res < 0 && errno != EINPROGRESS {
            Darwin.close(sock)
            throw PtpIpError.connectFailed("Connect failed (\(host):\(port))")
        }
        if res != 0 {
            var pfd = pollfd(fd: sock, events: Int16(POLLOUT), revents: 0)
            let pr = Darwin.poll(&pfd, 1, Int32(connectTimeoutSec * 1000))
            if pr <= 0 {
                Darwin.close(sock)
                throw PtpIpError.connectFailed("Unreachable \(host):\(port)")
            }
            var soErr: Int32 = 0
            var soLen = socklen_t(MemoryLayout<Int32>.size)
            getsockopt(sock, SOL_SOCKET, SO_ERROR, &soErr, &soLen)
            if soErr != 0 {
                Darwin.close(sock)
                throw PtpIpError.connectFailed("Connection refused (\(host):\(port))")
            }
        }

        // Restore blocking mode + SO_RCVTIMEO / SO_SNDTIMEO
        _ = fcntl(sock, F_SETFL, flags & ~O_NONBLOCK)
        var tv = timeval(
            tv_sec: Int(ioTimeoutSec),
            tv_usec: Int32((ioTimeoutSec - Double(Int(ioTimeoutSec))) * 1_000_000)
        )
        setsockopt(sock, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(sock, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        lock.lock()
        fd = sock
        lock.unlock()
    }

    func writeAll(_ data: Data) throws {
        lock.lock()
        let sock = fd
        lock.unlock()
        guard sock >= 0 else { throw PtpIpError.eof }

        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            var sent = 0
            while sent < data.count {
                let n = Darwin.send(sock, base.advanced(by: sent), data.count - sent, 0)
                if n <= 0 {
                    if n < 0 && errno == EINTR { continue }
                    throw PtpIpError.eof
                }
                sent += n
            }
        }
    }

    func readExact(_ count: Int) throws -> Data {
        guard count > 0 else { return Data() }
        lock.lock()
        let sock = fd
        lock.unlock()
        guard sock >= 0 else { throw PtpIpError.eof }

        var buf = [UInt8](repeating: 0, count: count)
        var received = 0
        try buf.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            while received < count {
                let n = Darwin.recv(sock, base.advanced(by: received), count - received, 0)
                if n == 0 {
                    throw PtpIpError.eof
                }
                if n < 0 {
                    if errno == EINTR { continue }
                    if errno == EAGAIN || errno == EWOULDBLOCK { throw PtpIpError.readTimeout }
                    throw PtpIpError.eof
                }
                received += n
            }
        }
        return Data(buf)
    }

    func close() {
        lock.lock()
        let sock = fd
        fd = -1
        lock.unlock()
        if sock >= 0 {
            Darwin.shutdown(sock, SHUT_RDWR)
            Darwin.close(sock)
        }
    }
}

/// ISO 15740 PTP/IP TCP Client (port 15740) shared by Nikon & Canon Wi-Fi sources.
/// Uses a deterministic GUID so Canon does not treat reconnects as new devices.
final class PtpIpClient {
    static let pktInitCmdReq: UInt32 = 0x01
    static let pktInitCmdAck: UInt32 = 0x02
    static let pktInitEventReq: UInt32 = 0x03
    static let pktInitEventAck: UInt32 = 0x04
    static let pktInitFail: UInt32 = 0x05
    static let pktCmdReq: UInt32 = 0x06
    static let pktCmdResp: UInt32 = 0x07
    static let pktStartData: UInt32 = 0x09
    static let pktData: UInt32 = 0x0A
    static let pktEndData: UInt32 = 0x0C
    static let pktProbeReq: UInt32 = 0x0D
    static let pktProbeResp: UInt32 = 0x0E

    private let cmdSocket = BlockingTcpSocket()
    private let evtSocket = BlockingTcpSocket()
    private let txLock = NSLock()
    private var txSeq: UInt32 = 1
    private var evtRunning = false

    func connect(host: String, port: Int = 15740, friendlyName: String = "SceneScope", ioTimeoutSec: Double = 8.0) throws {
        try cmdSocket.connect(host: host, port: port, connectTimeoutSec: 3.5, ioTimeoutSec: ioTimeoutSec)

        let guid = Self.stableGuid(for: friendlyName)
        let nameBytes = Array((friendlyName + "\0").utf16).flatMap { [UInt8($0 & 0xFF), UInt8(($0 >> 8) & 0xFF)] }
        let reqLen = UInt32(8 + 16 + nameBytes.count + 4)

        var req = Data()
        req.appendLE(reqLen)
        req.appendLE(Self.pktInitCmdReq)
        req.append(contentsOf: guid)
        req.append(contentsOf: nameBytes)
        req.appendLE(UInt32(0x0001_0000))
        try cmdSocket.writeAll(req)

        let (type, payload) = try readPacket(from: cmdSocket, replyPong: true)
        if type == Self.pktInitFail {
            var r = ByteReader(payload)
            let reason = Int(r.readI32() ?? -1)
            throw PtpIpError.rejected(reason)
        }
        guard type == Self.pktInitCmdAck, payload.count >= 4 else {
            throw PtpIpError.unexpectedPacket(Int(type))
        }
        var ackReader = ByteReader(payload)
        let connId = ackReader.readU32() ?? 0

        try evtSocket.connect(host: host, port: port, connectTimeoutSec: 3.5, ioTimeoutSec: 15.0)
        var evtReq = Data()
        evtReq.appendLE(UInt32(12))
        evtReq.appendLE(Self.pktInitEventReq)
        evtReq.appendLE(connId)
        try evtSocket.writeAll(evtReq)

        let (etype, _) = try readPacket(from: evtSocket, replyPong: false)
        guard etype == Self.pktInitEventAck else {
            throw PtpIpError.eventChannelFailed(Int(etype))
        }

        evtRunning = true
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            while self.evtRunning && self.evtSocket.isOpen {
                do {
                    _ = try self.readPacket(from: self.evtSocket, replyPong: false)
                } catch {
                    break
                }
            }
        }
    }

    func transact(opCode: Int, params: [UInt32] = [], outData: Data? = nil) throws -> PtpResult {
        txLock.lock()
        defer { txLock.unlock() }

        let txId = txSeq
        txSeq &+= 1

        let reqLen = UInt32(18 + params.count * 4)
        var req = Data()
        req.appendLE(reqLen)
        req.appendLE(Self.pktCmdReq)
        req.appendLE(UInt32(outData != nil ? 2 : 1))
        req.appendLE(UInt16(opCode & 0xFFFF))
        req.appendLE(txId)
        for p in params { req.appendLE(p) }
        try cmdSocket.writeAll(req)

        if let outData {
            var startPkt = Data()
            startPkt.appendLE(UInt32(20))
            startPkt.appendLE(Self.pktStartData)
            startPkt.appendLE(txId)
            startPkt.appendLE(UInt64(outData.count))
            try cmdSocket.writeAll(startPkt)

            var endPkt = Data()
            endPkt.appendLE(UInt32(12 + outData.count))
            endPkt.appendLE(Self.pktEndData)
            endPkt.appendLE(txId)
            endPkt.append(outData)
            try cmdSocket.writeAll(endPkt)
        }

        var collected = Data()
        while true {
            let (type, payload) = try readPacket(from: cmdSocket, replyPong: true)
            switch type {
            case Self.pktStartData:
                continue
            case Self.pktData, Self.pktEndData:
                if payload.count > 4 {
                    collected.append(payload.subdata(in: 4..<payload.count))
                }
            case Self.pktCmdResp:
                guard payload.count >= 6 else {
                    return PtpResult(code: 0x2002, data: collected, params: [])
                }
                var pr = ByteReader(payload)
                let respCode = pr.readU16() ?? 0x2002
                _ = pr.readU32() // txId
                let pCount = (payload.count - 6) / 4
                var outParams: [UInt32] = []
                outParams.reserveCapacity(max(0, pCount))
                for _ in 0..<max(0, pCount) {
                    if let p = pr.readU32() { outParams.append(p) }
                }
                return PtpResult(code: respCode, data: collected, params: outParams)
            default:
                continue
            }
        }
    }

    func resetTransactionId(_ value: UInt32 = 1) {
        txLock.lock()
        txSeq = value
        txLock.unlock()
    }

    func close() {
        evtRunning = false
        cmdSocket.close()
        evtSocket.close()
    }

    var isOpen: Bool { cmdSocket.isOpen }

    private func readPacket(from sock: BlockingTcpSocket, replyPong: Bool) throws -> (UInt32, Data) {
        while true {
            let hdr = try sock.readExact(8)
            var hr = ByteReader(hdr)
            let totalLen = Int(hr.readU32() ?? 0)
            let pktType = hr.readU32() ?? 0
            guard totalLen >= 8, totalLen <= 16 * 1024 * 1024 else {
                throw PtpIpError.invalidPacketLength(totalLen)
            }
            let payload = totalLen > 8 ? try sock.readExact(totalLen - 8) : Data()
            if pktType == Self.pktProbeReq && replyPong {
                var pong = Data()
                pong.appendLE(UInt32(8))
                pong.appendLE(Self.pktProbeResp)
                try? sock.writeAll(pong)
                continue
            }
            return (pktType, payload)
        }
    }

    /// Deterministic 16-byte pairing identity derived from friendlyName (stable across upgrades).
    static func stableGuid(for name: String) -> [UInt8] {
        let seed = Array("SceneScope-PTP-\(name)".utf8)
        var out = [UInt8](repeating: 0, count: 16)
        var h: UInt64 = 0xcbf29ce484222325
        for (idx, b) in seed.enumerated() {
            h ^= UInt64(b)
            h &*= 0x100000001b3
            out[idx % 16] ^= UInt8(truncatingIfNeeded: h >> ((idx % 8) * 8))
        }
        // RFC 4122-style version/variant nibbles
        out[6] = (out[6] & 0x0F) | 0x50
        out[8] = (out[8] & 0x3F) | 0x80
        return out
    }
}
