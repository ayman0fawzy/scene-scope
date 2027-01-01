import Foundation
import UIKit

/// Sony Wi-Fi Smart Remote HTTP JSON-RPC source (Beta invitation — 192.168.122.1).
/// Parses Sony's exact binary liveview frame stream: 8-byte common header (0xFF, 0x01) +
/// 128-byte payload header (24-bit big-endian jpegSize at bytes 4..6, padding at byte 7).
final class SonyWifiSource: CameraSource {
    static let defaultHost = "192.168.122.1"

    private let host: String
    private let worker = DispatchQueue(label: "com.scenephotoclub.scope.sony", qos: .userInitiated)
    private let lock = NSLock()
    private var active = false
    private var rpcId = 1
    private var endpoint: String?
    private var streamTask: URLSessionDataTask?
    private var callbacks = CameraCallbacks()
    private var ctrl = CameraControlState(supported: true)

    init(host: String = SonyWifiSource.defaultHost) {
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
            self.emitStatus(SourceStatus(connected: false, message: "Probing Sony Wi-Fi Smart Remote (\(self.host))…"))
            guard let ep = self.probeEndpoint() else {
                self.emitStatus(SourceStatus(connected: false, message: "Sony Smart Remote not found on \(self.host) (Beta — open Smart Remote app on camera)"))
                return
            }
            self.endpoint = ep
            _ = self.rpcCall(url: ep, method: "startRecMode", params: [])
            guard let lvRes = self.rpcCall(url: ep, method: "startLiveview", params: []),
                  let results = lvRes["result"] as? [Any],
                  let lvUrl = results.first as? String,
                  lvUrl.hasPrefix("http") else {
                self.emitStatus(SourceStatus(connected: false, message: "Sony connected but startLiveview failed"))
                return
            }
            self.emitStatus(SourceStatus(connected: true, message: "Sony Wi-Fi HTTP Live View (Beta)"))
            self.streamLiveView(urlString: lvUrl)
        }
    }

    func stop() {
        setActive(false)
        lock.lock()
        let task = streamTask
        streamTask = nil
        lock.unlock()
        task?.cancel()
    }

    func triggerPhotoCapture() {
        worker.async { [weak self] in
            guard let self, let ep = self.endpoint else { return }
            _ = self.rpcCall(url: ep, method: "actTakePicture", params: [])
            self.notify("Sony shutter sent")
        }
    }

    func toggleMovieRecording() {
        worker.async { [weak self] in
            guard let self, let ep = self.endpoint else { return }
            let next = !self.ctrl.isRecordingMovie
            _ = self.rpcCall(url: ep, method: next ? "startMovieRec" : "stopMovieRec", params: [])
            self.lock.lock(); self.ctrl.isRecordingMovie = next; let snap = self.ctrl; self.lock.unlock()
            DispatchQueue.main.async { [callbacks] in callbacks.onControlState(snap) }
        }
    }

    private func probeEndpoint() -> String? {
        let candidates = [
            "http://\(host):8080/sony/camera",
            "http://\(host):10000/sony/camera",
            "http://192.168.122.1:8080/sony/camera",
            "http://192.168.122.1:10000/sony/camera"
        ]
        var seen = Set<String>()
        for url in candidates where seen.insert(url).inserted {
            if !isActive() { return nil }
            if let res = rpcCall(url: url, method: "getAvailableApiList", params: [], timeout: 1.5), res["result"] != nil {
                return url
            }
        }
        return nil
    }

    private func streamLiveView(urlString: String) {
        guard let url = URL(string: urlString) else { return }
        let parser = SonyLiveViewStreamDelegate(
            isActive: { [weak self] in self?.isActive() ?? false },
            onJpeg: { [weak self] jpg in
                guard let self, let img = UIImage(data: jpg) else { return }
                DispatchQueue.main.async { [callbacks = self.callbacks] in
                    callbacks.onFrame(img, 0)
                }
            }
        )
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 6.0
        let session = URLSession(configuration: cfg, delegate: parser, delegateQueue: nil)
        let task = session.dataTask(with: url)
        lock.lock(); streamTask = task; lock.unlock()
        task.resume()
    }

    private func rpcCall(url: String, method: String, params: [Any], timeout: TimeInterval = 2.5) -> [String: Any]? {
        guard let u = URL(string: url) else { return nil }
        lock.lock(); let id = rpcId; rpcId += 1; lock.unlock()
        let payload: [String: Any] = ["method": method, "params": params, "id": id, "version": "1.0"]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
        var req = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let sem = DispatchSemaphore(value: 0)
        var out: [String: Any]?
        URLSession.shared.dataTask(with: req) { data, _, _ in
            if let data { out = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + timeout + 0.5)
        return out
    }

    private func isActive() -> Bool { lock.lock(); defer { lock.unlock() }; return active }
    private func setActive(_ v: Bool) { lock.lock(); active = v; lock.unlock() }
    private func emitStatus(_ st: SourceStatus) { DispatchQueue.main.async { [callbacks] in callbacks.onStatus(st) } }
    private func emitCtrl(_ c: CameraControlState) { DispatchQueue.main.async { [callbacks] in callbacks.onControlState(c) } }
    private func notify(_ msg: String) { DispatchQueue.main.async { [callbacks] in callbacks.onNotify(msg) } }
}

private final class SonyLiveViewStreamDelegate: NSObject, URLSessionDataDelegate {
    private let isActive: () -> Bool
    private let onJpeg: (Data) -> Void
    private var buffer = Data()

    init(isActive: @escaping () -> Bool, onJpeg: @escaping (Data) -> Void) {
        self.isActive = isActive
        self.onJpeg = onJpeg
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard isActive() else {
            dataTask.cancel()
            return
        }
        buffer.append(data)
        parseFrames()
    }

    private func parseFrames() {
        while buffer.count >= 8 + 128 {
            let bytes = [UInt8](buffer)
            guard let magicIdx = bytes.firstIndex(of: 0xFF) else {
                buffer.removeAll()
                return
            }
            if magicIdx > 0 {
                buffer.removeFirst(magicIdx)
                continue
            }
            guard bytes.count >= 136 else { return }
            let payloadType = bytes[1]
            let jpegSize = (Int(bytes[12]) << 16) | (Int(bytes[13]) << 8) | Int(bytes[14])
            let padSize = Int(bytes[15])
            guard jpegSize > 0, jpegSize <= 8 * 1024 * 1024 else {
                buffer.removeFirst(1)
                continue
            }
            let total = 136 + jpegSize + padSize
            guard bytes.count >= total else { return }
            if payloadType == 0x01 {
                let jpg = Data(bytes[136..<(136 + jpegSize)])
                onJpeg(jpg)
            }
            buffer.removeFirst(total)
        }
    }
}
