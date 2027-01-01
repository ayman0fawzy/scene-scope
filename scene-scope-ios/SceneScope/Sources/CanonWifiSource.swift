import Foundation
import UIKit

/// Canon Wi-Fi smart router (CCAPI port 8080 first, EOS PTP/IP 15740 fallback).
/// Carries the exact Android v4.1.2 handshake fixes for R6 Mark III & Cinema C50.
final class CanonWifiSource: CameraSource {
    static let defaultHost = "192.168.1.2"
    static let remoteModeSequence: [UInt32] = [0, 1, 5, 2]
    static let evfOutputOrder: [UInt32] = [3, 2]

    /// v4.1.2 fix: reject ONLY when OpenSession failed AND SetEventMode != 0x2001.
    static func shouldRejectHandshake(openOk: Bool, eventCode: Int) -> Bool {
        !openOk && eventCode != 0x2001
    }

    static func waitingFramesMessage(vfCode: Int, vfBytes: Int, evfCode: Int, remoteCode: Int) -> String {
        "waiting frames (vf 0x\(String(vfCode, radix: 16)), \(vfBytes)B, evf 0x\(String(evfCode, radix: 16)), remote 0x\(String(remoteCode, radix: 16)))"
    }

    private static let opGetDeviceInfo = 0x1001
    private static let opOpenSession = 0x1002
    private static let opCloseSession = 0x1003
    private static let opEosSetPropEx = 0x9110
    private static let opEosSetRemoteMode = 0x9114
    private static let opEosSetEventMode = 0x9115
    private static let opEosGetEvent = 0x9116
    private static let opEosResetUiLock = 0x911C
    private static let opEosKeepDeviceOn = 0x911D
    private static let opEosReleaseOn = 0x9128
    private static let opEosReleaseOff = 0x9129
    private static let opEosInitVf = 0x9151
    private static let opEosTermVf = 0x9152
    private static let opEosGetVf = 0x9153
    private static let opEosDoAf = 0x9154
    private static let opEosDriveLens = 0x9155
    private static let dpcEvfOutput: UInt32 = 0xD1B0

