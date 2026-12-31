import UIKit

/// 荷重分布図：輸送機器を上から見て、床にかかる重さを色で表し、重心に丸を付ける。
/// 画面・PDF・Excel で同じ絵を使う。左が奥、右が扉側。
struct LoadMap {
    private static let columns = 60
    private let rows: Int
    /// 升目ごとの重さ（一番重い升目を 1 とした割合）
    private let cells: [Double]
    private let container: ContainerSpec
    /// 重心の位置（奥・幅方向の 0〜1）。荷物がなければ nil
    let center: SIMD2<Double>?
    /// 荷物は積んであるか
    private let loaded: Bool
    /// 重さが未入力（0kg）のため、図に入っていない荷物があるか
    private let unweighed: Bool

    init(container c: ContainerSpec, placed: [Placed], types: [UUID: CargoType]) {
        container = c
        let nx = Self.columns
        let ny = min(nx, max(8, Int((Double(nx) * c.widthMM / max(1, c.lengthMM)).rounded())))
        rows = ny
        let sx = max(1, c.lengthMM) / Double(nx), sy = max(1, c.widthMM) / Double(ny)
        var grid = [Double](repeating: 0, count: nx * ny)
        var total = 0.0, momentX = 0.0, momentY = 0.0
        for p in placed where !p.outside {
            guard let kg = types[p.typeID]?.weightKg, kg > 0, p.dx > 0, p.dy > 0 else { continue }
            total += kg
            momentX += kg * (p.x + p.dx / 2)
            momentY += kg * (p.y + p.dy / 2)
            // 底面がかかる升目に、面積の割合で重さを配る
            let x0 = min(nx - 1, max(0, Int(p.x / sx))), x1 = min(nx - 1, max(0, Int(p.maxX / sx)))
            let y0 = min(ny - 1, max(0, Int(p.y / sy))), y1 = min(ny - 1, max(0, Int(p.maxY / sy)))
            for i in x0...max(x0, x1) {
                let wx = min(p.maxX, Double(i + 1) * sx) - max(p.x, Double(i) * sx)
                guard wx > 0 else { continue }
                for j in y0...max(y0, y1) {
                    let wy = min(p.maxY, Double(j + 1) * sy) - max(p.y, Double(j) * sy)
                    if wy > 0 { grid[j * nx + i] += kg * wx * wy / (p.dx * p.dy) }
                }
            }
        }
        // 荷物の境目がなだらかにつながるようにぼかす
        for _ in 0..<2 {
            var next = grid
            for j in 0..<ny {
                for i in 0..<nx {
                    var sum = 0.0, n = 0.0
                    for v in max(0, j - 1)...min(ny - 1, j + 1) {
                        for u in max(0, i - 1)...min(nx - 1, i + 1) { sum += grid[v * nx + u]; n += 1 }
                    }
                    next[j * nx + i] = sum / n
                }
            }
            grid = next
        }
        let peak = grid.max() ?? 0
        let inside = placed.filter { !$0.outside }
        loaded = !inside.isEmpty
        unweighed = inside.contains { (types[$0.typeID]?.weightKg ?? 0) <= 0 }
        cells = peak > 0 ? grid.map { $0 / peak } : grid
        center = total > 0 && c.lengthMM > 0 && c.widthMM > 0
            ? SIMD2(momentX / total / c.lengthMM, momentY / total / c.widthMM) : nil
    }

    static var title: String { tr("荷重分布図", "Load distribution") }

    /// 重心が真ん中からどれだけずれているか（奥行き・幅に対する割合）
    var note: String {
        guard let center else {
            return loaded ? tr("重さが未入力のため表示できません", "Enter cargo weights to see this map") : tr("荷物がありません", "No cargo")
        }
        let x = Fmt.pct(abs(center.x - 0.5)), y = Fmt.pct(abs(center.y - 0.5))
        return tr("重心のずれ：前後 \(x)・左右 \(y)", "Off center: length \(x), width \(y)")
    }

    /// 一部の荷物だけ重さが未入力のときの断り書き
    var missingNote: String? {
        guard center != nil, unweighed else { return nil }
        return tr("重さが未入力の荷物は含まれていません", "Cargo without a weight is not included")
    }

