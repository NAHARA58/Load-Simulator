import SwiftUI
import SceneKit

struct BulkBagIcon: View {
    let color: Color

    var body: some View {
        ZStack {
            ForEach([-6, 6], id: \.self) { x in
                Capsule().stroke(color, lineWidth: 2)
                    .frame(width: 5, height: 10).offset(x: CGFloat(x), y: -7)
            }
            RoundedRectangle(cornerRadius: 6)
                .fill(color.gradient)
                .frame(width: 22, height: 18).offset(y: 3)
            Capsule().fill(color).frame(width: 8, height: 5).offset(y: -6)
            ForEach([-6, 6], id: \.self) { x in
                Capsule().fill(.white.opacity(0.65))
                    .frame(width: 1.6, height: 15).offset(x: CGFloat(x), y: 3)
            }
        }
        .frame(width: 24, height: 26)
        .accessibilityHidden(true)
    }
}

enum BulkBagModel {
    // 袋の断面を回転し、底の丸み、膨らみ、絞った投入口を作る。
    static func body(radius: CGFloat, height: CGFloat) -> SCNGeometry {
        let profile: [(Float, Float)] = [
            (0, -0.5), (0.79, -0.5), (0.94, -0.46), (0.99, -0.36),
            (1, -0.1), (0.97, 0.21), (0.91, 0.31), (0.77, 0.36),
            (0.29, 0.4), (0.17, 0.43), (0.22, 0.47), (0, 0.47)
        ]
        return CargoSurface.revolve(profile, radius: radius, height: height, ripple: 0.01)
    }

    // 吊りベルトも指定寸法の内側に収める。SceneKit の単位は m。
    static func addLoops(to node: SCNNode, diameter: Double, height: Double) {
        let loop = SCNTorus(ringRadius: 0.1, pipeRadius: 0.018)
        loop.ringSegmentCount = 20
        loop.pipeSegmentCount = 6
        loop.firstMaterial?.diffuse.contents = UIColor(white: 0.94, alpha: 1)
        let d = Float(diameter / 1000), h = Float(height / 1000)
        for i in 0..<4 {
            let angle = Float(i) * Float.pi / 2 + Float.pi / 4
            let strap = SCNNode(geometry: loop)
            strap.scale = SCNVector3(d, d, h)
            strap.eulerAngles = SCNVector3(Float.pi / 2, angle, 0)
            strap.position = SCNVector3(0.37 * d * sin(angle), 0.38 * h, 0.37 * d * cos(angle))
            node.addChildNode(strap)
        }
    }
}

enum CargoSurface {
    // 上下端を内側に丸め、積み重ねても縁の法線に沿って明暗が付くようにする。
    static func drum(radius: CGFloat, height: CGFloat) -> SCNGeometry {
        let bevel = min(radius * 2, height) * 0.035
        let r = Float(bevel / radius)
        let h = Float(bevel / height)
        let bottom: [(Float, Float)] = [
            (0, -0.5), (1 - r, -0.5), (1 - 0.29 * r, -0.5 + 0.29 * h),
            (1, -0.5 + h), (1, -0.5 + 2 * h)
        ]
        let top = bottom.reversed().map { ($0.0, -$0.1) }
        return revolve(bottom + top, radius: radius, height: height, ripple: 0)
    }

    static func revolve(_ profile: [(Float, Float)], radius: CGFloat, height: CGFloat,
                        ripple: Float) -> SCNGeometry {
        let steps = 48
        var vertices: [SCNVector3] = []
        var normals: [SCNVector3] = []
        var indices: [Int32] = []
        for (i, point) in profile.enumerated() {
            let prev = profile[max(0, i - 1)]
            let next = profile[min(profile.count - 1, i + 1)]
            let dr = (next.0 - prev.0) * Float(radius)
            let dy = (next.1 - prev.1) * Float(height)
            let length = hypot(dr, dy)
            for j in 0..<steps {
                let angle = Float(j) * 2 * Float.pi / Float(steps)
                let x = cos(angle), z = sin(angle)
                let r = point.0 * Float(radius) * (1 - ripple + ripple * cos(12 * angle))
                vertices.append(SCNVector3(r * x, point.1 * Float(height), r * z))
                normals.append(SCNVector3(dy * x / length, -dr / length, dy * z / length))
                if i > 0 {
                    let a = Int32((i - 1) * steps + j)
                    let b = Int32((i - 1) * steps + (j + 1) % steps)
                    let c = a + Int32(steps), d = b + Int32(steps)
                    indices += [a, c, b, b, c, d]
                }
            }
        }
        return SCNGeometry(sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals)],
                           elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
    }
}
