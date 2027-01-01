import Foundation
import UIKit

struct SourceStatus {
    let connected: Bool
    let message: String
    let width: Int
    let height: Int

    init(connected: Bool, message: String, width: Int = 0, height: Int = 0) {
        self.connected = connected
        self.message = message
        self.width = width
        self.height = height
    }
}

struct CameraCallbacks {
    var onStatus: (SourceStatus) -> Void = { _ in }
    var onFrame: (UIImage, Float) -> Void = { _, _ in }
    var onControlState: (CameraControlState) -> Void = { _ in }
    var onDeviceInfo: (PtpDeviceInfo) -> Void = { _ in }
    var onNotify: (String) -> Void = { _ in }
}

protocol CameraSource: AnyObject {
    func start(callbacks: CameraCallbacks)
    func stop()
    func triggerPhotoCapture()
    func toggleMovieRecording()
    func setMovieMode(_ movie: Bool)
    func toggleHostPcMode()
    func triggerAutofocus(normX: CGFloat?, normY: CGFloat?)
    func driveManualFocus(near: Bool, steps: Int)
    func stepProperty(_ prop: CameraProp, delta: Int)
    func refreshProperties()
}

extension CameraSource {
    func triggerPhotoCapture() {}
    func toggleMovieRecording() {}
    func setMovieMode(_ movie: Bool) {}
    func toggleHostPcMode() {}
    func triggerAutofocus(normX: CGFloat?, normY: CGFloat?) {}
    func driveManualFocus(near: Bool, steps: Int) {}
    func stepProperty(_ prop: CameraProp, delta: Int) {}
    func refreshProperties() {}
}

enum JpegHelpers {
    /// Fast-path JPEG SOI extractor matching Android NikonPtpipSource (1024B Gen3, 512B Gen1/DSLR, scan 2048B).
    static func findJpegStart(in data: Data) -> Int? {
        let bytes = [UInt8](data)
        guard bytes.count >= 3 else { return nil }
        if bytes.count > 1026 && bytes[1024] == 0xFF && bytes[1025] == 0xD8 {
            return 1024
        }
        if bytes.count > 514 && bytes[512] == 0xFF && bytes[513] == 0xD8 {
            return 512
        }
        let limit = min(bytes.count - 3, 2048)
        for i in 0...limit {
            if bytes[i] == 0xFF && bytes[i + 1] == 0xD8 && bytes[i + 2] == 0xFF {
                return i
            }
        }
        return nil
    }
}
