import UIKit

/// パレット配置図：輸送機器を上から見て、登録済みパレットの場所を種類ごとの色と番号で示す。
/// 荷重分布図と同じ向き・同じ大きさ（左が奥、右が扉側）。PDF と Excel で使う。
struct PalletMap {
    /// パレットの種類ごとの番号と色。図と荷物表で同じものを使う。
    struct Badge {
        let number: Int
        let color: UIColor

        /// Excel の荷物名に付ける番号
        var symbol: String {
            guard (1...20).contains(number), let mark = UnicodeScalar(0x2460 + number - 1) else { return "(\(number))" }
            return String(mark)
        }
        /// 色の上に直接書く数字の色
        var textColor: UIColor {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
            color.getRed(&r, green: &g, blue: &b, alpha: nil)
            return 0.3 * r + 0.59 * g + 0.11 * b > 0.72 ? UIColor(white: 0.15, alpha: 1) : .white
        }
    }

    static var title: String { tr("パレット配置図", "Pallet layout") }
    static var note: String { tr("上から見た図（番号は下の表と同じ）", "Top view, numbers match the table") }

    /// 荷物の自動の色は似ることがあるので、見分けやすい色を順に割り当てる。
    static func badges(_ cargo: [CargoType]) -> [UUID: Badge] {
        let hues: [CGFloat] = [0.07, 0.58, 0.86, 0.33, 0.74, 0.15, 0.49, 0.98]
        var result: [UUID: Badge] = [:]
        for t in cargo where t.parts != nil && t.quantity > 0 {
            let i = result.count
            let dark = (i / hues.count) % 2 == 1
            result[t.id] = Badge(number: i + 1, color: UIColor(hue: hues[i % hues.count], saturation: 0.62,
                                                               brightness: dark ? 0.68 : 0.93, alpha: 1))
        }
        return result
    }

    private let container: ContainerSpec
    private let placed: [Placed]
    private let badges: [UUID: Badge]

    /// 登録済みパレットが1枚も載っていなければ nil
    init?(container: ContainerSpec, placed: [Placed], badges: [UUID: Badge]) {
        let items = placed.filter { !$0.outside }
        guard items.contains(where: { badges[$0.typeID] != nil }) else { return nil }
        self.container = container
        self.placed = items.sorted { $0.z < $1.z }
        self.badges = badges
    }

    func image(maxSize: CGSize, scale: CGFloat = 3) -> UIImage {
        let (map, size) = LoadMap.layout(container, maxSize: maxSize)
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            let frame = UIBezierPath(roundedRect: map, cornerRadius: 5)
            cg.saveGState()
            frame.addClip()
            UIColor(red: 0.93, green: 0.95, blue: 0.97, alpha: 1).setFill()
            UIRectFill(map)
            let sx = map.width / CGFloat(max(1, container.lengthMM)), sy = map.height / CGFloat(max(1, container.widthMM))
            for p in placed {
                let box = CGRect(x: map.minX + CGFloat(p.x) * sx, y: map.minY + CGFloat(p.y) * sy,
                                 width: CGFloat(p.dx) * sx, height: CGFloat(p.dy) * sy)
                let badge = badges[p.typeID]
                let shape = UIBezierPath(rect: box.insetBy(dx: 0.6, dy: 0.6))
                // パレット以外の荷物は、場所だけ分かるように灰色で描く。
                (badge?.color ?? UIColor(white: 0.80, alpha: 1)).setFill()
                shape.fill()
                UIColor.white.setStroke()
                shape.lineWidth = badge == nil ? 0.5 : 1.2
                shape.stroke()
                guard let badge else { continue }
                let r = min(11, min(box.width, box.height) * 0.36)
                let circle = UIBezierPath(ovalIn: CGRect(x: box.midX - r, y: box.midY - r, width: r * 2, height: r * 2))
                UIColor.white.setFill()
                circle.fill()
                let ink = UIColor(red: 0.10, green: 0.16, blue: 0.27, alpha: 1)
                ink.setStroke()
                circle.lineWidth = 1
                circle.stroke()
                Self.draw("\(badge.number)", at: CGPoint(x: box.midX, y: box.midY), size: r * 1.25, color: ink)
            }
            cg.restoreGState()
            UIColor(white: 0.55, alpha: 1).setStroke()
            frame.lineWidth = 1
            frame.stroke()
            LoadMap.drawEnds(container, map)
        }
    }

    /// 点を中心に数字を書く
    static func draw(_ text: String, at point: CGPoint, size: CGFloat, color: UIColor) {
        let value = NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: size, weight: .bold), .foregroundColor: color
        ])
        let area = value.size()
        value.draw(at: CGPoint(x: point.x - area.width / 2, y: point.y - area.height / 2))
    }
}