    /// 縦横の比率を保って maxSize に収まる枠と、奥・扉側の文字を含む絵の大きさ
    static func layout(_ c: ContainerSpec, maxSize: CGSize) -> (map: CGRect, size: CGSize) {
        let side: CGFloat = c.category != .pallet ? 32 : 1
        let ratio = CGFloat(max(1, c.lengthMM) / max(1, c.widthMM))
        let height = min(maxSize.height - 2, (maxSize.width - side * 2) / ratio)
        let map = CGRect(x: side, y: 1, width: height * ratio, height: height)
        return (map, CGSize(width: map.width + side * 2, height: height + 2))
    }

    static func drawEnds(_ c: ContainerSpec, _ map: CGRect) {
        guard c.category != .pallet else { return }
        label(tr("奥", "Front"), in: CGRect(x: 0, y: map.midY - 7, width: map.minX - 3, height: 14), .right)
        label(tr("扉側", "Door"), in: CGRect(x: map.maxX + 3, y: map.midY - 7, width: map.minX - 3, height: 14), .left)
    }

    /// 縦横の比率を保って maxSize に収まる絵
    func image(maxSize: CGSize, scale: CGFloat = 3) -> UIImage {
        let (map, size) = Self.layout(container, maxSize: maxSize)
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            let frame = UIBezierPath(roundedRect: map, cornerRadius: 5)
            cg.saveGState()
            frame.addClip()
            cg.interpolationQuality = .high
            heat()?.draw(in: map)
            // 真ん中の目印
            cg.setStrokeColor(UIColor(white: 0.25, alpha: 0.45).cgColor)
            cg.setLineWidth(1)
            cg.setLineDash(phase: 0, lengths: [4, 3])
            cg.move(to: CGPoint(x: map.midX, y: map.minY)); cg.addLine(to: CGPoint(x: map.midX, y: map.maxY))
            cg.move(to: CGPoint(x: map.minX, y: map.midY)); cg.addLine(to: CGPoint(x: map.maxX, y: map.midY))
            cg.strokePath()
            cg.restoreGState()
            UIColor(white: 0.55, alpha: 1).setStroke()
            frame.lineWidth = 1
            frame.stroke()
            if let center {
                let at = CGPoint(x: map.minX + map.width * CGFloat(center.x), y: map.minY + map.height * CGFloat(center.y))
                UIColor.white.setFill()
                UIBezierPath(ovalIn: CGRect(x: at.x - 6.5, y: at.y - 6.5, width: 13, height: 13)).fill()
                UIColor(red: 0.10, green: 0.16, blue: 0.27, alpha: 1).setFill()
                UIBezierPath(ovalIn: CGRect(x: at.x - 4.5, y: at.y - 4.5, width: 9, height: 9)).fill()
            }
            Self.drawEnds(container, map)
        }
    }

    private static func label(_ text: String, in rect: CGRect, _ alignment: NSTextAlignment) {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        (text as NSString).draw(in: rect, withAttributes: [
            .font: UIFont.systemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: UIColor(white: 0.35, alpha: 1), .paragraphStyle: style
        ])
    }

    /// 軽い所は薄い黄色、重い所は赤
    private func heat() -> UIImage? {
        let stops: [(Double, SIMD3<Double>)] = [
            (0, [0.93, 0.95, 0.97]), (0.12, [1, 0.93, 0.66]), (0.5, [0.98, 0.67, 0.18]), (1, [0.85, 0.22, 0.12])
        ]
        var bytes: [UInt8] = []
        bytes.reserveCapacity(cells.count * 4)
        for v in cells {
            var color = stops[stops.count - 1].1
            for k in 1..<stops.count where v <= stops[k].0 {
                let (a, low) = stops[k - 1], (b, high) = stops[k]
                color = low + (high - low) * ((v - a) / (b - a))
                break
            }
            for i in 0..<3 { bytes.append(UInt8(min(255, max(0, color[i] * 255)))) }
            bytes.append(255)
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let cg = CGImage(width: Self.columns, height: rows, bitsPerComponent: 8, bitsPerPixel: 32,
                               bytesPerRow: Self.columns * 4, space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                               provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { return nil }
        return UIImage(cgImage: cg)
    }
}
