import SwiftUI
import SceneKit

/// 3D 表示と手動配置（タップで選択、ドラッグで移動）
@MainActor
final class SceneController: NSObject, ObservableObject, UIGestureRecognizerDelegate {
    let view = SCNView()
    @Published var selected: UUID? { didSet { updateHighlight() } }
    @Published var message: String?
    var editMode = false

    weak var store: PlanStore?
    private let scene = SCNScene()
    private let containerRoot = SCNNode()
    private let cargoRoot = SCNNode()
    private var nodes: [UUID: SCNNode] = [:]
    private var geometryCache: [String: SCNGeometry] = [:]
    private var lastContainer: ContainerSpec?
    private var lastPlaced: [Placed] = []
    private var lastCargo: [CargoType] = []
    private var pan: UIPanGestureRecognizer!
    private var pinch: UIPinchGestureRecognizer!
    private var pinchPoint: SIMD3<Float>?
    private var lastPinchScale: CGFloat = 1

    // ドラッグ中の状態
    private var dragOriginal: Placed?
    private var dragStartPoint: SIMD3<Double>?
    private var dragCurrent: Placed?

    override init() {
        super.init()
        view.scene = scene
        view.allowsCameraControl = true
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.inertiaEnabled = true
        view.autoenablesDefaultLighting = true
        view.antialiasingMode = .multisampling4X
        view.backgroundColor = .secondarySystemBackground
        scene.rootNode.addChildNode(containerRoot)
        scene.rootNode.addChildNode(cargoRoot)
        let amb = SCNNode()
        amb.light = SCNLight()
        amb.light?.type = .ambient
        amb.light?.intensity = 400
        scene.rootNode.addChildNode(amb)

        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        view.addGestureRecognizer(tap)
        pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        view.addGestureRecognizer(pan)
        // 2本指の拡大・縮小は、画面の中心ではなく指の位置に向かって行う（標準の拡大縮小は止める）
        pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        view.addGestureRecognizer(pinch)
        disableDefaultPinch()
        // 荷物をつかんだときはカメラを回さない
        for g in view.gestureRecognizers ?? [] where g !== pan && g is UIPanGestureRecognizer {
            g.require(toFail: pan)
        }
    }

    /// SceneKit 標準の拡大縮小（画面中心に向かう）を止める
    private func disableDefaultPinch() {
        for g in view.gestureRecognizers ?? [] where g is UIPinchGestureRecognizer && g !== pinch {
            g.isEnabled = false
        }
    }

    // MARK: - 座標変換（入れ物の mm → シーンの m。入れ物の中心を原点に）

    private var L: Double { store?.container.lengthMM ?? 1000 }
    private var W: Double { store?.container.widthMM ?? 1000 }
    private var H: Double { store?.container.heightMM ?? 1000 }

    private func scenePos(_ p: Placed) -> SCNVector3 {
        SCNVector3(Float((p.x + p.dx / 2 - L / 2) / 1000),
                   Float((p.z + p.dz / 2) / 1000),
                   Float((p.y + p.dy / 2 - W / 2) / 1000))
    }

    // MARK: - シーンの更新

    func sync(force: Bool = false) {
        disableDefaultPinch()
        guard let store else { return }
        if force || store.container != lastContainer {
            buildContainer(store.container)
            let firstTime = lastContainer == nil
            if force || firstTime || lastContainer?.id != store.container.id
                || lastContainer?.lengthMM != store.container.lengthMM { resetCamera() }
            lastContainer = store.container
        }
        if force || store.placed != lastPlaced || store.cargo != lastCargo {
            if store.cargo != lastCargo { geometryCache.removeAll() }
            buildCargo(store)
            lastPlaced = store.placed
            lastCargo = store.cargo
        }
        if let s = selected, !store.placed.contains(where: { $0.id == s }) { selected = nil }
        updateHighlight()
    }

    func resetCamera() {
        let maxDim = Float(max(L, W, H) / 1000)
        let cam = SCNNode()
        cam.camera = SCNCamera()
        cam.camera?.zNear = 0.01
        cam.camera?.zFar = 500
        cam.camera?.fieldOfView = 50
        cam.position = SCNVector3(maxDim * 0.75, maxDim * 0.7 + Float(H / 1000), maxDim * 0.95)
        let target = SCNVector3(0, Float(H / 2000), 0)
        cam.look(at: target)
        scene.rootNode.childNodes.filter { $0.camera != nil }.forEach { $0.removeFromParentNode() }
        scene.rootNode.addChildNode(cam)
        view.pointOfView = cam
        view.defaultCameraController.target = target
    }

