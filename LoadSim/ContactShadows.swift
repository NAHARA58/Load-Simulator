import SceneKit
import UIKit

/// 接触面の周囲だけに描く薄い陰影。座標計と接触の許容差は Packer と同じ mm。
struct ContactShadows {
    struct Finish {
        let hue: Double
        let round: Bool
        var bulkBag = false
    }

    struct Vertex {
        var x, y, z, u, v: Float
    }

    private(set) var vertices: [Vertex] = []
    private(set) var indices: [Int32] = []
    private(set) var steps = [0]

    init(items: [Placed], finishes: [UUID: Finish]) {
        // すでに出現した荷物にだけ接触を調べる。再生時には描画範囲だけを変えられる。
        let grid = SpatialGrid(cell: 400)
        for p in items {
            if let a = finishes[p.typeID] {
                for q in grid.near(p.x - 0.5, p.y - 0.5, p.maxX + 0.5, p.maxY + 0.5)
                    where p.outside == q.outside && p.z <= q.maxZ + 0.5 && p.maxZ >= q.z - 0.5 {
                    // 同じ色なら荷物の種類・模様が異なっても対象。色相環の 0 と 1 は同じ赤。
                    guard let b = finishes[q.typeID] else { continue }
                    // フレコンどうしは形だけで見分けられるので、境目を描かない。
                    if a.bulkBag && b.bulkBag { continue }
                    let delta = abs(a.hue - b.hue)
                    guard delta < 0.000001 || abs(delta - 1) < 0.000001 else { continue }
                    contact(p, a, q, b)
                }
                grid.add(p)
            }
            steps.append(indices.count / 3)
        }
    }

    private typealias Point = SIMD3<Double>

    private mutating func contact(_ a: Placed, _ fa: Finish, _ b: Placed, _ fb: Finish) {
        let low = Point(max(a.x, b.x), max(a.y, b.y), max(a.z, b.z))
        let high = Point(min(a.maxX, b.maxX), min(a.maxY, b.maxY), min(a.maxZ, b.maxZ))
        let overlap = high - low
        for axis in 0..<3 where abs(overlap[axis]) <= 0.5 {
            let u = (axis + 1) % 3, v = (axis + 2) % 3
            guard overlap[u] > 0.5, overlap[v] > 0.5 else { return }
            let plane = (low[axis] + high[axis]) / 2
            let sign = Point(a.x, a.y, a.z)[axis] < plane ? -1.0 : 1.0
            if fa.round || fb.round {
                // 円柱の外接箱の四隅には描かない。底面と側面の接触を区別する。
                if fa.round { rounded(a, fa, against: b, other: fb, axis: axis, sign: sign, plane: plane) }
                if fb.round { rounded(b, fb, against: a, other: fa, axis: axis, sign: -sign, plane: plane) }
            } else {
                rectangular(a, fa, low, high, axis: axis, sign: sign, plane: plane)
                rectangular(b, fb, low, high, axis: axis, sign: -sign, plane: plane)
            }
            return
        }
    }

    private func width(_ p: Placed) -> Double {
        min(14, min(p.dx, p.dy, p.dz) * 0.044)
    }

    private mutating func rectangular(_ p: Placed, _ finish: Finish, _ low: Point, _ high: Point,
                                      axis: Int, sign: Double, plane: Double) {
        let lo = Point(p.x, p.y, p.z), hi = Point(p.maxX, p.maxY, p.maxZ)
        let w = width(p)
        let bias = min(0.45, w * 0.1)
        for side in 0..<3 where side != axis {
            let along = 3 - axis - side
            for direction in [-1.0, 1.0] {
                let edge = direction < 0 ? low[side] : high[side]
                let margin = direction < 0 ? edge - lo[side] : hi[side] - edge
                var start = low, fade = Point.zero
                start[axis] = plane
                start[side] = edge
                if margin > 0.5 {
                    // 小箱が載る側は、接触面から外へ向かって薄くする。
                    start[axis] -= sign * bias
                    fade[side] = direction * min(w, margin)
                } else {
                    start[side] += direction * bias
                    fade[axis] = sign * w
                }
                var end = start
                end[along] = high[along]
                strip(start, end, start + fade, end + fade, hue: finish.hue)
            }
        }
    }

    private func roundAxis(_ p: Placed) -> Int {
        if abs(p.dx - p.dy) < 0.5 { return 2 }
        return abs(p.dy - p.dz) < 0.5 ? 0 : 1
    }

