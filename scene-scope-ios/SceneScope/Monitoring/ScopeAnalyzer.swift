import CoreGraphics
import Foundation
import UIKit

enum ScopeAnalyzer {
    /// Rec.709 / sRGB EV relative to 18% middle gray (used for EL Zone & Spot Meter).
    static func rec709Ev(luma: Float) -> Float {
        let y = max(0.0, min(1.0, luma))
        let lin: Float = y <= 0.04045 ? (y / 12.92) : pow((y + 0.055) / 1.055, 2.4)
        return log2(max(lin, 0.0001) / 0.18)
    }

    static func analyze(image: UIImage) -> ScopeData {
        guard let cg = image.cgImage else { return ScopeData() }
        let w = 96
        let h = 54
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &rgba,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return ScopeData() }
        ctx.interpolationQuality = .low
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

        let bins = 64
        var rh = [Float](repeating: 0, count: bins)
        var gh = [Float](repeating: 0, count: bins)
        var bh = [Float](repeating: 0, count: bins)
        var lh = [Float](repeating: 0, count: bins)

        let wfCols = 48
        let wfRows = 24
        var wf = Array(repeating: Array(repeating: Float(0), count: wfRows), count: wfCols)
        var vecPoints: [(Float, Float)] = []
        vecPoints.reserveCapacity(400)

        var centerSum: Float = 0
        var centerCount = 0

        for y in 0..<h {
            for x in 0..<w {
                let idx = (y * w + x) * 4
                let r = Float(rgba[idx]) / 255.0
                let g = Float(rgba[idx + 1]) / 255.0
                let b = Float(rgba[idx + 2]) / 255.0
                let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b

                rh[min(bins - 1, Int(r * Float(bins - 1)))] += 1
                gh[min(bins - 1, Int(g * Float(bins - 1)))] += 1
                bh[min(bins - 1, Int(b * Float(bins - 1)))] += 1
                lh[min(bins - 1, Int(luma * Float(bins - 1)))] += 1

                let wc = min(wfCols - 1, (x * wfCols) / w)
                let wr = min(wfRows - 1, Int(luma * Float(wfRows - 1)))
                wf[wc][wr] += 1

                if x % 3 == 0 && y % 4 == 0 {
                    let cb = -0.168736 * r - 0.331264 * g + 0.5 * b
                    let cr = 0.5 * r - 0.418688 * g - 0.081312 * b
                    vecPoints.append((cb * 2.0, cr * 2.0))
                }

                if abs(x - w / 2) <= 3 && abs(y - h / 2) <= 3 {
                    centerSum += luma
                    centerCount += 1
                }
            }
        }

        let maxHist = max(1.0, max(lh.max() ?? 1, max(rh.max() ?? 1, max(gh.max() ?? 1, bh.max() ?? 1))))
        for i in 0..<bins {
            rh[i] /= maxHist
            gh[i] /= maxHist
            bh[i] /= maxHist
            lh[i] /= maxHist
        }

        var maxWf: Float = 1.0
        for c in 0..<wfCols {
            for r in 0..<wfRows {
                if wf[c][r] > maxWf { maxWf = wf[c][r] }
            }
        }
        for c in 0..<wfCols {
            for r in 0..<wfRows {
                wf[c][r] = min(1.0, sqrt(wf[c][r] / maxWf))
            }
        }

