import Foundation
import UIKit

/// Nikon Wi-Fi PTP/IP Live View & Remote Control Engine (ISO 15740, TCP port 15740).
/// Ported directly from Scene Scope Android v4.1.3 (protocol verified on D7200 & Z6II over Wi-Fi).
final class NikonPtpipSource: CameraSource {
    static let defaultHost = "192.168.1.1"
    static let defaultPort = 15740

    private static let opGetDeviceInfo = 0x1001
    private static let opOpenSession = 0x1002
    private static let opCloseSession = 0x1003
    private static let opInitiateCapture = 0x100E
    private static let opGetDevicePropDesc = 0x1014
    private static let opSetDevicePropValue = 0x1016

    private static let opAfDrive = 0x90C1
    private static let opChangeCameraMode = 0x90C2
    private static let opDeviceReady = 0x90C8
    private static let opStartLiveView = 0x9201
    private static let opEndLiveView = 0x9202
    private static let opGetLiveViewImage = 0x9203
    private static let opMfDrive = 0x9204
    private static let opChangeAfArea = 0x9205
    private static let opInitiateCaptureMedia = 0x9207
    private static let opStartMovieRec = 0x920A
    private static let opEndMovieRec = 0x920B
    private static let opGetEventEx = 0x941C
    private static let opGetLiveViewImageEx = 0x9428

    static let propWhiteBalance = 0x5005
    static let propFNumber = 0x5007
    static let propExposureTime = 0x500D
    static let propIso = 0x500F
    static let propExposureBias = 0x5010
    static let propLiveViewSelector = 0xD1A6

    private static let dtUInt8 = 0x0002
    private static let dtInt16 = 0x0003
    private static let dtUInt16 = 0x0004
    private static let respOk = 0x2001
    private static let respBusy = 0x2019
    private static let respSessionAlreadyOpen = 0x201E
    private static let respNotLiveView = 0xA008

    private let host: String
    private let port: Int
    private let worker = DispatchQueue(label: "com.scenephotoclub.scope.nikon", qos: .userInitiated)
    private let stateLock = NSLock()

    private var active = false
    private var client: PtpIpClient?
    private var callbacks = CameraCallbacks()
    private var ctrl = CameraControlState(supported: true, supportsFocusDrive: true)
    private var hostPcMode = true
    private var isMovieMode = false
    private var isRecording = false
    private var recStart = Date()
    private var afWholeW = 6000
    private var afWholeH = 4000

    init(host: String = NikonPtpipSource.defaultHost, port: Int = NikonPtpipSource.defaultPort) {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        self.host = trimmed.isEmpty ? Self.defaultHost : trimmed
        self.port = port
    }

    func start(callbacks: CameraCallbacks) {
        stop()
        self.callbacks = callbacks
        setActive(true)
        emitCtrl(ctrl)

        worker.async { [weak self] in
            guard let self else { return }
            self.runLoop()
        }
    }

    func stop() {
        setActive(false)
        stateLock.lock()
        let c = client
        client = nil
        let recording = isRecording
        isRecording = false
        stateLock.unlock()

        if let c, c.isOpen {
            if recording { _ = try? c.transact(opCode: Self.opEndMovieRec) }
            _ = try? c.transact(opCode: Self.opEndLiveView)
            _ = try? c.transact(opCode: Self.opCloseSession)
            c.close()
        }
    }