    private mutating func rounded(_ p: Placed, _ finish: Finish, against q: Placed, other: Finish,
                                  axis: Int, sign: Double, plane: Double) {
        let length = roundAxis(p)
        let size = Point(p.dx, p.dy, p.dz)
        let center = Point(p.x, p.y, p.z) + size / 2
        let lo = Point(q.x, q.y, q.z), hi = Point(q.maxX, q.maxY, q.maxZ)
        let radius = size[(length + 1) % 3] / 2
        let w = width(p)
        if length == axis {
            let u = (axis + 1) % 3, v = (axis + 2) % 3
            var fade = Point.zero
            fade[axis] = sign * w
            func rim(_ i: Int) -> Point {
                let angle = Double(i) * .pi / 16
                var point = center
                point[axis] = plane
                point[u] += (radius + 0.3) * cos(angle)
                point[v] += (radius + 0.3) * sin(angle)
                return point
            }
            for i in 0..<32 {
                let a = rim(i), b = rim(i + 1), mid = (a + b) / 2
                guard mid[u] >= lo[u], mid[u] <= hi[u], mid[v] >= lo[v], mid[v] <= hi[v] else { continue }
                if other.round {
                    let d = mid - (lo + hi) / 2
                    guard roundAxis(q) == axis, hypot(d[u], d[v]) <= (hi[u] - lo[u]) / 2 + 0.5 else { continue }
                }
                strip(a, b, a + fade, b + fade, hue: finish.hue)
            }
        } else {
            let side = 3 - axis - length
            guard center[side] >= lo[side], center[side] <= hi[side] else { return }
            if other.round && (roundAxis(q) != length || abs(center[side] - (lo[side] + hi[side]) / 2) > 0.5) { return }
            var start = center
            start[axis] = plane
            start[length] = max(lo[length], center[length] - size[length] / 2)
            var end = start
            end[length] = min(hi[length], center[length] + size[length] / 2)
            for direction in [-1.0, 1.0] {
                var fade = Point.zero
                fade[side] = direction * w
                strip(start, end, start + fade, end + fade, hue: finish.hue)
            }
        }
    }

    private mutating func strip(_ a: Point, _ b: Point, _ c: Point, _ d: Point, hue: Double) {
        let i = Int32(vertices.count)
        let u = Float((hue + 0.5).truncatingRemainder(dividingBy: 1))
        func vertex(_ p: Point, _ v: Float) -> Vertex {
            Vertex(x: Float(p.x / 1000), y: Float(p.z / 1000), z: Float(p.y / 1000), u: u, v: v)
        }
        vertices.append(vertex(a, 0.5))
        vertices.append(vertex(b, 0.5))
        vertices.append(vertex(c, 1))
        vertices.append(vertex(d, 1))
        indices.append(contentsOf: [i, i+1, i+2, i+2, i+1, i+3])
    }
}

/// 全色を1枚にまとめて、荷物数にかかわらず荷台ごとに一括描画する。
@MainActor
final class ContactLayer {
    static let category = 1 << 1

    private static let material: SCNMaterial = {
        // 横軸は色相、縦軸は中央が接触線、端が透明。模様のテクスチャとは独立。
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: 360, height: 65), format: format).image { ctx in
            for x in 0..<360 {
                let h = CGFloat(x) / 360
                let core = UIColor(hue: h, saturation: 0.91, brightness: 0.53, alpha: 0.98)
                let edge = UIColor(hue: h, saturation: 0.88, brightness: 0.98, alpha: 0.96)
                let clear = edge.withAlphaComponent(0)
                let colors = [clear.cgColor, edge.cgColor, core.cgColor, edge.cgColor, clear.cgColor]
                guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                                colors: colors as CFArray, locations: [0, 0.31, 0.5, 0.69, 1]) else { continue }
                let context = ctx.cgContext
                context.saveGState()
                context.clip(to: CGRect(x: CGFloat(x), y: 0, width: 1, height: 65))
                context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: 65), options: [])
                context.restoreGState()
            }
        }
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = image
        m.diffuse.minificationFilter = .linear
        m.diffuse.magnificationFilter = .linear
        m.isDoubleSided = true
        m.writesToDepthBuffer = false
        m.blendMode = .alpha
        return m
    }()

    let node = SCNNode()
    private var steps: [Int] = []

    init() {
        node.categoryBitMask = Self.category   // 影はタップ・ドラッグ・ズームの判定から外す
        node.castsShadow = false
        node.renderingOrder = 3
    }

    func update(_ items: [Placed], finishes: [UUID: ContactShadows.Finish]) {
        let mesh = ContactShadows(items: items, finishes: finishes)
        steps = mesh.steps
        guard !mesh.indices.isEmpty else { node.geometry = nil; return }
        let data = mesh.vertices.withUnsafeBytes { Data($0) }
        func source(_ semantic: SCNGeometrySource.Semantic, _ count: Int, _ offset: Int) -> SCNGeometrySource {
            SCNGeometrySource(data: data, semantic: semantic, vectorCount: mesh.vertices.count,
                              usesFloatComponents: true, componentsPerVector: count, bytesPerComponent: 4,
                              dataOffset: offset, dataStride: MemoryLayout<ContactShadows.Vertex>.stride)
        }
        let element = SCNGeometryElement(indices: mesh.indices, primitiveType: .triangles)
        let geometry = SCNGeometry(sources: [source(.vertex, 3, 0), source(.texcoord, 2, 12)], elements: [element])
        geometry.materials = [Self.material]
        node.geometry = geometry
        node.isHidden = false
    }

    func showSteps(_ count: Int) {
        guard steps.indices.contains(count), let element = node.geometry?.elements.first else { return }
        node.isHidden = steps[count] == 0
        if !node.isHidden { element.primitiveRange = NSRange(location: 0, length: steps[count]) }
    }
}
