import SwiftUI

struct FrameGuidesView: View {
    let aspectGuide: AspectGuide
    let gridMode: GridMode
    let dualFormat: Bool
    let showSpotCross: Bool

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let ratio = aspectGuide.ratio {
                    let frame = fittedRect(in: geo.size, ratio: ratio)
                    Path { p in
                        p.addRect(CGRect(origin: .zero, size: geo.size))
                        p.addRect(frame)
                    }
                    .fill(Color.black.opacity(0.5), style: FillStyle(eoFill: true))
                    Rectangle()
                        .stroke(SceneColors.pureWhite.opacity(0.7), lineWidth: 1)
                        .frame(width: frame.width, height: frame.height)
                        .position(x: frame.midX, y: frame.midY)
                }

                if dualFormat {
                    let r169 = fittedRect(in: geo.size, ratio: 16.0 / 9.0)
                    let r916 = fittedRect(in: geo.size, ratio: 9.0 / 16.0)
                    Rectangle()
                        .stroke(SceneColors.pureWhite.opacity(0.65), lineWidth: 1)
                        .frame(width: r169.width, height: r169.height)
                        .position(x: r169.midX, y: r169.midY)
                    Rectangle()
                        .stroke(SceneColors.sceneOrange.opacity(0.9), lineWidth: 1.5)
                        .frame(width: r916.width, height: r916.height)
                        .position(x: r916.midX, y: r916.midY)
                }

                if gridMode != .off {
                    Canvas { ctx, size in
                        var path = Path()
                        switch gridMode {
                        case .thirds:
                            for f in [1.0 / 3.0, 2.0 / 3.0] {
                                path.move(to: CGPoint(x: size.width * f, y: 0))
                                path.addLine(to: CGPoint(x: size.width * f, y: size.height))
                                path.move(to: CGPoint(x: 0, y: size.height * f))
                                path.addLine(to: CGPoint(x: size.width, y: size.height * f))
                            }
                        case .center:
                            path.move(to: CGPoint(x: size.width / 2 - 14, y: size.height / 2))
                            path.addLine(to: CGPoint(x: size.width / 2 + 14, y: size.height / 2))
                            path.move(to: CGPoint(x: size.width / 2, y: size.height / 2 - 14))
                            path.addLine(to: CGPoint(x: size.width / 2, y: size.height / 2 + 14))
                        case .diagonals:
                            path.move(to: .zero)
                            path.addLine(to: CGPoint(x: size.width, y: size.height))
                            path.move(to: CGPoint(x: size.width, y: 0))
                            path.addLine(to: CGPoint(x: 0, y: size.height))
                        case .off:
                            break
                        }
                        ctx.stroke(path, with: .color(.white.opacity(0.35)), lineWidth: 0.9)
                    }
                }

                if showSpotCross {
                    Circle()
                        .stroke(SceneColors.sceneOrange.opacity(0.9), lineWidth: 1.5)
                        .frame(width: 16, height: 16)
                        .position(x: geo.size.width / 2, y: geo.size.height / 2)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func fittedRect(in size: CGSize, ratio: Double) -> CGRect {
        let containerRatio = Double(size.width / max(1, size.height))
        let w: CGFloat
        let h: CGFloat
        if containerRatio > ratio {
            h = size.height
            w = h * CGFloat(ratio)
        } else {
            w = size.width
            h = w / CGFloat(ratio)
        }
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }
}