    private func edge(_ a: SIMD3<Float>, _ b: SIMD3<Float>, color: UIColor, width: CGFloat = 0.012) -> SCNNode {
        let len = simd_length(b - a)
        let g = SCNBox(width: width, height: CGFloat(len), length: width, chamferRadius: 0)
        g.firstMaterial?.diffuse.contents = color
        g.firstMaterial?.lightingModel = .constant
        let n = SCNNode(geometry: g)
        n.simdPosition = (a + b) / 2
        // y 軸を a→b の向きにそろえる
        let dir = simd_normalize(b - a)
        let up = SIMD3<Float>(0, 1, 0)
        let axis = simd_cross(up, dir)
        let angle = acos(max(-1, min(1, simd_dot(up, dir))))
        if simd_length(axis) > 1e-5 { n.simdOrientation = simd_quatf(angle: angle, axis: simd_normalize(axis)) }
        return n
    }

    private func buildContainer(_ c: ContainerSpec) {
        containerRoot.childNodes.forEach { $0.removeFromParentNode() }
        let l = Float(c.lengthMM / 1000), w = Float(c.widthMM / 1000), h = Float(c.heightMM / 1000)

        // 床（パレットは板の厚みも表示）
        if c.deckMM > 0 {
            let d = Float(c.deckMM / 1000)
            let deck = SCNBox(width: CGFloat(l), height: CGFloat(d), length: CGFloat(w), chamferRadius: 0.005)
            deck.firstMaterial?.diffuse.contents = UIColor(red: 0.72, green: 0.55, blue: 0.36, alpha: 1)
            let n = SCNNode(geometry: deck)
            n.position = SCNVector3(0, -d / 2, 0)
            containerRoot.addChildNode(n)
        } else {
            let floor = SCNBox(width: CGFloat(l), height: 0.02, length: CGFloat(w), chamferRadius: 0)
            floor.firstMaterial?.diffuse.contents = UIColor(white: 0.55, alpha: 1)
            let n = SCNNode(geometry: floor)
            n.position = SCNVector3(0, -0.01, 0)
            containerRoot.addChildNode(n)
        }

        // 壁（屋根付きの入れ物は奥・左右・天井を半透明で）
        if !c.openTop {
            let mat = SCNMaterial()
            mat.diffuse.contents = UIColor(white: 0.9, alpha: 0.18)
            mat.isDoubleSided = true
            mat.writesToDepthBuffer = false
            let planes: [(CGFloat, CGFloat, SCNVector3, SCNVector3)] = [
                (CGFloat(w), CGFloat(h), SCNVector3(-l / 2, h / 2, 0), SCNVector3(0, Float.pi / 2, 0)),  // 奥
                (CGFloat(l), CGFloat(h), SCNVector3(0, h / 2, -w / 2), SCNVector3(0, 0, 0)),            // 左
                (CGFloat(l), CGFloat(h), SCNVector3(0, h / 2, w / 2), SCNVector3(0, 0, 0)),             // 右
                (CGFloat(l), CGFloat(w), SCNVector3(0, h, 0), SCNVector3(-Float.pi / 2, 0, 0)),         // 天井
            ]
            for (a, b, pos, rot) in planes {
                let p = SCNPlane(width: a, height: b)
                p.materials = [mat]
                let n = SCNNode(geometry: p)
                n.position = pos
                n.eulerAngles = rot
                n.renderingOrder = 100
                containerRoot.addChildNode(n)
            }
        }

        // 外枠の線（屋根なしは高さの上限を薄い色で）
        let col = c.openTop ? UIColor.systemOrange.withAlphaComponent(0.6) : UIColor.darkGray
        let x0 = -l / 2, x1 = l / 2, z0 = -w / 2, z1 = w / 2
        let corners: [SIMD3<Float>] = [[x0, 0, z0], [x1, 0, z0], [x1, 0, z1], [x0, 0, z1],
                                       [x0, h, z0], [x1, h, z0], [x1, h, z1], [x0, h, z1]]
        let pairs = [(0, 1), (1, 2), (2, 3), (3, 0), (4, 5), (5, 6), (6, 7), (7, 4), (0, 4), (1, 5), (2, 6), (3, 7)]
        for (a, b) in pairs { containerRoot.addChildNode(edge(corners[a], corners[b], color: col)) }

        // 扉側（手前）の目印
        let doorMark = SCNText(string: tr("扉側", "Door"), extrusionDepth: 0.01)
        doorMark.font = .systemFont(ofSize: 0.25, weight: .bold)
        doorMark.firstMaterial?.diffuse.contents = UIColor.systemBlue
        let dn = SCNNode(geometry: doorMark)
        dn.position = SCNVector3(x1 + 0.15, 0.02, 0.2)
        dn.eulerAngles = SCNVector3(-Float.pi / 2, Float.pi / 2, 0)
        if c.category != .pallet { containerRoot.addChildNode(dn) }
    }

