import simd
import SceneKit
import UIKit

/// 原点を中心とする1辺1の領域で荷姿を作り、配置寸法に合わせて表示する。
@MainActor
final class CargoModel {
    private let root = SCNNode()
    private let paint = SCNMaterial()
    private let metal = SCNMaterial()
    private let dark = SCNMaterial()
    private let glass = SCNMaterial()

    private let pattern: PatternPaint?
    private let dimensions: SIMD3<Double>

    init(_ type: CargoType) {
        let color = type.uiColor
        dimensions = SIMD3(type.lengthMM, type.heightMM, type.widthMM)
        pattern = PatternPaint(type.pattern, color: color, span: CGFloat(max(type.lengthMM, type.heightMM, type.widthMM)))
        paint.diffuse.contents = color
        metal.diffuse.contents = UIColor(white: 0.81, alpha: 1)
        dark.diffuse.contents = UIColor(white: 0.25, alpha: 1)
        glass.diffuse.contents = UIColor(red: 0.29, green: 0.14, blue: 0.08, alpha: 1)
        for material in [paint, metal, dark, glass] {
            material.lightingModel = .physicallyBased
            material.roughness.contents = material === paint ? 0.78 : 0.46
        }
    }

    private func add(_ g: SCNGeometry, _ x: Float, _ y: Float, _ z: Float, _ m: SCNMaterial? = nil) {
        g.materials = [m ?? paint]
        if m == nil { pattern?.apply(g, base: paint, scale: dimensions) }
        let n = SCNNode(geometry: g)
        n.position = SCNVector3(x, y, z)
        root.addChildNode(n)
    }

    private func box(_ x: Float, _ y: Float, _ z: Float, _ w: Float, _ h: Float, _ d: Float,
                     _ m: SCNMaterial? = nil, bevel: CGFloat = 0) {
        let g = SCNBox(width: CGFloat(w), height: CGFloat(h), length: CGFloat(d), chamferRadius: bevel)
        if bevel > 0 { g.chamferSegmentCount = 2 }
        add(g, x, y, z, m)
    }

    private func disk(_ x: Float, _ y: Float, _ z: Float, _ r: CGFloat, _ h: CGFloat, _ m: SCNMaterial? = nil) {
        let g = SCNCylinder(radius: r, height: h)
        g.radialSegmentCount = r < 0.1 ? 12 : 32
        add(g, x, y, z, m)
    }

    private func rim(_ y: Float, _ size: Float, _ width: Float, _ m: SCNMaterial? = nil) {
        let offset = (size - width) / 2
        for side: Float in [-1, 1] {
            box(0, y, side * offset, size, width, width, m)
            box(side * offset, y, 0, width, width, size - 2 * width, m)
        }
    }

    private func tank() {
        box(0, 0.04, 0, 0.963, 0.85, 0.963, bevel: 0.07)
        disk(0, 0.48, 0, 0.085, 0.04)
        box(0, -0.4, 0, 1, 0.04, 1, metal)
        for x: Float in [-0.43, 0, 0.43] {
            for z: Float in [-0.43, 0, 0.43] { box(x, -0.46, z, 0.14, 0.08, 0.14, metal) }
        }
        for i in 0...4 { rim(-0.326 + Float(i) * 0.2, 1, 0.014, metal) }
        for side: Float in [-0.485, 0.485] {
            for i in -3...3 {
                let pos = Float(i) * 0.16
                box(pos, 0.05, side, 0.014, 0.88, 0.014, metal)
                box(side, 0.05, pos, 0.014, 0.88, 0.014, metal)
            }
        }
    }

    private func can() {
        box(0, -0.02, 0, 0.963, 0.94, 0.963, bevel: 0.028)
        for side: Float in [-1, 1] {
            for p: Float in [-0.36, 0.36] {
                box(p, -0.02, side * 0.484, 0.018, 0.732, 0.014)
                box(side * 0.484, -0.02, p, 0.014, 0.732, 0.018)
                box(0, p - 0.02, side * 0.484, 0.702, 0.012, 0.014)
                box(side * 0.484, p - 0.02, 0, 0.014, 0.012, 0.702)
            }
            box(side * 0.15, 0.463, 0, 0.024, 0.038, 0.024, metal)
        }
        rim(-0.49, 1, 0.02)
        rim(0.45, 1, 0.02)
        disk(-0.29, 0.473, -0.29, 0.092, 0.054, metal)
        box(0, 0.484, 0, 0.324, 0.018, 0.024, metal, bevel: 0.008)
    }

    private func pail() {
        let profile: [(Float, Float)] = [(0,-0.5),(0.91,-0.5),(0.93,-0.48),(0.9,-0.46),
            (0.94,0.12),(0.975,0.135),(0.94,0.15),(0.955,0.43),(1,0.44),(1,0.49),
            (0.97,0.5),(0.92,0.5),(0.92,0.467),(0,0.467)]
        add(CargoSurface.revolve(profile, radius: 0.5, height: 1, ripple: 0), 0, 0, 0)
        for side: Float in [-0.477, 0.477] { box(side, 0.32, 0, 0.046, 0.08, 0.07, metal) }
        var last = SIMD3<Float>(0.486, 0.32, 0)
        for i in 1...20 {
            let a = Float(i) * .pi / 20
            let p = SIMD3<Float>(0.486 * cos(a), 0.32 - 0.43 * sin(a), 0.486 * sin(a))
            let mid = (p + last) / 2
            let rod = SCNCylinder(radius: 0.009, height: CGFloat(simd_length(p - last)) + 0.002)
            rod.radialSegmentCount = 6
            add(rod, mid.x, mid.y, mid.z, metal)
            root.childNodes.last?.simdOrientation = simd_quatf(from: [0,1,0], to: simd_normalize(p - last))
            last = p
        }
    }