    private func runLoop() {
        while isActive() {
            let ptp = PtpIpClient()
            var sessionOpen = false
            var lvStarted = false
            do {
                emitStatus(SourceStatus(connected: false, message: "Connecting Nikon Wi-Fi \(host):\(port)…"))
                try ptp.connect(host: host, port: port, friendlyName: "SceneScope", ioTimeoutSec: 8.0)
                stateLock.lock()
                client = ptp
                stateLock.unlock()

                let openRes = try ptp.transact(opCode: Self.opOpenSession, params: [1])
                guard openRes.code == Self.respOk || openRes.code == Self.respSessionAlreadyOpen else {
                    throw PtpIpError.connectFailed("OpenSession failed: 0x\(String(openRes.code, radix: 16))")
                }
                sessionOpen = true
                ptp.resetTransactionId(1)

                let devInfo: PtpDeviceInfo? = {
                    guard let r = try? ptp.transact(opCode: Self.opGetDeviceInfo), r.strictlyOk else { return nil }
                    return PtpDeviceInfo.parse(r.data)
                }()
                let modelLabel = devInfo?.displayName(fallback: "Nikon Wi-Fi") ?? "Nikon Wi-Fi"
                if let devInfo {
                    DispatchQueue.main.async { [callbacks] in callbacks.onDeviceInfo(devInfo) }
                }
                var useLvEx = PtpDeviceInfo.isNikonZModel(devInfo?.model) ||
                    (devInfo?.operationsSupported.contains(Self.opGetLiveViewImageEx) ?? false)

                _ = try? ptp.transact(opCode: Self.opChangeCameraMode, params: [hostPcMode ? 1 : 0])
                waitDeviceReady(ptp)
                readAllProps(ptp)

                emitStatus(SourceStatus(connected: false, message: "Opening \(modelLabel) Live View…"))
                let lvCode = startLiveViewWithRetry(ptp)
                guard lvCode == Self.respOk else {
                    throw PtpIpError.connectFailed("StartLiveView failed: 0x\(String(lvCode, radix: 16))")
                }
                lvStarted = true
                waitDeviceReady(ptp)
                Thread.sleep(forTimeInterval: 0.2)

                var lastW = 0
                var lastH = 0
                var lastRecTick = Date()
                var lastEventEx = Date()
                var exFails = 0

                while isActive() {
                    if isRecording && Date().timeIntervalSince(lastRecTick) >= 0.5 {
                        lastRecTick = Date()
                        let secs = max(0, Int(Date().timeIntervalSince(recStart)))
                        var next = currentCtrl()
                        next.isRecordingMovie = true
                        next.recordingSeconds = secs
                        emitCtrl(next)
                    }

                    if useLvEx && Date().timeIntervalSince(lastEventEx) > 1.0 {
                        lastEventEx = Date()
                        _ = try? ptp.transact(opCode: Self.opGetEventEx)
                    }

                    let lvOp = useLvEx ? Self.opGetLiveViewImageEx : Self.opGetLiveViewImage
                    let t0 = CFAbsoluteTimeGetCurrent()
                    let res = try ptp.transact(opCode: lvOp)

                    switch res.code {
                    case Self.respOk:
                        exFails = 0
                        parseLiveViewHeader(res.data)
                        if let soi = JpegHelpers.findJpegStart(in: res.data), res.data.count - soi > 512 {
                            let jpg = res.data.subdata(in: soi..<res.data.count)
                            if let img = UIImage(data: jpg) {
                                let ms = Float((CFAbsoluteTimeGetCurrent() - t0) * 1000.0)
                                let w = Int(img.size.width * img.scale)
                                let h = Int(img.size.height * img.scale)
                                DispatchQueue.main.async { [callbacks] in callbacks.onFrame(img, ms) }
                                if w != lastW || h != lastH {
                                    lastW = w
                                    lastH = h
                                    let lvTag = useLvEx ? "LV-Ex" : "Live"
                                    emitStatus(SourceStatus(connected: true, message: "\(modelLabel) \(lvTag) (\(w)x\(h))", width: w, height: h))
                                }
                            }
                        } else {
                            Thread.sleep(forTimeInterval: 0.03)
                        }
                    case Self.respBusy:
                        waitDeviceReady(ptp, maxTries: 3)
                        Thread.sleep(forTimeInterval: 0.04)
                    case Self.respNotLiveView:
                        if hostPcMode {
                            _ = startLiveViewWithRetry(ptp)
                            Thread.sleep(forTimeInterval: 0.16)
                        } else {
                            Thread.sleep(forTimeInterval: 0.25)
                        }
                    case 0x2005, 0x200A:
                        if useLvEx {
                            useLvEx = false
                            Thread.sleep(forTimeInterval: 0.08)
                        } else {
                            throw PtpIpError.connectFailed("GetLiveView error: 0x\(String(res.code, radix: 16))")
                        }
                    default:
                        if useLvEx {
                            exFails += 1
                            if exFails >= 3 {
                                useLvEx = false
                                exFails = 0
                                Thread.sleep(forTimeInterval: 0.08)
                                continue
                            }
                        }
                        throw PtpIpError.connectFailed("GetLiveView error: 0x\(String(res.code, radix: 16))")
                    }
                }
            } catch {
                if isActive() {
                    emitStatus(SourceStatus(connected: false, message: "Nikon Wi-Fi: \(error.localizedDescription) — retrying…"))
                }
            }

            if isRecording && ptp.isOpen { _ = try? ptp.transact(opCode: Self.opEndMovieRec) }
            if lvStarted && ptp.isOpen { _ = try? ptp.transact(opCode: Self.opEndLiveView) }
            if sessionOpen && ptp.isOpen { _ = try? ptp.transact(opCode: Self.opCloseSession) }
            ptp.close()
            stateLock.lock()
            if client === ptp { client = nil }
            isRecording = false
            stateLock.unlock()

            if isActive() {
                Thread.sleep(forTimeInterval: 2.5)
            }
        }
    }