    private func geometry(for p: Placed, type t: CargoType) -> SCNGeometry {
        let key = "\(t.id)-\(Int(p.dx))-\(Int(p.dy))-\(Int(p.dz))"
        if let g = geometryCache[key] { return g }
        let m = SCNMaterial()
        m.diffuse.contents = t.uiColor
        m.lightingModel = .physicallyBased
        m.roughness.contents = 0.8
        let g: SCNGeometry
        if t.shape == .cylinder {
            let r = CGFloat(t.diameterMM / 2000)
            let height: CGFloat
            if abs(p.dx - p.dy) < 1 { height = CGFloat(p.dz / 1000) }
            else if abs(p.dy - p.dz) < 1 { height = CGFloat(p.dx / 1000) }
            else { height = CGFloat(p.dy / 1000) }
            g = SCNCylinder(radius: r, height: height)
        } else {
            g = SCNBox(width: CGFloat(p.dx / 1000), height: CGFloat(p.dz / 1000), length: CGFloat(p.dy / 1000),
                       chamferRadius: CGFloat(min(p.dx, p.dy, p.dz) / 1000 * 0.03))
        }
        g.materials = [m]
        geometryCache[key] = g
        return g
    }

    private func makeNode(_ p: Placed, type t: CargoType) -> SCNNode {
        let n = SCNNode(geometry: geometry(for: p, type: t))
        n.name = p.id.uuidString
        n.position = scenePos(p)
        if t.shape == .cylinder {
            if abs(p.dx - p.dy) < 1 { /* 立てて置く */ }
            else if abs(p.dy - p.dz) < 1 { n.eulerAngles = SCNVector3(0, 0, Float.pi / 2) }   // 奥行き方向に寝かせる
            else { n.eulerAngles = SCNVector3(Float.pi / 2, 0, 0) }                           // 幅方向に寝かせる
        }
        return n
    }

    private func buildCargo(_ store: PlanStore) {
        cargoRoot.childNodes.forEach { $0.removeFromParentNode() }
        nodes.removeAll()
        for p in store.placed {
            guard let t = store.type(p.typeID) else { continue }
            let n = makeNode(p, type: t)
            cargoRoot.addChildNode(n)
            nodes[p.id] = n
        }
    }

    private func updateHighlight() {
        for (id, n) in nodes {
            n.opacity = (selected == nil || selected == id) ? 1 : 0.55
            // 選択中だけ別の材質にして光らせる（共有ジオメトリの色は変えない）
            if id == selected {
                if n.geometry?.name != "sel", let g = n.geometry?.copy() as? SCNGeometry {
                    let m = (g.firstMaterial?.copy() as? SCNMaterial) ?? SCNMaterial()
                    m.emission.contents = UIColor.systemYellow.withAlphaComponent(0.6)
                    g.materials = [m]
                    g.name = "sel"
                    n.geometry = g
                }
            } else if n.geometry?.name == "sel", let store, let p = store.placed.first(where: { $0.id == id }),
                      let t = store.type(p.typeID) {
                n.geometry = geometry(for: p, type: t)
            }
        }
    }

    // MARK: - 操作