    private let host: String
    private let worker = DispatchQueue(label: "com.scenephotoclub.scope.canon", qos: .userInitiated)
    private let stateLock = NSLock()
    private var active = false
    private var useCcapi = false
    private var ptpClient: PtpIpClient?
    private var callbacks = CameraCallbacks()
    private var ctrl = CameraControlState(supported: true, supportsFocusDrive: true)
    private var urlSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 2.5
        cfg.timeoutIntervalForResource = 3.0
        return URLSession(configuration: cfg)
    }()

    private var ccapiBase: String { "http://\(host):8080/ccapi/ver100" }
    private var ccapiOpts: [Int: [String]] = [:]

    init(host: String = CanonWifiSource.defaultHost) {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        self.host = trimmed.isEmpty ? Self.defaultHost : trimmed
    }

    func start(callbacks: CameraCallbacks) {
        stop()
        self.callbacks = callbacks
        setActive(true)
        emitCtrl(ctrl)

        worker.async { [weak self] in
            guard let self else { return }
            self.emitStatus(SourceStatus(connected: false, message: "Probing Canon Wi-Fi (\(self.host) — CCAPI 8080 first)…"))
            if self.probeCcapi() {
                self.useCcapi = true
                self.runCcapiLoop()
            } else if self.isActive() {
                self.useCcapi = false
                self.runPtpIpLoop()
            }
        }
    }

    func stop() {
        setActive(false)
        stateLock.lock()
        let p = ptpClient
        ptpClient = nil
        stateLock.unlock()
        if let p, p.isOpen {
            _ = try? p.transact(opCode: Self.opEosTermVf)
            _ = try? p.transact(opCode: Self.opEosResetUiLock)
            _ = try? p.transact(opCode: Self.opEosSetEventMode, params: [0])
            _ = try? p.transact(opCode: Self.opEosSetRemoteMode, params: [0])
            _ = try? p.transact(opCode: Self.opCloseSession)
            p.close()
        }
    }

    // MARK: - CCAPI REST (port 8080)

    private func probeCcapi() -> Bool {
        let (code, body) = httpSync(method: "GET", urlString: "http://\(host):8080/ccapi", jsonBody: nil, timeout: 1.5)
        if let body, (200...299).contains(code), let text = String(data: body, encoding: .utf8) {
            return text.contains("ver100")
        }
        return false
    }

    private func runCcapiLoop() {
        var modelLabel = "Canon CCAPI"
        let (_, devData) = httpSync(method: "GET", urlString: "\(ccapiBase)/deviceinformation", jsonBody: nil, timeout: 2.0)
        if let data = devData,
           let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            let product = (obj["productname"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            let fw = (obj["firmwareversion"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            if !product.isEmpty || !fw.isEmpty {
                let info = PtpDeviceInfo(manufacturer: "Canon", model: product, deviceVersion: fw, serialNumber: "", operationsSupported: [])
                modelLabel = info.displayName(fallback: "Canon CCAPI")
                DispatchQueue.main.async { [callbacks] in callbacks.onDeviceInfo(info) }
            }
        }

        let startBody = try? JSONSerialization.data(withJSONObject: ["liveviewsize": "medium", "cameradisplay": "on"])
        let (code, _) = httpSync(method: "POST", urlString: "\(ccapiBase)/shooting/liveview", jsonBody: startBody, timeout: 2.5)
        guard (200...299).contains(code) else {
            emitStatus(SourceStatus(connected: false, message: "\(modelLabel) liveview start failed (\(code))"))
            return
        }

        refreshCcapiProps()
        emitStatus(SourceStatus(connected: true, message: "\(modelLabel) Live View"))
        var lastW = 0
        var lastH = 0

        while isActive() {
            let t0 = CFAbsoluteTimeGetCurrent()
            let (fc, jpg) = httpSync(method: "GET", urlString: "\(ccapiBase)/shooting/liveview/flip", jsonBody: nil, timeout: 2.5)
            if (200...299).contains(fc), let jpg, jpg.count > 128, let img = UIImage(data: jpg) {
                let ms = Float((CFAbsoluteTimeGetCurrent() - t0) * 1000.0)
                let w = Int(img.size.width * img.scale)
                let h = Int(img.size.height * img.scale)
                DispatchQueue.main.async { [callbacks] in callbacks.onFrame(img, ms) }
                if w != lastW || h != lastH {
                    lastW = w; lastH = h
                    emitStatus(SourceStatus(connected: true, message: "\(modelLabel) Live View (\(w)x\(h))", width: w, height: h))
                }
            } else {
                Thread.sleep(forTimeInterval: 0.05)
            }
        }
    }

    private func refreshCcapiProps() {
        func fetch(_ path: String, _ code: Int, _ prefix: String = "", _ suffix: String = "") -> CameraProp? {
            let (rc, data) = httpSync(method: "GET", urlString: "\(ccapiBase)/shooting/settings/\(path)", jsonBody: nil, timeout: 2.0)
            guard (200...299).contains(rc), let data,
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let cur = obj["value"] as? String else { return nil }
            let opts = (obj["ability"] as? [String]) ?? []
            ccapiOpts[code] = opts
            let idx = opts.firstIndex(of: cur) ?? 0
            return CameraProp(code: code, dataType: 0, writable: opts.count > 1, current: idx, options: Array(opts.indices), displayOverride: "\(prefix)\(cur)\(suffix)")
        }

        var next = currentCtrl()
        next.supported = true
        next.iso = fetch("iso", 0x500F, "ISO ")
        next.aperture = fetch("av", 0x5007)
        next.shutter = fetch("tv", 0x500D)
        next.evBias = fetch("exposure", 0x5010, "", " EV")
        next.whiteBalance = fetch("wb", 0x5005)
        emitCtrl(next)
    }

    // MARK: - EOS PTP/IP (port 15740)

    private func runPtpIpLoop() {
        let ptp = PtpIpClient()
        do {
            try ptp.connect(host: host, port: 15740, friendlyName: "SceneScope", ioTimeoutSec: 8.0)
            stateLock.lock(); ptpClient = ptp; stateLock.unlock()

            let open = (try? ptp.transact(opCode: Self.opOpenSession, params: [1])) ?? PtpResult(code: 0x2002, data: Data(), params: [])
            var infoRes = try? ptp.transact(opCode: Self.opGetDeviceInfo)
            if infoRes?.strictlyOk != true { infoRes = try? ptp.transact(opCode: Self.opGetDeviceInfo) }
            let info = infoRes.flatMap { $0.strictlyOk ? PtpDeviceInfo.parse($0.data) : nil }
            let modelLabel = info?.displayName(fallback: "Canon Wi-Fi PTP/IP") ?? "Canon Wi-Fi PTP/IP"
            if let info { DispatchQueue.main.async { [callbacks] in callbacks.onDeviceInfo(info) } }

            var remoteCode = 0
            for mode in Self.remoteModeSequence {
                let r = try? ptp.transact(opCode: Self.opEosSetRemoteMode, params: [mode])
                remoteCode = r?.code ?? 0
                if mode == 0 { Thread.sleep(forTimeInterval: 0.2); continue }
                if remoteCode == 0x2001 { break }
                Thread.sleep(forTimeInterval: 0.3)
            }
            var ev = try? ptp.transact(opCode: Self.opEosSetEventMode, params: [1])
            if ev?.strictlyOk != true {
                Thread.sleep(forTimeInterval: 0.25)
                ev = try? ptp.transact(opCode: Self.opEosSetEventMode, params: [1])
            }
            let eventCode = ev?.code ?? 0
            if Self.shouldRejectHandshake(openOk: open.ok, eventCode: eventCode) {
                emitStatus(SourceStatus(connected: false, message: "\(modelLabel) refused (remote 0x\(String(remoteCode, radix: 16)), event 0x\(String(eventCode, radix: 16)))"))
                ptp.close()
                return
            }

            if eventCode == 0x2001 {
                for _ in 0..<3 {
                    guard let d = try? ptp.transact(opCode: Self.opEosGetEvent), d.strictlyOk, d.data.count >= 64 else { break }
                }
            }

            var evfCode = 0
            for evfVal in Self.evfOutputOrder {
                evfCode = setEosProp(ptp, prop: Self.dpcEvfOutput, value: evfVal)
                if evfCode == 0x2001 { break }
            }
            _ = try? ptp.transact(opCode: Self.opEosInitVf)

            emitStatus(SourceStatus(connected: true, message: "\(modelLabel) Live View…"))
            var lastEvent = Date()
            var emptyTicks = 0
            var lastW = 0
            var lastH = 0

            while isActive() {
                if Date().timeIntervalSince(lastEvent) > 0.25 {
                    lastEvent = Date()
                    _ = try? ptp.transact(opCode: Self.opEosKeepDeviceOn)
                    _ = try? ptp.transact(opCode: Self.opEosGetEvent)
                }

                let t0 = CFAbsoluteTimeGetCurrent()
                let vf = (try? ptp.transact(opCode: Self.opEosGetVf, params: [0x0010_0000])) ?? PtpResult(code: 0, data: Data(), params: [])
                if vf.code == 0x2019 || vf.code == 0xA102 {
                    Thread.sleep(forTimeInterval: 0.09)
                    emptyTicks += 1
                } else if vf.code == 0x2001, let soi = JpegHelpers.findJpegStart(in: vf.data), vf.data.count - soi > 512 {
                    emptyTicks = 0
                    let jpg = vf.data.subdata(in: soi..<vf.data.count)
                    if let img = UIImage(data: jpg) {
                        let ms = Float((CFAbsoluteTimeGetCurrent() - t0) * 1000.0)
                        let w = Int(img.size.width * img.scale)
                        let h = Int(img.size.height * img.scale)
                        DispatchQueue.main.async { [callbacks] in callbacks.onFrame(img, ms) }
                        if w != lastW || h != lastH {
                            lastW = w; lastH = h
                            emitStatus(SourceStatus(connected: true, message: "\(modelLabel) (\(w)x\(h))", width: w, height: h))
                        }
                    }
                    Thread.sleep(forTimeInterval: 0.035)
                } else {
                    emptyTicks += 1
                    Thread.sleep(forTimeInterval: 0.08)
                }

                if emptyTicks == 20 {
                    emitStatus(SourceStatus(connected: true, message: Self.waitingFramesMessage(vfCode: vf.code, vfBytes: vf.data.count, evfCode: evfCode, remoteCode: remoteCode)))
                    for evfVal in Self.evfOutputOrder {
                        evfCode = setEosProp(ptp, prop: Self.dpcEvfOutput, value: evfVal)
                        if evfCode == 0x2001 { break }
                    }
                    _ = try? ptp.transact(opCode: Self.opEosInitVf)
                }
            }
        } catch {
            if isActive() {
                emitStatus(SourceStatus(connected: false, message: "Canon PTP/IP: \(error.localizedDescription)"))
            }
        }
        ptp.close()
    }

    private func setEosProp(_ ptp: PtpIpClient, prop: UInt32, value: UInt32) -> Int {
        var payload = Data()
        payload.appendLE(UInt32(12))
        payload.appendLE(prop)
        payload.appendLE(value)
        return (try? ptp.transact(opCode: Self.opEosSetPropEx, outData: payload).code) ?? 0
    }

    // MARK: - Controls

    func triggerPhotoCapture() {
        worker.async { [weak self] in
            guard let self else { return }
            if self.useCcapi {
                let body = try? JSONSerialization.data(withJSONObject: ["af": true])
                let (c, _) = self.httpSync(method: "POST", urlString: "\(self.ccapiBase)/shooting/control/shutterbutton", jsonBody: body, timeout: 4.0)
                self.notify((200...299).contains(c) ? "Canon shutter OK" : "Canon shutter error (\(c))")
            } else if let p = self.currentPtp() {
                _ = try? p.transact(opCode: Self.opEosReleaseOn, params: [3, 0])
                Thread.sleep(forTimeInterval: 0.15)
                _ = try? p.transact(opCode: Self.opEosReleaseOff, params: [3])
                self.notify("Canon shutter fired")
            }
        }
    }

    func toggleMovieRecording() {
        worker.async { [weak self] in
            guard let self else { return }
            let next = !self.currentCtrl().isRecordingMovie
            if self.useCcapi {
                let body = try? JSONSerialization.data(withJSONObject: ["action": next ? "start" : "stop"])
                let (c, _) = self.httpSync(method: "POST", urlString: "\(self.ccapiBase)/shooting/control/rec", jsonBody: body, timeout: 3.0)
                if (200...299).contains(c) {
                    var st = self.currentCtrl(); st.isRecordingMovie = next; st.isMovieMode = next || st.isMovieMode
                    self.emitCtrl(st)
                } else {
                    self.notify("Switch Canon to Movie mode first (\(c))")
                }
            } else {
                self.notify("REC toggle is supported via CCAPI mode")
            }
        }
    }

    func setMovieMode(_ movie: Bool) {
        worker.async { [weak self] in
            guard let self else { return }
            if self.useCcapi {
                let body = try? JSONSerialization.data(withJSONObject: ["action": movie ? "on" : "off"])
                _ = self.httpSync(method: "POST", urlString: "\(self.ccapiBase)/shooting/control/moviemode", jsonBody: body, timeout: 2.5)
            }
            var st = self.currentCtrl(); st.isMovieMode = movie; self.emitCtrl(st)
        }
    }

    func toggleHostPcMode() {
        notify("Canon keeps body controls unlocked over Wi-Fi")
    }

    func triggerAutofocus(normX: CGFloat?, normY: CGFloat?) {
        worker.async { [weak self] in
            guard let self else { return }
            if self.useCcapi {
                let start = try? JSONSerialization.data(withJSONObject: ["action": "start"])
                let stop = try? JSONSerialization.data(withJSONObject: ["action": "stop"])
                _ = self.httpSync(method: "POST", urlString: "\(self.ccapiBase)/shooting/control/af", jsonBody: start, timeout: 2.0)
                Thread.sleep(forTimeInterval: 0.35)
                _ = self.httpSync(method: "POST", urlString: "\(self.ccapiBase)/shooting/control/af", jsonBody: stop, timeout: 2.0)
            } else if let p = self.currentPtp() {
                _ = try? p.transact(opCode: Self.opEosDoAf)
            }
            self.notify("AF pulsed")
        }
    }

    func driveManualFocus(near: Bool, steps: Int) {
        worker.async { [weak self] in
            guard let self else { return }
            if self.useCcapi {
                let val = near ? (steps > 200 ? "near2" : "near1") : (steps > 200 ? "far2" : "far1")
                let body = try? JSONSerialization.data(withJSONObject: ["value": val])
                _ = self.httpSync(method: "POST", urlString: "\(self.ccapiBase)/shooting/control/drivefocus", jsonBody: body, timeout: 2.0)
            } else if let p = self.currentPtp() {
                let param: UInt32 = near ? 0x0001 : 0x8001
                _ = try? p.transact(opCode: Self.opEosDriveLens, params: [param])
            }
        }
    }

    func stepProperty(_ prop: CameraProp, delta: Int) {
        guard useCcapi, let opts = ccapiOpts[prop.code], !opts.isEmpty else { return }
        let path: String
        switch prop.code {
        case 0x500F: path = "iso"
        case 0x5007: path = "av"
        case 0x500D: path = "tv"
        case 0x5010: path = "exposure"
        case 0x5005: path = "wb"
        default: return
        }
        let idx = max(0, min(opts.count - 1, prop.current + delta))
        let body = try? JSONSerialization.data(withJSONObject: ["value": opts[idx]])
        worker.async { [weak self] in
            guard let self else { return }
            _ = self.httpSync(method: "PUT", urlString: "\(self.ccapiBase)/shooting/settings/\(path)", jsonBody: body, timeout: 2.0)
            self.refreshCcapiProps()
        }
    }

    func refreshProperties() {
        worker.async { [weak self] in
            guard let self, self.useCcapi else { return }
            self.refreshCcapiProps()
        }
    }

    private func httpSync(method: String, urlString: String, jsonBody: Data?, timeout: TimeInterval) -> (Int, Data?) {
        guard let url = URL(string: urlString) else { return (0, nil) }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = method
        if let jsonBody {
            req.httpBody = jsonBody
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let sem = DispatchSemaphore(value: 0)
        var status = 0
        var outData: Data?
        let task = urlSession.dataTask(with: req) { data, resp, _ in
            status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            outData = data
            sem.signal()
        }
        task.resume()
        _ = sem.wait(timeout: .now() + timeout + 0.5)
        return (status, outData)
    }

    private func isActive() -> Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        return active
    }
    private func setActive(_ v: Bool) {
        stateLock.lock(); active = v; stateLock.unlock()
    }
    private func currentPtp() -> PtpIpClient? {
        stateLock.lock(); defer { stateLock.unlock() }
        return ptpClient
    }
    private func currentCtrl() -> CameraControlState {
        stateLock.lock(); defer { stateLock.unlock() }
        return ctrl
    }
    private func emitCtrl(_ next: CameraControlState) {
        stateLock.lock(); ctrl = next; stateLock.unlock()
        DispatchQueue.main.async { [callbacks] in callbacks.onControlState(next) }
    }
    private func emitStatus(_ st: SourceStatus) {
        DispatchQueue.main.async { [callbacks] in callbacks.onStatus(st) }
    }
    private func notify(_ msg: String) {
        DispatchQueue.main.async { [callbacks] in callbacks.onNotify(msg) }
    }
}