    func triggerPhotoCapture() {
        worker.async { [weak self] in
            guard let self, let ptp = self.currentClient() else { return }
            if self.isRecording {
                self.notify("Stop video recording before taking a photo")
                return
            }
            var busy = self.currentCtrl(); busy.focusBusy = true; self.emitCtrl(busy)
            var res = try? ptp.transact(opCode: Self.opInitiateCaptureMedia, params: [UInt32.max, 0])
            if !(res?.ok ?? false) {
                res = try? ptp.transact(opCode: Self.opInitiateCapture, params: [0, 0])
            }
            var done = self.currentCtrl(); done.focusBusy = false; self.emitCtrl(done)
            if let code = res?.code {
                self.notify(code == Self.respOk ? "Shutter fired — saved to SD card" : "Shutter response: 0x\(String(code, radix: 16))")
            }
        }
    }

    func toggleMovieRecording() {
        worker.async { [weak self] in
            guard let self, let ptp = self.currentClient() else { return }
            if !self.isRecording {
                if !self.isMovieMode {
                    self.setMovieModeInternal(ptp, movie: true)
                    Thread.sleep(forTimeInterval: 0.22)
                }
                if let r = try? ptp.transact(opCode: Self.opStartMovieRec), r.code == Self.respOk {
                    self.stateLock.lock(); self.isRecording = true; self.recStart = Date(); self.stateLock.unlock()
                    var next = self.currentCtrl(); next.isMovieMode = true; next.isRecordingMovie = true; next.recordingSeconds = 0
                    self.emitCtrl(next)
                    self.notify("Recording video to SD card")
                } else {
                    self.notify("REC failed — check Movie LV / SD card")
                }
            } else {
                _ = try? ptp.transact(opCode: Self.opEndMovieRec)
                self.stateLock.lock(); self.isRecording = false; self.stateLock.unlock()
                var next = self.currentCtrl(); next.isRecordingMovie = false; next.recordingSeconds = 0
                self.emitCtrl(next)
                self.notify("Video saved to SD card")
            }
        }
    }

    func setMovieMode(_ movie: Bool) {
        worker.async { [weak self] in
            guard let self, let ptp = self.currentClient() else { return }
            guard !self.isRecording else { self.notify("Stop recording first"); return }
            self.setMovieModeInternal(ptp, movie: movie)
        }
    }

    func toggleHostPcMode() {
        worker.async { [weak self] in
            guard let self, let ptp = self.currentClient() else { return }
            let next = !self.hostPcMode
            if let r = try? ptp.transact(opCode: Self.opChangeCameraMode, params: [next ? 1 : 0]), r.code == Self.respOk {
                self.hostPcMode = next
                var c = self.currentCtrl(); c.hostPcMode = next; self.emitCtrl(c)
                if next {
                    _ = self.startLiveViewWithRetry(ptp)
                    self.readAllProps(ptp)
                    self.notify("PC Control active")
                } else {
                    self.notify("Camera body UNLOCKED — shoot from camera dials!")
                }
            }
        }
    }