    private func hitCargo(at pt: CGPoint) -> UUID? {
        let hits = view.hitTest(pt, options: [.searchMode: SCNHitTestSearchMode.all.rawValue, .rootNode: cargoRoot])
        for h in hits {
            var n: SCNNode? = h.node
            while let c = n {
                if let name = c.name, let id = UUID(uuidString: name) { return id }
                n = c.parent
            }
        }
        return nil
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        let id = hitCargo(at: g.location(in: view))
        selected = (id == selected) ? nil : id
    }

    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard g === pan, editMode else { return false }
        return hitCargo(at: g.location(in: view)) != nil
    }

    /// 画面上の点から、高さ y（m）の水平面上の点（m）を求める
    private func floorPoint(_ pt: CGPoint, planeY: Float) -> SIMD3<Double>? {
        let a = view.unprojectPoint(SCNVector3(Float(pt.x), Float(pt.y), 0))
        let b = view.unprojectPoint(SCNVector3(Float(pt.x), Float(pt.y), 1))
        let dy = b.y - a.y
        guard abs(dy) > 1e-6 else { return nil }
        let t = (planeY - a.y) / dy
        guard t > 0 else { return nil }
        return SIMD3<Double>(Double(a.x + (b.x - a.x) * t), Double(planeY), Double(a.z + (b.z - a.z) * t))
    }

    /// 指の下にある点（荷物・入れ物、なければ床の高さの面）
    private func worldPoint(at pt: CGPoint) -> SIMD3<Float>? {
        if let h = view.hitTest(pt, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue]).first {
            return h.simdWorldCoordinates
        }
        if let f = floorPoint(pt, planeY: 0) { return SIMD3<Float>(Float(f.x), Float(f.y), Float(f.z)) }
        // 何もない空中：今の注視点と同じ距離の点
        guard let cam = view.pointOfView else { return nil }
        let a = view.unprojectPoint(SCNVector3(Float(pt.x), Float(pt.y), 0))
        let b = view.unprojectPoint(SCNVector3(Float(pt.x), Float(pt.y), 1))
        let dir = simd_normalize(SIMD3<Float>(b.x - a.x, b.y - a.y, b.z - a.z))
        let t = view.defaultCameraController.target
        let dist = simd_length(SIMD3<Float>(t.x, t.y, t.z) - cam.simdWorldPosition)
        return cam.simdWorldPosition + dir * dist
    }

    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        guard let cam = view.pointOfView else { return }
        switch g.state {
        case .began:
            lastPinchScale = 1
            let pt = g.numberOfTouches >= 2
                ? CGPoint(x: (g.location(ofTouch: 0, in: view).x + g.location(ofTouch: 1, in: view).x) / 2,
                          y: (g.location(ofTouch: 0, in: view).y + g.location(ofTouch: 1, in: view).y) / 2)
                : g.location(in: view)
            pinchPoint = worldPoint(at: pt)
            // 以後の回転も、拡大した場所を中心にする
            if let p = pinchPoint { view.defaultCameraController.target = SCNVector3(p.x, p.y, p.z) }
        case .changed:
            guard let p = pinchPoint, g.scale > 0 else { return }
            let factor = Float(g.scale / lastPinchScale)
            lastPinchScale = g.scale
            // カメラを指の下の点に向かってまっすぐ近づける・遠ざける（その点は指の下に残る）
            let pos = cam.simdWorldPosition
            let toCam = pos - p
            var dist = simd_length(toCam) / factor
            dist = min(max(dist, 0.05), 300)
            cam.simdWorldPosition = p + simd_normalize(toCam) * dist
        default:
            pinchPoint = nil
        }
    }

    @objc private func panned(_ g: UIPanGestureRecognizer) {
        guard let store else { return }
        let pt = g.location(in: view)
        switch g.state {
        case .began:
            guard let id = hitCargo(at: pt), let p = store.placed.first(where: { $0.id == id }) else { return }
            selected = id
            dragOriginal = p
            dragCurrent = p
            dragStartPoint = floorPoint(pt, planeY: Float(p.z / 1000))
        case .changed:
            guard let orig = dragOriginal, let start = dragStartPoint,
                  let now = floorPoint(pt, planeY: Float(orig.z / 1000)) else { return }
            let packer = Packer(container: store.container, types: Dictionary(uniqueKeysWithValues: store.cargo.map { ($0.id, $0) }))
            var c = orig
            // 10mm 単位で動かし、入れ物からはみ出さないようにする
            c.x = ((orig.x + (now.x - start.x) * 1000) / 10).rounded() * 10
            c.y = ((orig.y + (now.z - start.z) * 1000) / 10).rounded() * 10
            c.x = min(max(0, c.x), L - c.dx)
            c.y = min(max(0, c.y), W - c.dy)
            c.z = packer.restingZ(for: c, placed: store.placed, ignoring: orig.id)
            if packer.fits(c, placed: store.placed, ignoring: orig.id) {
                dragCurrent = c
                nodes[orig.id]?.position = scenePos(c)
                message = nil
            } else {
                message = tr("そこには置けません", "Can't place it there")
            }
        case .ended, .cancelled, .failed:
            if let c = dragCurrent, let i = store.placed.firstIndex(where: { $0.id == c.id }) {
                store.placed[i] = c
            }
            dragOriginal = nil
            dragCurrent = nil
            dragStartPoint = nil
            message = nil
        default:
            break
        }
    }
}

struct SceneContainerView: UIViewRepresentable {
    let controller: SceneController
    func makeUIView(context: Context) -> SCNView { controller.view }
    func updateUIView(_ uiView: SCNView, context: Context) {}
}
