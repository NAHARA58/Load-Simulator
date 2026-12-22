import SwiftUI
import SceneKit

enum CargoPattern: String, Codable, CaseIterable {
    case stripe, border, check, triangle, honeycomb

    var title: String {
        switch self {
        case .stripe: return tr("ストライプ", "Stripes")
        case .border: return tr("ボーダー", "Horizontal")
        case .check: return tr("チェック", "Grid")
        case .triangle: return tr("三角", "Triangles")
        case .honeycomb: return tr("ハニカム", "Honeycomb")
        }
    }

    // 正六角形の一辺を1とし、隣の列を半段ずらす。共有辺は一度だけ描く。
    var period: CGSize {
        switch self {
        case .honeycomb: return CGSize(width: 3, height: sqrt(3.0))
        case .triangle: return CGSize(width: 2, height: 2 * sqrt(3.0))
        default: return CGSize(width: 1.6, height: 1.6)
        }
    }

    func lines(_ line: (CGFloat, CGFloat, CGFloat, CGFloat) -> Void) {
        let h = CGFloat(3).squareRoot() / 2
        switch self {
        case .honeycomb:
            for i in -1...2 {
                let x = CGFloat(i) * 1.5
                for j in -1...1 {
                    let y = CGFloat(2*j + (i & 1)) * h
                    line(x-1, y, x-0.5, y-h)
                    line(x-0.5, y-h, x+0.5, y-h)
                    line(x+0.5, y-h, x+1, y)
                }
            }
        case .triangle:
            for j in -1...2 {
                let y = CGFloat(j) * 2*h
                line(-1, y, 3, y)
                for i in -1...1 {
                    let x = CGFloat(2*i + (j & 1))
                    line(x, y, x-1, y+2*h)
                    line(x, y, x+1, y+2*h)
                }
            }
        default:
            if self != .border { line(0.8, -1, 0.8, 2) }
            if self != .stripe { line(-1, 0.8, 2, 0.8) }
        }
    }

    // 設定画面とPDFの色見本で同じ線を使い、PDFでは拡大しても鮮明なパスで描く。
    func path(in size: CGSize, unit: CGFloat) -> Path {
        let step = CGSize(width: period.width * unit, height: period.height * unit)
        var path = Path()
        for x in stride(from: CGFloat.zero, to: size.width, by: step.width) {
            for y in stride(from: CGFloat.zero, to: size.height, by: step.height) {
                lines { a, b, c, d in
                    path.move(to: CGPoint(x: x+a*unit, y: y+b*unit))
                    path.addLine(to: CGPoint(x: x+c*unit, y: y+d*unit))
                }
            }
        }
        return path
    }

    var preview: some View {
        Canvas { ctx, size in
            let path = self.path(in: size, unit: 10)
            ctx.stroke(path, with: .color(Color(white: 0.43)), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
        }
    }

    @MainActor func tile(_ color: UIColor) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: 128, height: 128)
        return UIGraphicsImageRenderer(size: size, format: format).image { renderer in
            color.setFill()
            renderer.fill(CGRect(origin: .zero, size: size))
            let ctx = renderer.cgContext
            ctx.scaleBy(x: size.width / period.width, y: size.height / period.height)
            ctx.setStrokeColor(UIColor(white: 0.43, alpha: 1).cgColor)
            ctx.setLineWidth(0.13)
            ctx.setLineCap(.round)
            lines { x, y, u, v in
                ctx.move(to: CGPoint(x: x, y: y))
                ctx.addLine(to: CGPoint(x: u, y: v))
            }
            ctx.strokePath()
        }
    }
}

struct CargoPatternPicker: View {
    @Binding var cargo: CargoType
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("模様", "Pattern"))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 12) {
                ForEach([nil] + CargoPattern.allCases.map(Optional.some), id: \.self) { pattern in
                    let selected = cargo.pattern == pattern
                    Button { cargo.pattern = pattern } label: {
                        VStack(spacing: 4) {
                            cargo.color
                                .overlay {
                                    if let pattern {
                                        pattern.preview
                                    }
                                }
                                .frame(height: 54)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                                .overlay {
                                    if selected {
                                        RoundedRectangle(cornerRadius: 10).strokeBorder(Theme.accent, lineWidth: 3)
                                    }
                                }
                                .overlay(alignment: .topTrailing) {
                                    if selected {
                                        Image(systemName: "checkmark.circle.fill")
                                            .symbolRenderingMode(.palette).foregroundStyle(.white, Theme.accent)
                                            .padding(3)
                                    }
                                }
                            Text(pattern?.title ?? tr("なし", "None"))
                                .font(.caption).lineLimit(1).minimumScaleFactor(0.7)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }.padding(.vertical, 4)
    }
}

/// 同一荷物の各面で画像を共有し、実寸に合わせて繰り返し数だけを変える。
@MainActor
struct PatternPaint {
    let image: UIImage
    let period: CGSize
    let unit: CGFloat

    init?(_ pattern: CargoPattern?, color: UIColor, span: CGFloat) {
        guard let pattern else { return nil }
        image = pattern.tile(color)
        period = pattern.period
        unit = max(span / 10, 0.000001)
    }

    func apply(_ g: SCNGeometry, base: SCNMaterial, scale: SIMD3<Double> = SIMD3(repeating: 1)) {
        func face(_ width: CGFloat, _ height: CGFloat, wrap: Bool = false) -> SCNMaterial {
            let m = (base.copy() as? SCNMaterial) ?? SCNMaterial()
            let d = m.diffuse
            d.contents = image
            d.wrapS = .repeat
            d.wrapT = .repeat
            d.mipFilter = .linear
            d.maxAnisotropy = 8
            let u = width / (unit * period.width)
            let repeats = wrap ? max(1, u.rounded()) : u
            let v = wrap ? repeats * height * period.width / (width * period.height)
                         : height / (unit * period.height)
            d.contentsTransform = SCNMatrix4MakeScale(Float(repeats), Float(v), 1)
            return m
        }
        let x = CGFloat(scale.x), y = CGFloat(scale.y), z = CGFloat(scale.z)
        if let box = g as? SCNBox {
            let w = box.width*x, h = box.height*y, l = box.length*z
            let front = face(w,h), side = face(l,h), top = face(w,l)
            g.materials = [front, side, front, side, top, top]
        } else if let cylinder = g as? SCNCylinder {
            let diameter = cylinder.radius * 2*x
            let cap = face(diameter, diameter)
            g.materials = [face(.pi * diameter, cylinder.height*y, wrap: true), cap, cap]
        } else if g.name == "sack" {
            g.materials = [face(x, .pi * (y+z)/2)]
        } else {
            let bounds = g.boundingBox
            let diameter = CGFloat(bounds.max.x - bounds.min.x)*x
            let height = CGFloat(bounds.max.y - bounds.min.y)*y
            g.materials = [face(.pi * diameter, height, wrap: true), face(diameter, diameter)]
        }
    }
}