    func triggerAutofocus(normX: CGFloat?, normY: CGFloat?) {
        worker.async { [weak self] in
            guard let self, let ptp = self.currentClient() else { return }
            var busy = self.currentCtrl(); busy.focusBusy = true; self.emitCtrl(busy)
            if let nx = normX, let ny = normY {
                let ax = UInt32(max(0.05, min(0.95, Double(nx))) * Double(self.afWholeW))
                let ay = UInt32(max(0.05, min(0.95, Double(ny))) * Double(self.afWholeH))
                _ = try? ptp.transact(opCode: Self.opChangeAfArea, params: [ax, ay])
                Thread.sleep(forTimeInterval: 0.08)
            }
            let r = try? ptp.transact(opCode: Self.opAfDrive)
            var done = self.currentCtrl(); done.focusBusy = false; self.emitCtrl(done)
            if r?.code == Self.respOk { self.notify("AF locked") }
        }
    }

    func driveManualFocus(near: Bool, steps: Int) {
        worker.async { [weak self] in
            guard let self, let ptp = self.currentClient() else { return }
            let flag: UInt32 = near ? 1 : 2
            let clamped = UInt32(max(1, min(4095, steps)))
            _ = try? ptp.transact(opCode: Self.opMfDrive, params: [flag, clamped])
        }
    }

    func stepProperty(_ prop: CameraProp, delta: Int) {
        guard prop.writable, !prop.options.isEmpty else { return }
        let curIdx = prop.options.firstIndex(of: prop.current)
            ?? prop.options.enumerated().min(by: { abs($0.element - prop.current) < abs($1.element - prop.current) })?.offset
            ?? 0
        let nextIdx = max(0, min(prop.options.count - 1, curIdx + delta))
        guard nextIdx != curIdx else { return }
        let value = prop.options[nextIdx]

        worker.async { [weak self] in
            guard let self, let ptp = self.currentClient() else { return }
            let code = self.setPropValue(ptp, propCode: prop.code, dataType: prop.dataType, value: value)
            if code == Self.respOk {
                self.readAllProps(ptp)
            } else {
                self.notify("Rejected (0x\(String(code, radix: 16))) — check dial M/A/S")
            }
        }
    }

    func refreshProperties() {
        worker.async { [weak self] in
            guard let self, let ptp = self.currentClient() else { return }
            self.readAllProps(ptp)
        }
    }

    private func setMovieModeInternal(_ ptp: PtpIpClient, movie: Bool) {
        let code = setPropValue(ptp, propCode: Self.propLiveViewSelector, dataType: Self.dtUInt8, value: movie ? 1 : 0)
        if code == Self.respOk {
            isMovieMode = movie
            var c = currentCtrl(); c.isMovieMode = movie; emitCtrl(c)
            notify(movie ? "Movie mode" : "Photo mode")
        } else {
            notify("Mode switch failed (0x\(String(code, radix: 16)))")
        }
    }

    private func readAllProps(_ ptp: PtpIpClient) {
        let iso = fetchPropDesc(ptp, Self.propIso)
        let ap = fetchPropDesc(ptp, Self.propFNumber)
        let sh = fetchPropDesc(ptp, Self.propExposureTime)
        let ev = fetchPropDesc(ptp, Self.propExposureBias)
        let wb = fetchPropDesc(ptp, Self.propWhiteBalance)
        if let lvSel = fetchPropDesc(ptp, Self.propLiveViewSelector) {
            isMovieMode = (lvSel.current == 1)
        }
        var next = currentCtrl()
        next.supported = true
        next.supportsFocusDrive = true
        next.hostPcMode = hostPcMode
        next.isMovieMode = isMovieMode
        next.iso = iso
        next.aperture = ap
        next.shutter = sh
        next.evBias = ev
        next.whiteBalance = wb
        emitCtrl(next)
    }