    private func crate(beer: Bool) {
        box(0, -0.46, 0, 1, 0.08, 1)
        let top: Float = beer ? 0.36 : 0.46
        rim(top, 1, 0.07)
        for side: Float in [-1, 1] {
            // 短辺の手掛け穴を上下の枠と左右の柱で囲む。
            let end = side * 0.48
            box(end, top - 0.19, 0, 0.037, 0.055, 0.98)
            for z: Float in [-0.34, 0.34] {
                box(end, top - 0.10, z, 0.035, 0.15, 0.31)
            }
            if beer {
                box(0, 0.26, end, 0.975, 0.14, 0.035)
                for i in 0...5 {
                    box(Float(i) * 0.188 - 0.47, -0.11, end, 0.055, 0.64, 0.035)
                }
                for j in 0...4 {
                    box(end, -0.13, Float(j) * 0.225 - 0.45, 0.035, 0.6, 0.072)
                }
            } else {
                box(end, -0.09, 0, 0.035, 0.67, 0.94)
                box(0, 0, side * 0.45, 0.93, 0.86, 0.04)
                box(0, 0, end, 0.98, 0.023, 0.03)
                for x: Float in [-0.46,-0.15,0.15,0.46] {
                    for y: Float in [-0.22,0.22] { box(x, y, end, 0.021, 0.42, 0.032) }
                }
                for x: Float in [-0.29,0.29] { box(x, 0, end, 0.12, 0.05, 0.04, bevel: 0.012) }
                box(0, 0.45, side * 0.218, 0.866, 0.052, 0.429, bevel: 0.006)
            }
        }
        if beer {
            for i in 0..<5 {
                let x = Float(i) * 0.188 - 0.376
                for j in 0..<4 {
                    let z = Float(j) * 0.225 - 0.3375
                    disk(x, -0.12, z, 0.085, 0.61, glass)
                    let shoulder = SCNCone(topRadius: 0.036, bottomRadius: 0.085, height: 0.13)
                    shoulder.radialSegmentCount = 12
                    add(shoulder, x, 0.25, z, glass)
                    disk(x, 0.393, z, 0.036, 0.16, glass)
                    disk(x, 0.484, z, 0.042, 0.032, metal)
                }
            }
            for i in 1...4 { box(Float(i) * 0.188 - 0.47, 0.27, 0, 0.012, 0.19, 0.93) }
            for j in 1...3 { box(0, 0.27, Float(j) * 0.225 - 0.45, 0.93, 0.18, 0.014) }
        }
    }

    // 断面を端に向かって絞り、閉じた両端に浅いしわをつける。
    private func sack() {
        var vertices: [SCNVector3] = []
        var normals: [SCNVector3] = []
        var indices: [Int32] = []
        var uv: [CGPoint] = []
        let rings: [(Float, Float, Float)] = [
            (0,0.5,0.5),(0.24,0.49,0.49),(0.34,0.45,0.475),(0.41,0.34,0.45),
            (0.46,0.15,0.43),(0.48,0.023,0.43)]
        let sections = rings.dropFirst().reversed().map { (-$0.0,$0.1,$0.2) } + rings
        for (i,s) in sections.enumerated() {
            let prev = sections[max(0,i-1)], next = sections[min(i+1,sections.count-1)]
            let slope = (prev.1 - next.1) / (next.0 - prev.0)
            for j in 0...32 {
                uv.append(CGPoint(x: CGFloat(s.0)+0.5, y: CGFloat(j)/32))
                let angle = Float(j) * .pi / 16
                let y = cos(angle), z = sin(angle)
                let wrinkle: Float = abs(s.0) > 0.35 ? 0.055 * sin(z * 25) : 0
                vertices.append(SCNVector3(s.0, s.1 * y * (1 + wrinkle), s.2 * z))
                normals.append(SCNVector3(simd_normalize(SIMD3<Float>(slope * y * y, y, z * s.1 / s.2))))
                if i > 0 && j < 32 {
                    let a = Int32((i-1)*33+j), b = a+1
                    indices += [a,b,a+33,b,b+33,a+33]
                }
            }
        }
        let g = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals), SCNGeometrySource(textureCoordinates: uv)],
                            elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
        g.name = "sack"
        add(g,0,0,0)
        for x: Float in [-0.488,0.488] { box(x,0,0,0.024,0.053,0.87,bevel: 0.006) }
    }

    func build(_ label: CargoLabel) -> SCNNode {
        switch label {
        case .beer, .crate: crate(beer: label == .beer)
        case .tote: tank()
        case .squareCan: can()
        case .pail: pail()
        case .powder, .rice: sack()
        default: break
        }
        return root.flattenedClone()
    }
}
