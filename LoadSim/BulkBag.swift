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
        let d = Float(diameter / 1000), h = Float(height / 1000)
        for side: Float in [-1, 1] {
            var vertices: [SCNVector3] = []
            var indices: [Int32] = []
            for i in 0...16 {
                let a = Float(i) * .pi / 16
                for edge: Float in [-1, 1] {
                    let x = 0.335 - (0.18 + edge * 0.026) * sin(a)
                    let z = (0.266 + edge * 0.026) * cos(a)
                    let radius = hypot(x,z)
                    let y = 0.427 - 0.17 * radius - max(0, radius - 0.38) * 1.25
                    vertices.append(SCNVector3(side * x * d, y * h, z * d))
                }
                let j = Int32(i * 2)
                if i > 0 { indices += [j-2,j-1,j,j-1,j+1,j] }
            }
            let g = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices)],
                                elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles)])
            let m = SCNMaterial()
            m.isDoubleSided = true
            m.lightingModel = .constant
            m.diffuse.contents = UIColor(white: 0.97, alpha: 1)
            g.materials = [m]
            node.addChildNode(SCNNode(geometry: g))
        }
    }
}

enum CargoSurface {
    // 上下端を内側に丸め、積み重ねても縁の法線に沿って明暗が付くようにする。
    static func drum(radius: CGFloat, height: CGFloat) -> SCNGeometry {
        let bottom: [(Float, Float)] = [
            (0,-0.488),(0.91,-0.488),(0.935,-0.5),(0.985,-0.5),(1,-0.49),
            (1,-0.478),(0.963,-0.466),(0.963,-0.2),(0.965,-0.185),
            (0.996,-0.176),(1,-0.166),(0.996,-0.156),(0.965,-0.147),(0.963,-0.13)
        ]
        let top = bottom.reversed().map { ($0.0, -$0.1) }
        return revolve(bottom + top, radius: radius, height: height, ripple: 0)
    }

    static func revolve(_ profile: [(Float, Float)], radius: CGFloat, height: CGFloat,
                        ripple: Float) -> SCNGeometry {
        let steps = 48
        var uv: [CGPoint] = []
        var vertices: [SCNVector3] = []
        var normals: [SCNVector3] = []
        var indices: [Int32] = []
        var capVertices: [Int32: Int32] = [:]
        // 天面と底面は円周方向に引き伸ばさず、上から投影する。
        func capIndex(_ index: Int32) -> Int32 {
            if let existing = capVertices[index] { return existing }
            let result = Int32(vertices.count)
            let v = vertices[Int(index)]
            vertices.append(v)
            normals.append(normals[Int(index)])
            uv.append(CGPoint(x: 0.5 + CGFloat(v.x)/(2*radius), y: 0.5 + CGFloat(v.z)/(2*radius)))
            capVertices[index] = result
            return result
        }
        var capIndices: [Int32] = []
        for (i, point) in profile.enumerated() {
            let prev = profile[max(0, i - 1)]
            let next = profile[min(profile.count - 1, i + 1)]
            let dr = (next.0 - prev.0) * Float(radius)
            let dy = (next.1 - prev.1) * Float(height)
            let length = hypot(dr, dy)
            for j in 0...steps {
                uv.append(CGPoint(x: CGFloat(j)/CGFloat(steps), y: 0.5 - CGFloat(point.1)))
                let angle = Float(j) * 2 * Float.pi / Float(steps)
                let x = cos(angle), z = sin(angle)
                let r = point.0 * Float(radius) * (1 - ripple + ripple * cos(12 * angle))
                vertices.append(SCNVector3(r * x, point.1 * Float(height), r * z))
                normals.append(SCNVector3(dy * x / length, -dr / length, dy * z / length))
                if i > 0 && j < steps {
                    let a = Int32((i - 1) * (steps + 1) + j)
                    let b = a + 1
                    let c = a + Int32(steps + 1), d = c + 1
                    if abs(point.0 - prev.0) > abs(point.1 - prev.1) * 2 {
                        capIndices += [a, c, b, b, c, d]
                    } else {
                        indices += [a, c, b, b, c, d]
                    }
                }
            }
        }
        let caps = capIndices.map(capIndex)
        return SCNGeometry(sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals), SCNGeometrySource(textureCoordinates: uv)],
                           elements: [SCNGeometryElement(indices: indices, primitiveType: .triangles),
                                      SCNGeometryElement(indices: caps, primitiveType: .triangles)])
    }
}
