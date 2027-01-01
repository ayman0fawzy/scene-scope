import SwiftUI

struct HistogramWidgetView: View {
    let scope: ScopeData

    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            let count = scope.lumaHist.count
            guard count > 1 else { return }

            func drawCurve(_ values: [Float], color: Color, fill: Bool) {
                var path = Path()
                path.move(to: CGPoint(x: 0, y: h))
                for i in 0..<count {
                    let x = CGFloat(i) / CGFloat(count - 1) * w
                    let y = h - CGFloat(min(1, max(0, values[i]))) * (h - 4)
                    path.addLine(to: CGPoint(x: x, y: y))
                }
                path.addLine(to: CGPoint(x: w, y: h))
                path.closeSubpath()
                if fill {
                    ctx.fill(path, with: .color(color.opacity(0.28)))
                }
                ctx.stroke(path, with: .color(color.opacity(0.9)), lineWidth: 1.0)
            }

            drawCurve(scope.redHist, color: .red, fill: false)
            drawCurve(scope.greenHist, color: .green, fill: false)
            drawCurve(scope.blueHist, color: .cyan, fill: false)
            drawCurve(scope.lumaHist, color: .white, fill: true)
        }
        .frame(width: 118, height: 58)
        .padding(5)
        .background(SceneColors.panelScrim)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(SceneColors.pureWhite.opacity(0.18), lineWidth: 1))
        .cornerRadius(8)
        .overlay(alignment: .topLeading) {
            Text("HIST")
                .font(.system(size: 7, weight: .bold))
                .foregroundColor(SceneColors.mutedWhite)
                .padding(.leading, 6)
                .padding(.top, 3)
        }
    }
}

struct WaveformWidgetView: View {
    let scope: ScopeData

    var body: some View {
        Canvas { ctx, size in
            let cols = scope.waveformCols.count
            guard cols > 0, let rows = scope.waveformCols.first?.count, rows > 0 else { return }
            let cw = size.width / CGFloat(cols)
            let ch = size.height / CGFloat(rows)

            for line in [0.25, 0.5, 0.75] {
                let y = size.height * (1.0 - CGFloat(line))
                var p = Path()
                p.move(to: CGPoint(x: 0, y: y))
                p.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(p, with: .color(.white.opacity(0.12)), lineWidth: 0.5)
            }

            for c in 0..<cols {
                for r in 0..<rows {
                    let v = scope.waveformCols[c][r]
                    guard v > 0.08 else { continue }
                    let rect = CGRect(
                        x: CGFloat(c) * cw,
                        y: size.height - CGFloat(r + 1) * ch,
                        width: cw + 0.5,
                        height: ch + 0.5
                    )
                    ctx.fill(Path(rect), with: .color(SceneColors.signalGreen.opacity(Double(min(1, v * 0.95)))))
                }
            }
        }
        .frame(width: 118, height: 58)
        .padding(5)
        .background(SceneColors.panelScrim)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(SceneColors.pureWhite.opacity(0.18), lineWidth: 1))
        .cornerRadius(8)
        .overlay(alignment: .topLeading) {
            Text("WFM")
                .font(.system(size: 7, weight: .bold))
                .foregroundColor(SceneColors.mutedWhite)
                .padding(.leading, 6)
                .padding(.top, 3)
        }
    }
}

struct VectorscopeWidgetView: View {
    let scope: ScopeData

    var body: some View {
        Canvas { ctx, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let rad = min(size.width, size.height) * 0.44
            ctx.stroke(Path(ellipseIn: CGRect(x: center.x - rad, y: center.y - rad, width: rad * 2, height: rad * 2)),
                       with: .color(.white.opacity(0.2)), lineWidth: 0.8)
            var cross = Path()
            cross.move(to: CGPoint(x: center.x - rad, y: center.y))
            cross.addLine(to: CGPoint(x: center.x + rad, y: center.y))
            cross.move(to: CGPoint(x: center.x, y: center.y - rad))
            cross.addLine(to: CGPoint(x: center.x, y: center.y + rad))
            ctx.stroke(cross, with: .color(.white.opacity(0.12)), lineWidth: 0.5)

            for (cb, cr) in scope.vectorPoints {
                let x = center.x + CGFloat(cb) * rad
                let y = center.y - CGFloat(cr) * rad
                ctx.fill(Path(CGRect(x: x - 0.8, y: y - 0.8, width: 1.6, height: 1.6)),
                         with: .color(SceneColors.sceneOrange.opacity(0.65)))
            }
        }
        .frame(width: 68, height: 68)
        .padding(4)
        .background(SceneColors.panelScrim)
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(SceneColors.pureWhite.opacity(0.18), lineWidth: 1))
        .cornerRadius(8)
    }
}

struct SpotMeterBadgeView: View {
    let scope: ScopeData

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(SceneColors.sceneOrange)
                .frame(width: 6, height: 6)
            Text(String(format: "%.0f IRE  •  %+.1f EV", scope.centerIre, scope.centerEv))
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(SceneColors.pureWhite)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(SceneColors.panelScrim)
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(SceneColors.pureWhite.opacity(0.18), lineWidth: 1))
        .cornerRadius(10)
    }
}

struct FalseColorLegendView: View {
    let mode: FalseColorMode

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(mode == .elZone ? "EL EV" : "IRE")
                .font(.system(size: 7, weight: .heavy))
                .foregroundColor(SceneColors.mutedWhite)
            let bands: [(Color, String)] = mode == .elZone
                ? [(.red, "+2.5"), (.yellow, "+1.8"), (.pink, "+1.0"), (.gray, "0 (18%)"), (.cyan, "-1.0"), (.blue, "-3.0"), (.purple, "-5")]
                : [(.red, "95+"), (.yellow, "88"), (.pink, "58"), (.gray, "50"), (.green, "40"), (.blue, "10"), (.purple, "<4")]
            ForEach(bands, id: \.1) { color, label in
                HStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 10, height: 7)
                    Text(label)
                        .font(.system(size: 7, weight: .bold, design: .monospaced))
                        .foregroundColor(SceneColors.pureWhite)
                }
            }
        }
        .padding(6)
        .background(SceneColors.panelScrim)
        .cornerRadius(8)
    }
}
