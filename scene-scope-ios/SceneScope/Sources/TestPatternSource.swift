import Foundation
import UIKit

/// Built-in animated SMPTE-style color bar & skin/gray test card so Scene Scope iOS
/// can be verified immediately on iPhone or Simulator without a connected camera.
final class TestPatternSource: CameraSource {
    private var timer: DispatchSourceTimer?
    private var phase: CGFloat = 0

    func start(callbacks: CameraCallbacks) {
        stop()
        callbacks.onControlState(CameraControlState(supported: false))
        callbacks.onStatus(SourceStatus(connected: true, message: "Test Card (640x360)", width: 640, height: 360))

        let queue = DispatchQueue(label: "com.scenephotoclub.scope.testcard", qos: .userInitiated)
        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now(), repeating: .milliseconds(66))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.phase += 0.08
            if self.phase > 1.0 { self.phase -= 1.0 }
            let t0 = CFAbsoluteTimeGetCurrent()
            let img = Self.renderFrame(phase: self.phase)
            let ms = Float((CFAbsoluteTimeGetCurrent() - t0) * 1000.0)
            DispatchQueue.main.async {
                callbacks.onFrame(img, ms)
            }
        }
        timer = t
        t.resume()
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    private static func renderFrame(phase: CGFloat) -> UIImage {
        let size = CGSize(width: 640, height: 360)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            let bars: [UIColor] = [
                UIColor(white: 0.78, alpha: 1),
                UIColor(red: 0.78, green: 0.78, blue: 0.06, alpha: 1),
                UIColor(red: 0.06, green: 0.78, blue: 0.78, alpha: 1),
                UIColor(red: 0.06, green: 0.78, blue: 0.06, alpha: 1),
                UIColor(red: 0.78, green: 0.06, blue: 0.78, alpha: 1),
                UIColor(red: 0.78, green: 0.06, blue: 0.06, alpha: 1),
                UIColor(red: 0.06, green: 0.06, blue: 0.78, alpha: 1)
            ]
            let barW = size.width / CGFloat(bars.count)
            for (i, c) in bars.enumerated() {
                c.setFill()
                cg.fill(CGRect(x: CGFloat(i) * barW, y: 0, width: barW + 1, height: size.height * 0.62))
            }

            // Middle gray 18% band + smooth grayscale ramp for EL Zone / Zebra verification
            UIColor(white: 0.461, alpha: 1).setFill()
            cg.fill(CGRect(x: 0, y: size.height * 0.62, width: size.width, height: size.height * 0.14))

            let steps = 32
            let stepW = size.width / CGFloat(steps)
            for i in 0..<steps {
                let lum = CGFloat(i) / CGFloat(steps - 1)
                UIColor(white: lum, alpha: 1).setFill()
                cg.fill(CGRect(x: CGFloat(i) * stepW, y: size.height * 0.76, width: stepW + 1, height: size.height * 0.24))
            }

            // Moving Scene Orange marker bar so live motion & peaking edges are visible
            let xPos = phase * (size.width - 14)
            UIColor(red: 0.94, green: 0.39, blue: 0.14, alpha: 1).setFill()
            cg.fill(CGRect(x: xPos, y: 0, width: 10, height: size.height))

            // Brand label centered over 18% gray band
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 20, weight: .heavy),
                .foregroundColor: UIColor.white
            ]
            let label = "SCENE SCOPE iOS • Wi-Fi BETA"
            let ts = label.size(withAttributes: attrs)
            label.draw(at: CGPoint(x: (size.width - ts.width) / 2, y: size.height * 0.62 + (size.height * 0.14 - ts.height) / 2), withAttributes: attrs)
        }
    }
}