    private func fetchPropDesc(_ ptp: PtpIpClient, _ propCode: Int) -> CameraProp? {
        guard let res = try? ptp.transact(opCode: Self.opGetDevicePropDesc, params: [UInt32(propCode)]),
              res.code == Self.respOk, res.data.count >= 8 else { return nil }
        var r = ByteReader(res.data)
        guard let code = r.readU16(),
              let dt = r.readU16(),
              let getSet = r.readU8() else { return nil }
        _ = readTyped(&r, dt) // factory default
        guard let current = readTyped(&r, dt) else { return nil }
        var options: [Int] = []
        if let form = r.readU8() {
            if form == 2, let count = r.readU16() {
                for _ in 0..<count {
                    guard let v = readTyped(&r, dt) else { break }
                    options.append(v)
                }
            } else if form == 1, let mn = readTyped(&r, dt), let mx = readTyped(&r, dt), let stepRaw = readTyped(&r, dt) {
                let step = max(1, stepRaw)
                var v = mn
                var guardCount = 0
                while v <= mx && guardCount < 80 {
                    options.append(v)
                    v += step
                    guardCount += 1
                }
            }
        }
        return CameraProp(code: code, dataType: dt, writable: getSet == 1, current: current, options: options)
    }

    private func setPropValue(_ ptp: PtpIpClient, propCode: Int, dataType: Int, value: Int) -> Int {
        var payload = Data()
        switch dataType {
        case Self.dtUInt8:
            payload.append(UInt8(value & 0xFF))
        case Self.dtInt16, Self.dtUInt16:
            payload.appendLE(UInt16(bitPattern: Int16(truncatingIfNeeded: value)))
        default:
            payload.appendLE(int32: Int32(truncatingIfNeeded: value))
        }
        return (try? ptp.transact(opCode: Self.opSetDevicePropValue, params: [UInt32(propCode)], outData: payload).code) ?? 0
    }

    private func readTyped(_ r: inout ByteReader, _ dt: Int) -> Int? {
        switch dt {
        case Self.dtUInt8: return r.readU8().map { Int($0) }
        case Self.dtInt16: return r.readI16()
        case Self.dtUInt16: return r.readU16()
        default: return r.readI32().map { Int($0) }
        }
    }

    private func parseLiveViewHeader(_ data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 8 else { return }
        let w = (Int(bytes[0]) << 8) | Int(bytes[1])
        let h = (Int(bytes[2]) << 8) | Int(bytes[3])
        if (600...10000).contains(w) && (400...8000).contains(h) {
            afWholeW = w
            afWholeH = h
        }
    }

    private func waitDeviceReady(_ ptp: PtpIpClient, maxTries: Int = 6) {
        for _ in 0..<maxTries {
            guard isActive() else { return }
            guard let r = try? ptp.transact(opCode: Self.opDeviceReady) else { return }
            if r.code == Self.respOk || r.code == 0x2005 { return }
            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    private func startLiveViewWithRetry(_ ptp: PtpIpClient) -> Int {
        var code = Self.respBusy
        for _ in 0..<8 {
            guard let r = try? ptp.transact(opCode: Self.opStartLiveView) else { return 0 }
            code = r.code
            if code == Self.respOk || code != Self.respBusy { return code }
            Thread.sleep(forTimeInterval: 0.15)
        }
        return code
    }

    private func isActive() -> Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        return active
    }

    private func setActive(_ v: Bool) {
        stateLock.lock(); active = v; stateLock.unlock()
    }

    private func currentClient() -> PtpIpClient? {
        stateLock.lock(); defer { stateLock.unlock() }
        return client
    }

    private func currentCtrl() -> CameraControlState {
        stateLock.lock(); defer { stateLock.unlock() }
        return ctrl
    }

    private func emitCtrl(_ next: CameraControlState) {
        stateLock.lock(); ctrl = next; stateLock.unlock()
        DispatchQueue.main.async { [callbacks] in callbacks.onControlState(next) }
    }

    private func emitStatus(_ status: SourceStatus) {
        DispatchQueue.main.async { [callbacks] in callbacks.onStatus(status) }
    }

    private func notify(_ msg: String) {
        DispatchQueue.main.async { [callbacks] in callbacks.onNotify(msg) }
    }
}
