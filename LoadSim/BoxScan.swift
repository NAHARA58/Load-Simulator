import ARKit
import Vision
import simd

struct BoxScan {
    let corners: [SIMD3<Float>]
    let size: SIMD3<Float>

    func matches(_ other: BoxScan) -> Bool {
        let center = (corners[0] + corners[2]) / 2
        let previous = (other.corners[0] + other.corners[2]) / 2
        return distance(center, previous) < 0.035 &&
            (0..<3).allSatisfy { abs(size[$0] - other.size[$0]) < max(0.005, other.size[$0] * 0.07) }
    }

    // Vision uses the native sensor orientation, with the origin at bottom left.
    static func detect(_ frame: ARFrame) -> BoxScan? {
        let planes = frame.anchors.compactMap { $0 as? ARPlaneAnchor }.filter { $0.alignment == .horizontal }
        guard !planes.isEmpty else { return nil }
        let buffer = frame.capturedImage
        let request = VNDetectRectanglesRequest()
        request.minimumSize = 0.1
        request.minimumAspectRatio = 0.12
        request.quadratureTolerance = 45
        request.maximumObservations = 8
        request.minimumConfidence = 0.55
        do { try VNImageRequestHandler(cvPixelBuffer: buffer, options: [:]).perform([request]) }
        catch { return nil }
        let k = frame.camera.intrinsics
        let pose = frame.camera.transform
        let eye = SIMD3<Float>(pose.columns.3.x, pose.columns.3.y, pose.columns.3.z)
        let rotation = simd_float3x3(columns: (pose.columns.0.xyzScan, pose.columns.1.xyzScan, pose.columns.2.xyzScan))
        let resolution = frame.camera.imageResolution
        guard CVPixelBufferGetPlaneCount(buffer) > 0,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let pixels = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let stride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
        var best: BoxScan?
        var bestScore: Float = 0
        for rect in request.results ?? [] {
            let box = rect.boundingBox
            guard abs(box.midX - 0.5) < 0.18, abs(box.midY - 0.5) < 0.22 else { continue }
            let rays = [rect.topLeft, rect.topRight, rect.bottomRight, rect.bottomLeft].map { p -> SIMD3<Float> in
                let x = (Float(p.x * resolution.width) - k.columns.2.x) / k.columns.0.x
                let y = (k.columns.2.y - Float((1 - p.y) * resolution.height)) / k.columns.1.y
                return rotation * SIMD3<Float>(x, y, -1)
            }
            guard rays.allSatisfy({ $0.y < -0.12 }) else { continue }
            // Intersect with a horizontal plane one metre below the camera.
            let top = rays.map { $0 / -$0.y }
            let edges = (0..<4).map { top[($0 + 1) % 4] - top[$0] }
            guard (0..<4).allSatisfy({ i in
                let edge = edges[i]
                return length(edge) > 0.04 && length(edge + edges[(i+2)%4]) < length(edge) * 0.15 &&
                    abs(dot(normalize(edge), normalize(edges[(i+1)%4]))) < 0.16
            }) else { continue }
            let center = (top[0] + top[2]) / 2
            let visible = (0..<4).filter { i in
                let axis = normalize(edges[i])
                let inward = center - top[i]
                return dot(top[i], inward - axis * dot(inward, axis)) > 0.001
            }
            guard !visible.isEmpty else { continue }

            // Search for the same edges at the base. Height / camera-to-lid
            // distance is independent of absolute scale, even without LiDAR.
            func project(_ point: SIMD3<Float>) -> SIMD2<Float> {
                let p = rotation.transpose * point
                return SIMD2(k.columns.2.x - k.columns.0.x * p.x / p.z,
                             k.columns.2.y + k.columns.1.y * p.y / p.z)
            }
            var score: Float = 0
            var ratio: Float = 0
            for step in 1...400 {
                let r = Float(step) / 200
                let down = SIMD3<Float>(0, r, 0)
                var total: Float = 0
                for i in visible {
                    let a = project(top[i] - down)
                    let b = project(top[(i+1)%4] - down)
                    let normal = normalize(SIMD2<Float>(a.y - b.y, b.x - a.x))
                    guard abs(dot(a - project(top[i]), normal)) > 12 else { continue }
                    var contrast: Float = 0
                    for j in 1...24 {
                        let p = a + (b - a) * (Float(j) / 25)
                        guard p.x > 4, p.y > 4, p.x < Float(resolution.width)-4, p.y < Float(resolution.height)-4 else { continue }
                        let u = p + normal * 3
                        let v = p - normal * 3
                        contrast += min(60, abs(Float(pixels[Int(u.y)*stride+Int(u.x)]) - Float(pixels[Int(v.y)*stride+Int(v.x)])))
                    }
                    if contrast < 24 * 10 { total = 0; break }
                    total += contrast / 24
                }
                if total > score { score = total; ratio = r }
            }
            guard score > 18 * Float(visible.count), score > bestScore else { continue }
            let scales = planes.compactMap { plane -> Float? in
                let scale = (eye.y - plane.transform.columns.3.y) / (1 + ratio)
                guard scale > 0.12 else { return nil }
                let local = (plane.transform.inverse * SIMD4<Float>(eye + center * scale, 1)).xyzScan - plane.center
                guard abs(local.x) < plane.extent.x / 2 + 0.12,
                      abs(local.z) < plane.extent.z / 2 + 0.12,
                      max(plane.extent.x, plane.extent.z) > max(length(edges[0]), length(edges[1])) * scale * 1.1 else { return nil }
                return scale
            }
            guard let scale = scales.min() else { continue }
            let a = length(edges[0] - edges[2]) / 2
            let b = length(edges[1] - edges[3]) / 2
            let size = SIMD3<Float>(max(a,b), min(a,b), ratio) * scale
            guard size.min() > 0.01, Double(size.max()) * 1000 <= Limits.cargoSize else { continue }
            let lid = top.map { eye + $0 * scale }
            best = BoxScan(corners: lid + lid.map { $0 - SIMD3<Float>(0, size.z, 0) }, size: size)
            bestScore = score
        }
        return best
    }
}

private extension SIMD4 where Scalar == Float {
    var xyzScan: SIMD3<Float> { SIMD3(x, y, z) }
}