        let centerLuma = centerCount > 0 ? (centerSum / Float(centerCount)) : 0.5
        return ScopeData(
            lumaHist: lh,
            redHist: rh,
            greenHist: gh,
            blueHist: bh,
            waveformCols: wf,
            vectorPoints: vecPoints,
            centerIre: centerLuma * 100.0,
            centerEv: rec709Ev(luma: centerLuma)
        )
    }

    /// Applies lightweight real-time False Color / EL Zone, Zebra, and Sobel Focus Peaking
    /// onto a monitor-resolution buffer when any overlay effect is toggled ON.
    static func applyEffects(
        image: UIImage,
        falseColor: FalseColorMode,
        zebra: Bool,
        zebraThreshold: Float,
        peaking: Bool,
        peakingColor: PeakingColor,
        peakingSensitivity: Float
    ) -> UIImage {
        guard falseColor != .off || zebra || peaking else { return image }
        guard let cg = image.cgImage else { return image }

        let srcW = cg.width
        let srcH = cg.height
        let scale = min(1.0, 480.0 / CGFloat(max(srcW, srcH)))
        let w = max(64, Int(CGFloat(srcW) * scale))
        let h = max(36, Int(CGFloat(srcH) * scale))

        var px = [UInt8](repeating: 0, count: w * h * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &px,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return image }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

        var lumaBuf: [Float]? = nil
        if peaking {
            var lb = [Float](repeating: 0, count: w * h)
            for i in 0..<(w * h) {
                let p = i * 4
                lb[i] = (0.2126 * Float(px[p]) + 0.7152 * Float(px[p + 1]) + 0.0722 * Float(px[p + 2])) / 255.0
            }
            lumaBuf = lb
        }

        let peakThresh = max(0.08, 0.85 - peakingSensitivity * 0.70)
        let (pr, pg, pb) = peakingColor.rgb

        for y in 0..<h {
            for x in 0..<w {
                let p = (y * w + x) * 4
                let r = Float(px[p]) / 255.0
                let g = Float(px[p + 1]) / 255.0
                let b = Float(px[p + 2]) / 255.0
                let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b

                if falseColor == .classic {
                    let c = classicFalseColor(luma: luma)
                    px[p] = c.0; px[p + 1] = c.1; px[p + 2] = c.2
                } else if falseColor == .elZone {
                    let c = elZoneColor(ev: rec709Ev(luma: luma))
                    px[p] = c.0; px[p + 1] = c.1; px[p + 2] = c.2
                }

                if zebra && luma >= zebraThreshold && ((x + y) / 4) % 2 == 0 {
                    px[p] = 255; px[p + 1] = 240; px[p + 2] = 60
                }

                if let lb = lumaBuf, x > 0, y > 0, x < w - 1, y < h - 1 {
                    let gx = -lb[(y - 1) * w + (x - 1)] + lb[(y - 1) * w + (x + 1)]
                        - 2 * lb[y * w + (x - 1)] + 2 * lb[y * w + (x + 1)]
                        - lb[(y + 1) * w + (x - 1)] + lb[(y + 1) * w + (x + 1)]
                    let gy = -lb[(y - 1) * w + (x - 1)] - 2 * lb[(y - 1) * w + x] - lb[(y - 1) * w + (x + 1)]
                        + lb[(y + 1) * w + (x - 1)] + 2 * lb[(y + 1) * w + x] + lb[(y + 1) * w + (x + 1)]
                    let mag = abs(gx) + abs(gy)
                    if mag > peakThresh {
                        px[p] = pr; px[p + 1] = pg; px[p + 2] = pb
                    }
                }
            }
        }

        guard let outCg = ctx.makeImage() else { return image }
        return UIImage(cgImage: outCg)
    }

    private static func classicFalseColor(luma: Float) -> (UInt8, UInt8, UInt8) {
        switch luma {
        case ..<0.04: return (120, 0, 180)
        case ..<0.12: return (30, 80, 220)
        case ..<0.38: return (90, 90, 95)
        case ..<0.45: return (40, 200, 90)
        case ..<0.55: return (120, 120, 125)
        case ..<0.62: return (255, 140, 170)
        case ..<0.85: return (165, 165, 170)
        case ..<0.95: return (250, 210, 40)
        default: return (240, 40, 40)
        }
    }

    private static func elZoneColor(ev: Float) -> (UInt8, UInt8, UInt8) {
        switch ev {
        case ..<(-4.0): return (110, 0, 175)
        case ..<(-2.0): return (30, 90, 235)
        case ..<(-0.5): return (60, 195, 220)
        case ..<0.5: return (128, 128, 128) // 18% Middle Gray
        case ..<1.5: return (245, 145, 175) // Skin Zone +1 EV
        case ..<2.3: return (245, 205, 50)
        default: return (240, 45, 45)
        }
    }
}
