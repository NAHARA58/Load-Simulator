import SwiftUI
import SceneKit
import simd

/// 3D 表示と手動配置（タップで選択、ドラッグで移動）
@MainActor
final class SceneController: NSObject, ObservableObject, UIGestureRecognizerDelegate {
    let view = SCNView()
    /// 選んでいる荷物（複数可）
    @Published var selection: Set<UUID> = [] { didSet { updateHighlight() } }
    /// 1個だけ選んでいるときのその荷物
    var selected: UUID? {
        get { selection.count == 1 ? selection.first : nil }
        set { selection = newValue.map { [$0] } ?? [] }
    }
    // 表示だけを絞り込み、積載データや当たり判定用の配置は維持する。
    @Published var visibleCargoID: UUID? {
        didSet {
            selection = []
            containerSelected = false
            if visibleCargoID != oldValue, let store {
                refreshContacts(store, in: nil)
                for unit in store.extras { refreshContacts(store, in: unit.id) }
            }
        }
    }

    private func isFilteredOut(_ id: UUID) -> Bool {
        visibleCargoID != nil && visibleCargoID != id
    }

    @Published var message: String?
    /// 複数選択：オンなら続けてタップした荷物を選びたす。オフなら1個だけ選ぶ
    @Published var multiSelect = UserDefaults.standard.bool(forKey: "multiSelect") {
        didSet {
            UserDefaults.standard.set(multiSelect, forKey: "multiSelect")
            if !multiSelect, selection.count > 1 { selection = [] }
        }
    }
    // カメラで補色のレイヤーだけ切り替える。積付・視点・再生位置は変更しない。
    @Published var highlightContacts = UserDefaults.standard.object(forKey: "highlightContacts") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(highlightContacts, forKey: "highlightContacts")
            view.pointOfView?.camera?.categoryBitMask = visibleCategories
        }
    }

    private var visibleCategories: Int {
        highlightContacts ? (1 | ContactLayer.category) : 1
    }

    /// 入れ物を選んでいる（角に白い丸を出してサイズ変更できる）
    @Published var containerSelected = false { didSet { updateHandles() } }
    /// 選んでいる入れ物。nil は1台目、追加した2台目以降は LoadUnit.id
    @Published private(set) var containerUnit: UUID?
    /// サイズ変更中の入れ物（表示用）
    @Published var liveSize: ContainerSpec?
    /// 荷物・輸送機器を動かせる（モードは1つにまとめたので常にオン）
    var editMode = true

    weak var store: PlanStore?
    private let scene = SCNScene()
    private let containerRoot = SCNNode()
    private let cargoRoot = SCNNode()
    private let contacts = ContactLayer()
    private var extraContacts: [UUID: ContactLayer] = [:]

    private func finishes(_ cargo: [CargoType]) -> [UUID: ContactShadows.Finish] {
        var result: [UUID: ContactShadows.Finish] = [:]
        for type in cargo where type.parts == nil && !isFilteredOut(type.id) {
            result[type.id] = .init(hue: type.hue, round: type.packingShape == .cylinder,
                                    bulkBag: type.isBulkBag)
        }
        return result
    }

    private func refreshContacts(_ store: PlanStore, in unit: UUID?, excluding ids: Set<UUID> = []) {
        let layer: ContactLayer
        if let unit {
            guard let current = extraContacts[unit] else { return }
            layer = current
        } else {
            layer = contacts
        }
        let items = store.items(in: unit)
        layer.node.simdPosition = origin
        layer.update(ids.isEmpty ? items : items.filter { !ids.contains($0.id) }, finishes: finishes(store.cargo))
    }

    /// ドラッグ中に「離したらここに置かれる」場所を見せる半透明の影
    private let ghostRoot = SCNNode()
    /// ドラッグ中の吸い付き先の候補（荷物の左手前の角の x, y）
    private var slots: [SIMD2<Double>] = []
    private let handleRoot = SCNNode()
    /// 背景（格闘ゲームのトレーニングステージのような白いマス目の部屋）
    private let stageRoot = SCNNode()
    /// 入れ物の内側の角（奥・左・床）のワールド座標（m）
    private var origin = SIMD3<Float>(0, 0, 0)
    private var keepOrigin = false

    // サイズ変更中の状態
    private var resizeCorner: (x: Int, y: Int, z: Int)?
    private var resizeBase: ContainerSpec?
    private var resizeBasePlaced: [Placed] = []
    private var resizeOrigin0 = SIMD3<Float>(0, 0, 0)
    private var resizeDraft: ContainerSpec?
    private var resizeDraftPlaced: [Placed] = []
    private var nodes: [UUID: SCNNode] = [:]
    private var geometryCache: [String: SCNGeometry] = [:]
    private var lastContainer: ContainerSpec?
    private var lastPlaced: [Placed] = []
    private var lastCargo: [CargoType] = []
    private var pan: UIPanGestureRecognizer!
    private var pinch: UIPinchGestureRecognizer!
    private var twoFingerPan: UIPanGestureRecognizer!
    private var lastTwoFingerPoint: CGPoint = .zero
    private var pinchPoint: SIMD3<Float>?
    /// カメラが見ている点（角度を変えるときの回転の中心）
    private var target = SIMD3<Float>(0, 0, 0)
    private var cameraPanning = false
    private var lastPanPoint: CGPoint = .zero
    private var lastPinchScale: CGFloat = 1

    // ドラッグ中の状態
    private var dragOriginal: Placed?
    /// つかんだ位置と荷物の中心のずれ（mm、床の上の向き）
    private var dragGrabOffset = SIMD2<Double>(0, 0)
    // 複数をまとめて動かしているときの状態
    private var groupLeader: Placed?
    private var groupOriginal: [Placed] = []
    private var groupCurrent: [Placed] = []
    private var dragCurrent: Placed?

    override init() {
        super.init()
        view.scene = scene
        // カメラは自前で動かす（1本指：上下左右に移動、2本指：拡大縮小、回転ボタン：角度）
        view.allowsCameraControl = false
        view.autoenablesDefaultLighting = true
        view.antialiasingMode = .multisampling4X
        view.backgroundColor = UIColor(white: 0.97, alpha: 1)
        scene.rootNode.addChildNode(stageRoot)
        buildStage()
        scene.rootNode.addChildNode(containerRoot)
        scene.rootNode.addChildNode(cargoRoot)
        scene.rootNode.addChildNode(ghostRoot)
        scene.rootNode.addChildNode(handleRoot)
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
        pinch.delegate = self
        // 2本指でなぞると角度が変わる（拡大・縮小と同時に使える）
        twoFingerPan = UIPanGestureRecognizer(target: self, action: #selector(twoFingerPanned(_:)))
        twoFingerPan.minimumNumberOfTouches = 2
        twoFingerPan.maximumNumberOfTouches = 2
        twoFingerPan.delegate = self
        view.addGestureRecognizer(twoFingerPan)
        disableDefaultPinch()

    }

    /// SceneKit 標準の拡大縮小（画面中心に向かう）を止める
    private func disableDefaultPinch() {
        for g in view.gestureRecognizers ?? [] where g is UIPinchGestureRecognizer && g !== pinch {
            g.isEnabled = false
        }
    }

    // MARK: - 座標変換（入れ物の mm → シーンの m。入れ物の中心を原点に）

    // 再生専用のコントローラには PlanStore を接続しない。
    private var previewContainer: ContainerSpec?
    private var previewNodes: [SCNNode] = []
    private var visibleCount = 0

    func preparePlayback(_ unit: LoadUnit, types: [UUID: CargoType]) {
        previewContainer = unit.container
        centerOrigin(unit.container)
        buildContainer(unit.container)
        resetCamera()
        cargoRoot.childNodes.forEach { $0.removeFromParentNode() }
        contacts.node.simdPosition = origin
        contacts.update(unit.placed, finishes: finishes(Array(types.values)))
        contacts.showSteps(0)
        cargoRoot.addChildNode(contacts.node)
        visibleCount = 0
        previewNodes = unit.placed.map { p in
            guard let type = types[p.typeID] else { return SCNNode() }
            let node = makeNode(p, type: type)
            node.isHidden = true
            cargoRoot.addChildNode(node)
            return node
        }
    }

    func showSteps(_ count: Int) {
        guard (0...previewNodes.count).contains(count) else { return }
        if count < visibleCount {
            for node in previewNodes[count..<visibleCount] { node.isHidden = true }
        } else {
            for node in previewNodes[visibleCount..<count] { node.isHidden = false }
        }
        contacts.showSteps(count)
        visibleCount = count
    }

    private var L: Double { (previewContainer ?? store?.container)?.lengthMM ?? 1000 }
    private var W: Double { (previewContainer ?? store?.container)?.widthMM ?? 1000 }
    private var H: Double { (previewContainer ?? store?.container)?.heightMM ?? 1000 }

    private func scenePos(_ p: Placed) -> SCNVector3 {
        SCNVector3(origin.x + Float((p.x + p.dx / 2) / 1000),
                   origin.y + Float((p.z + p.dz / 2) / 1000),
                   origin.z + Float((p.y + p.dy / 2) / 1000))
    }

    private func centerOrigin(_ c: ContainerSpec) {
        origin = SIMD3<Float>(-Float(c.lengthMM / 2000), 0, -Float(c.widthMM / 2000))
    }

    // MARK: - シーンの更新

    func sync(force: Bool = false) {
        disableDefaultPinch()
        guard let store else { return }
        var containerChanged = false
        if force || store.container != lastContainer {
            containerChanged = true
            let firstTime = lastContainer == nil
            if keepOrigin {
                // 角をドラッグして変えたときは、見た目の位置を保つ
                keepOrigin = false
            } else {
                centerOrigin(store.container)
            }
            buildContainer(store.container)
            if force || firstTime || lastContainer?.id != store.container.id { resetCamera() }
            lastContainer = store.container
            updateHandles()
        }
        if force || containerChanged || store.extras != lastExtras || store.cargo != lastCargo {
            buildExtras(store, rebuild: force || containerChanged || store.cargo != lastCargo)
            lastExtras = store.extras
            // 選んでいた2台目以降がなくなったら閉じ、大きさが変わったら枠を合わせ直す
            if containerSelected, let unit = containerUnit {
                if bed(for: unit) == nil { containerSelected = false } else { updateHandles() }
            }
        }
        if force || store.placed != lastPlaced || store.cargo != lastCargo {
            if store.cargo != lastCargo { geometryCache.removeAll(); modelCache.removeAll() }
            buildCargo(store)
            lastPlaced = store.placed
            lastCargo = store.cargo
        }
        let valid = selection.filter { nodes[$0] != nil || extraNodes[$0] != nil }
        if valid != selection { selection = valid }
        updateHighlight()
    }

    private var playbackSize: CGSize = .zero
    private var autoFramePlayback = true

    func updatePlaybackSize(_ size: CGSize) {
        guard size != playbackSize else { return }
        playbackSize = size
        autoFramePlayback = true
        fitPlayback()
    }

    /// PDF専用のインスタンスで撮影し、操作中の視点や選択状態を維持する。
    func pdfViews(for unit: LoadUnit, types: [UUID: CargoType]) -> [UIImage] {
        view.frame = CGRect(x: 0, y: 0, width: 342, height: 360)
        view.contentScaleFactor = 2
        view.layoutIfNeeded()
        playbackSize = view.bounds.size
        stageRoot.isHidden = true
        preparePlayback(unit, types: types)
        showSteps(unit.placed.count)
        guard let node = view.pointOfView else { return [] }
        let directions: [SIMD3<Float>] = [[0.7, 0.64, -1], [0, 1, 0], [0.7, 0.64, 1]]
        return directions.map { direction in
            // 真上では扉側（+X）が紙面の下になるようにする。
            let up: SIMD3<Float> = direction.z == 0 ? [-1, 0, 0] : [0, 1, 0]
            node.simdPosition = direction
            node.simdLook(at: .zero, up: up, localFront: [0, 0, -1])
            fitPlayback(forPDF: true)
            return view.snapshot()
        }
    }

    /// 再生中の機器の八隅をカメラ座標に変換し、全てが収まる最短距離を求める。
    /// 荷物が増えても画角が変わらないように、最初から積付上限と板の厚みを含める。
    private func fitPlayback(forPDF: Bool = false) {
        guard autoFramePlayback, let spec = previewContainer, let node = view.pointOfView,
              let camera = node.camera, playbackSize.width > 0, playbackSize.height > 0 else { return }
        camera.projectionDirection = .vertical
        let w = Float(playbackSize.width), h = Float(playbackSize.height)
        let tangent = tan(Float(camera.fieldOfView) * .pi / 360)
        // 左右は6pt、上下は機器名と回転ボタンの領域を確保。
        let sx = tangent * max(1, w - (forPDF ? 24 : 12)) / h
        let sy = tangent * (1 - min(0.48, (forPDF ? 24 : 124) / h))
        let bottom = -Float(spec.deckMM > 0 ? spec.deckMM / 1000 : 0.02)
        let center = SIMD3<Float>(0, (Float(H / 1000) + bottom) / 2, 0)
        let half = SIMD3<Float>(Float(L / 2000), center.y - bottom, Float(W / 2000))
            + SIMD3<Float>(repeating: 0.008)
        let rotation = node.simdWorldOrientation
        var lower = SIMD2<Float>(repeating: -.infinity)
        var upper = SIMD2<Float>(repeating: .infinity)
        let slopes = SIMD2<Float>(sx, sy)
        for i in 0..<8 {
            let corner = SIMD3<Float>(i & 1 == 0 ? -half.x : half.x,
                                      i & 2 == 0 ? -half.y : half.y,
                                      i & 4 == 0 ? -half.z : half.z)
            let p = rotation.inverse.act(corner)
            let xy = SIMD2<Float>(p.x, p.y)
            // |座標 - 視点のずれ| <= (距離 - 手前への突出量) × 画角の傾き
            lower = simd_max(lower, xy + slopes * p.z)
            upper = simd_min(upper, xy - slopes * p.z)
        }
        let required = (lower - upper) / (2 * slopes)
        let distance = max(required.x, required.y) + 0.01
        let offset = (lower + upper) * 0.5
        target = center + rotation.act(SIMD3<Float>(offset.x, offset.y, 0))
        node.simdWorldPosition = target + rotation.act(SIMD3<Float>(0, 0, distance))
    }

    // SwiftUI のレイアウト確定後や回転時にも、手動操作前だけ画角を合わせ直す。
    private var autoFrame = true
    var sceneFrame: CGRect = .zero { didSet { if autoFrame { resetCamera() } } }
    var availableFrame: CGRect = .zero { didSet { if autoFrame { resetCamera() } } }

    func resetCamera(includeAdditional: Bool = false) {
        guard let c = previewContainer ?? store?.container else { return }
        autoFrame = true
        var size = SIMD3<Float>(Float(L / 1000), Float(H / 1000), Float(W / 1000))
        var base = origin
        // 追加積込み直後に限り、追加機器と外に並べた荷物も見せる。
        if includeAdditional, let store, previewContainer == nil {
            var minimum = SIMD3<Float>.zero
            for slot in extraSlots {
                minimum = simd_min(minimum, slot.min)
                size = simd_max(size, slot.max)
            }
            for p in store.placed where p.outside {
                size = simd_max(size, SIMD3<Float>(Float(p.maxX/1000), Float(p.maxZ/1000), Float(p.maxY/1000)))
            }
            base += minimum
            size -= minimum
        }
        let maxDim = max(size.x, size.y, size.z)
        let cam = SCNNode()
        cam.camera = SCNCamera()
        cam.camera?.categoryBitMask = visibleCategories
        cam.camera?.zNear = 0.01
        cam.camera?.zFar = 500
        let fov: Float = 50
        cam.camera?.fieldOfView = CGFloat(fov)
        cam.camera?.projectionDirection = .vertical
        target = base + size / 2
        let offset = SIMD3<Float>(maxDim * 0.75, maxDim * 0.7 + size.y / 2, maxDim * 0.95)
        cam.simdPosition = target + offset
        cam.simdLook(at: target, up: [0, 1, 0], localFront: [0, 0, -1])

        // 確認画面は操作パネルの間、再生画面は専用の表示領域に合わせる。
        if previewContainer == nil, !sceneFrame.isEmpty {
            let area = availableFrame.intersection(sceneFrame)
            let frame = area.height > 40 ? area : sceneFrame
            let deck = Float(max(c.deckMM, 20) / 1000)
            target.y -= deck / 2
            var half = size / 2
            half.y += deck / 2
            let focal = Float(sceneFrame.height) / (2 * tan(fov * .pi / 360))
            let scaleX = Float(frame.width) * 0.46 / focal
            let scaleY = Float(frame.height) * 0.46 / focal
            let shift = Float(sceneFrame.midY - frame.midY) / focal
            let back = simd_normalize(offset)
            let up = cam.simdWorldUp
            let right = cam.simdWorldRight
            // 透視投影で手前の角ほど大きく映るため、床板を含む8頂点ごとに必要な距離を求める。
            var distance: Float = 0
            for x in [-half.x, half.x] {
                for y in [-half.y, half.y] {
                    for z in [-half.z, half.z] {
                        let corner = SIMD3<Float>(x, y, z)
                        let depth = simd_dot(corner, back)
                        let dx = abs(simd_dot(corner, right)) / scaleX
                        let dy = abs(simd_dot(corner, up) + shift * depth) / scaleY
                        distance = max(distance, depth + max(dx, dy))
                    }
                }
            }
            target -= up * (shift * distance)
            cam.simdPosition = target + back * distance
            cam.camera?.zFar = max(500, Double(distance + maxDim * 2))
        }
        scene.rootNode.childNodes.filter { $0.camera != nil }.forEach { $0.removeFromParentNode() }
        scene.rootNode.addChildNode(cam)
        view.pointOfView = cam
        autoFramePlayback = true
        fitPlayback()
        if includeAdditional { autoFrame = false }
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

    // MARK: - 背景のステージ

    /// 4m 四方のマス目の絵（1m ごとの細い線、4m ごとの太い線、マスの中心に「＋」）
    private static func gridImage() -> UIImage {
        let px: CGFloat = 1024, m = px / 4
        let r = UIGraphicsImageRenderer(size: CGSize(width: px, height: px))
        return r.image { ctx in
            let g = ctx.cgContext
            UIColor(white: 0.95, alpha: 1).setFill()
            g.fill(CGRect(x: 0, y: 0, width: px, height: px))
            // 1m ごとの細い線
            UIColor(white: 0.80, alpha: 1).setFill()
            for i in 1..<4 {
                let v = CGFloat(i) * m
                g.fill(CGRect(x: v - 1, y: 0, width: 2, height: px))
                g.fill(CGRect(x: 0, y: v - 1, width: px, height: 2))
            }
            // マスの中心の「＋」
            UIColor(white: 0.62, alpha: 1).setFill()
            for i in 0..<4 {
                for j in 0..<4 {
                    let cx = (CGFloat(i) + 0.5) * m, cy = (CGFloat(j) + 0.5) * m
                    g.fill(CGRect(x: cx - 14, y: cy - 1.5, width: 28, height: 3))
                    g.fill(CGRect(x: cx - 1.5, y: cy - 14, width: 3, height: 28))
                }
            }
            // 4m ごとの太い線（並べたときにつながるよう両端に半分ずつ）
            UIColor(white: 0.55, alpha: 1).setFill()
            g.fill(CGRect(x: 0, y: 0, width: 3, height: px))
            g.fill(CGRect(x: px - 3, y: 0, width: 3, height: px))
            g.fill(CGRect(x: 0, y: 0, width: px, height: 3))
            g.fill(CGRect(x: 0, y: px - 3, width: px, height: 3))
        }
    }

    /// 床と四方の壁。壁は内側からだけ見えるので、外からのぞいても邪魔にならない
    private var stageSize: Float = 60

    private func buildStage() {
        stageRoot.childNodes.forEach { $0.removeFromParentNode() }
        let size = stageSize, wallH: Float = 16, tile: Float = 4
        let image = Self.gridImage()
        func material(_ w: Float, _ h: Float, shade: CGFloat) -> SCNMaterial {
            let mat = SCNMaterial()
            mat.diffuse.contents = image
            mat.diffuse.wrapS = .repeat
            mat.diffuse.wrapT = .repeat
            mat.diffuse.mipFilter = .linear
            mat.diffuse.maxAnisotropy = 8
            mat.diffuse.contentsTransform = SCNMatrix4MakeScale(w / tile, h / tile, 1)
            mat.multiply.contents = UIColor(white: shade, alpha: 1)
            mat.lightingModel = .constant
            mat.isDoubleSided = false
            return mat
        }
        let floor = SCNPlane(width: CGFloat(size), height: CGFloat(size))
        floor.materials = [material(size, size, shade: 1.0)]
        let fn = SCNNode(geometry: floor)
        fn.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
        stageRoot.addChildNode(fn)
        // (位置, 向き, 明るさ)：奥と手前は明るめ、左右は少し暗くして角がわかるように
        let walls: [(SCNVector3, Float, CGFloat)] = [
            (SCNVector3(0, wallH / 2, -size / 2), 0, 0.93),
            (SCNVector3(0, wallH / 2, size / 2), Float.pi, 0.93),
            (SCNVector3(-size / 2, wallH / 2, 0), Float.pi / 2, 0.86),
            (SCNVector3(size / 2, wallH / 2, 0), -Float.pi / 2, 0.86),
        ]
        for (pos, rotY, shade) in walls {
            let p = SCNPlane(width: CGFloat(size), height: CGFloat(wallH))
            p.materials = [material(size, wallH, shade: shade)]
            let n = SCNNode(geometry: p)
            n.position = pos
            n.eulerAngles = SCNVector3(0, rotY, 0)
            stageRoot.addChildNode(n)
        }
    }

    private func buildContainer(_ c: ContainerSpec) {
        containerRoot.childNodes.forEach { $0.removeFromParentNode() }
        // ステージの床は輸送機器の床（パレットは板）のすぐ下
        stageRoot.position = SCNVector3(0, -Float(max(c.deckMM, 20) / 1000) - 0.005, 0)
        let l = Float(c.lengthMM / 1000), w = Float(c.widthMM / 1000)
        // 入れ物の形は中心を原点に作り、ノードごと角の位置へ動かす
        containerRoot.simdPosition = origin + SIMD3<Float>(l / 2, 0, w / 2)
        containerShape(c, into: containerRoot)
    }

    // MARK: - 追加積込み（2台目以降を横に並べる）

    private let extrasRoot = SCNNode()
    private var extraNodes: [UUID: SCNNode] = [:]
    private var extraRoots: [UUID: SCNNode] = [:]
    private var beds: [ExtraBed] = []
    private var drop: CargoDrop?
    private var dragSource: UUID?

    var selectedUnit: UUID? {
        guard let id = selection.first else { return nil }
        return store?.unitID(of: id)
    }

    private func bed(for unit: UUID?) -> ExtraBed? {
        beds.first { $0.id == unit }
    }
    private var lastExtras: [LoadUnit]?

    // 機器名を含む区画。座標は最初の機器の奥の角を基準にする。
    private struct ExtraSlot {
        let min, max: SIMD3<Float>
    }
    private var extraSlots: [ExtraSlot] = []

    private func layoutExtras(_ units: [LoadUnit]) {
        let span = max(4.5, Float(units.map { $0.container.lengthMM }.max() ?? 0) / 1000)
        let pitch = span + 1
        let center = Float(L / 2000)
        // 一列で奥の壁に届く場合は、中央・左・右の順に列を増やす。
        // 長さの違う機器でも、各列の奥行きと左右の端が壁の内側に収まる配置を選ぶ。
        var bestRadius = Float.infinity
        var best: [ExtraSlot] = []
        for columns in stride(from: 1, through: max(1, units.count + 1), by: 2) {
            let rows = max(1, (units.count + columns - 1) / columns)
            var z: Float = 0
            var radius: Float = 0
            var slots: [ExtraSlot] = []
            for (i, unit) in units.enumerated() {
                if i % rows == 0 { z = 0 }
                let column = i / rows
                let side = column.isMultiple(of: 2) ? 1 : -1
                let x = center + Float(side * ((column + 1) / 2)) * pitch
                let end = z
                z -= Float(unit.container.widthMM / 1000) + 1
                let height = Float(unit.container.heightMM / 1000)
                slots.append(ExtraSlot(min: [x - span / 2, 0, z], max: [x + span / 2, height, end]))
                radius = max(radius, abs(origin.x + x) + span / 2, abs(origin.z + z))
            }
            if radius < bestRadius {
                bestRadius = radius
                best = slots
            }
            if radius <= 29 || Float(columns / 2 + 1) * pitch - abs(origin.x + center) >= bestRadius { break }
        }
        extraSlots = best
        // 大型トレーラーなど、折り返しても足りない場合だけ床と壁を広げる。
        let needed = max(60, (bestRadius + 1).rounded(.up) * 2)
        if needed != stageSize {
            stageSize = needed
            buildStage()
        }
    }

    // 小さな立体文字で濁点や細い線が欠けないよう、余白付きの平面に描く。
    private func transportLabel(_ title: String, span: CGFloat) -> SCNNode {
        let font = UIFont.systemFont(ofSize: 64, weight: .bold)
        let text = NSAttributedString(string: title, attributes: [
            .font: font, .foregroundColor: Theme.accentUI
        ])
        let bounds = text.boundingRect(with: CGSize(width: CGFloat.greatestFiniteMagnitude,
                                                    height: CGFloat.greatestFiniteMagnitude),
                                       options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).integral
        let padded = bounds.insetBy(dx: -12, dy: -12)
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(1, 2048 / max(padded.width, padded.height))
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: padded.size, format: format).image { _ in
            text.draw(with: bounds.offsetBy(dx: -padded.minX, dy: -padded.minY),
                      options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        }
        // 機器間の1mの帯に収め、隣の列にはみ出さないようにする。
        let scale = min(0.3 / font.pointSize, span / padded.width, 0.7 / padded.height)
        let plane = SCNPlane(width: padded.width * scale, height: padded.height * scale)
        let material = SCNMaterial()
        material.lightingModel = .constant
        material.diffuse.contents = image
        material.diffuse.mipFilter = .linear
        material.diffuse.maxAnisotropy = 8
        material.writesToDepthBuffer = false
        plane.materials = [material]
        return SCNNode(geometry: plane)
    }

    private func buildExtraCargo(_ unit: LoadUnit, into root: SCNNode, store: PlanStore) {
        if extraContacts[unit.id] == nil {
            let layer = ContactLayer()
            extraContacts[unit.id] = layer
            root.addChildNode(layer.node)
        }
        refreshContacts(store, in: unit.id)
        for p in unit.placed {
            guard let type = store.type(p.typeID) else { continue }
            let node = makeNode(p, type: type)
            root.addChildNode(node)
            extraNodes[p.id] = node
        }
    }

    private func buildExtras(_ store: PlanStore, rebuild: Bool) {
        // 移動だけなら、変更のない車両を作り直さない。積み替え時は移動元を先に片付ける。
        if !rebuild, let old = lastExtras, old.count == store.extras.count,
           zip(old, store.extras).allSatisfy({ $0.id == $1.id && $0.container == $1.container }) {
            let changed = old.indices.filter { old[$0].placed != store.extras[$0].placed }
            for i in changed {
                for p in old[i].placed { extraNodes.removeValue(forKey: p.id)?.removeFromParentNode() }
            }
            for i in changed {
                let unit = store.extras[i]
                if let root = extraRoots[unit.id] { buildExtraCargo(unit, into: root, store: store) }
            }
            return
        }
        if extrasRoot.parent == nil { scene.rootNode.addChildNode(extrasRoot) }
        extrasRoot.childNodes.forEach { $0.removeFromParentNode() }
        layoutExtras(store.extras)
        extraNodes.removeAll()
        extraRoots.removeAll()
        extraContacts.removeAll()
        beds.removeAll()
        for (i, u) in store.extras.enumerated() {
            let c = u.container
            let l = Float(c.lengthMM / 1000), w = Float(c.widthMM / 1000)
            let slot = extraSlots[i]
            let span = slot.max.x - slot.min.x
            let group = SCNNode()
            group.simdPosition = [slot.min.x + (span - l) / 2, 0, slot.min.z]
            let shape = SCNNode()
            shape.simdPosition = origin + SIMD3<Float>(l / 2, 0, w / 2)
            containerShape(c, into: shape)
            group.addChildNode(shape)
            let offset = SIMD2(Double(group.simdPosition.x), Double(group.simdPosition.z)) * 1000
            beds.append(ExtraBed(id: u.id, offset: offset, container: c))
            extraRoots[u.id] = group
            buildExtraCargo(u, into: group, store: store)
            // 「2台目」などの名前
            let title = tr("\(i + 2)台目：\(c.name)", "#\(i + 2): \(c.name)")
            let ln = transportLabel(title, span: CGFloat(span))
            ln.simdPosition = origin + SIMD3<Float>(l / 2, 0.02, w + 0.5)
            ln.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
            group.addChildNode(ln)
            extrasRoot.addChildNode(group)
        }
    }

    /// 輸送機器の形（床・壁・外枠・扉側の印）を root の中に作る。root の原点が床の中心
    private func containerShape(_ c: ContainerSpec, into root: SCNNode) {
        let containerRoot = root
        let l = Float(c.lengthMM / 1000), w = Float(c.widthMM / 1000), h = Float(c.heightMM / 1000)

        // 床（パレットは板の厚みも表示）
        if c.deckMM > 0 {
            let d = Float(c.deckMM / 1000)
            let deck = SCNBox(width: CGFloat(l), height: CGFloat(d), length: CGFloat(w), chamferRadius: 0.005)
            deck.firstMaterial?.diffuse.contents = UIColor(red: 0.72, green: 0.55, blue: 0.36, alpha: 1)
            let n = SCNNode(geometry: deck)
            n.name = "floor"
            n.position = SCNVector3(0, -d / 2, 0)
            containerRoot.addChildNode(n)
        } else {
            let floor = SCNBox(width: CGFloat(l), height: 0.02, length: CGFloat(w), chamferRadius: 0)
            floor.firstMaterial?.diffuse.contents = UIColor(white: 0.55, alpha: 1)
            let n = SCNNode(geometry: floor)
            n.name = "floor"
            n.position = SCNVector3(0, -0.01, 0)
            containerRoot.addChildNode(n)
        }

        // 壁（屋根付きの入れ物は奥・左右・天井を半透明で）
        if !c.openTop {
            let mat = SCNMaterial()
            mat.diffuse.contents = UIColor(white: 0.9, alpha: 0.18)
            mat.isDoubleSided = true
            mat.writesToDepthBuffer = false
            // 内寸いっぱいの荷物と同一面にならないよう、描画用の薄い壁だけを外へずらす。
            let gap: Float = 0.003
            let planes: [(CGFloat, CGFloat, SCNVector3, SCNVector3)] = [
                (CGFloat(w), CGFloat(h), SCNVector3(-l / 2 - gap, h / 2, 0), SCNVector3(0, Float.pi / 2, 0)),  // 奥
                (CGFloat(l), CGFloat(h), SCNVector3(0, h / 2, -w / 2 - gap), SCNVector3(0, 0, 0)),            // 左
                (CGFloat(l), CGFloat(h), SCNVector3(0, h / 2, w / 2 + gap), SCNVector3(0, 0, 0)),             // 右
                (CGFloat(l), CGFloat(w), SCNVector3(0, h + gap, 0), SCNVector3(-Float.pi / 2, 0, 0)),         // 天井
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
        let key = "\(t.cargoLabel?.names.en ?? t.name)-\(t.hue)-\(t.pattern?.rawValue ?? "")-\(t.packingShape)-\(t.isBulkBag)-\(p.dx)-\(p.dy)-\(p.dz)"
        if let g = geometryCache[key] { return g }
        let m = SCNMaterial()
        m.diffuse.contents = t.uiColor
        m.lightingModel = .physicallyBased
        m.roughness.contents = 0.8
        let g: SCNGeometry
        if t.packingShape == .cylinder {
            let r = CGFloat(t.diameterMM / 2000)
            let height: CGFloat
            if abs(p.dx - p.dy) < 1 { height = CGFloat(p.dz / 1000) }
            else if abs(p.dy - p.dz) < 1 { height = CGFloat(p.dx / 1000) }
            else { height = CGFloat(p.dy / 1000) }
            if t.isBulkBag {
                g = BulkBagModel.body(radius: r, height: height)
            } else if t.isDrum {
                g = CargoSurface.drum(radius: r, height: height)
            } else {
                g = SCNCylinder(radius: r, height: height)
            }
        } else {
            g = SCNBox(width: CGFloat(p.dx / 1000), height: CGFloat(p.dz / 1000), length: CGFloat(p.dy / 1000),
                       chamferRadius: CGFloat(min(p.dx, p.dy, p.dz) / 1000 * 0.03))
        }
        g.materials = [m]
        switch t.cargoLabel {
        case .fruit, .carton60, .carton80, .carton100, .carton120, .carton140, .carton160:
            guard g is SCNBox, let top = m.copy() as? SCNMaterial else { return g }
            // 上面に直接描き、積み重ねたときに線が隣の箱に突き出ないようにする。
            let canvas = CGRect(x: 0, y: 0, width: 128, height: 128)
            top.diffuse.contents = UIGraphicsImageRenderer(size: canvas.size).image { context in
                t.uiColor.setFill()
                context.fill(canvas)
                UIColor.black.withAlphaComponent(0.35).setFill()
                context.fill(p.dx >= p.dy ? canvas.insetBy(dx: 0, dy: 63)
                                         : canvas.insetBy(dx: 63, dy: 0))
            }
            g.materials = [m, m, m, m, top, m]
        default: break
        }
        PatternPaint(t.pattern, color: t.uiColor, span: CGFloat(max(p.dx,p.dy,p.dz)/1000))?.apply(g, base: m)
        geometryCache[key] = g
        return g
    }

    /// パレットごと登録した荷物：板と中の荷物をまとめて描く
    private func partsNode(_ p: Placed, type t: CargoType) -> SCNNode? {
        guard t.packingShape == .box, let parts = t.parts, !parts.isEmpty, abs(p.dz - t.heightMM) < 1 else { return nil }
        // セット全体の回転は親ノードで行い、中の荷物の位置と模様を一緒に回す。
        guard abs(p.dx - t.lengthMM) < 1, abs(p.dy - t.widthMM) < 1 else { return nil }
        let root = SCNNode()
        var pieces: [Placed] = []
        var paints: [UUID: ContactShadows.Finish] = [:]
        for part in parts {
            let x = part.x, y = part.y, dx = part.dx, dy = part.dy
            if !part.deck {
                let item = Placed(typeID: UUID(), x: x, y: y, z: part.z, dx: dx, dy: dy, dz: part.dz)
                pieces.append(item)
                paints[item.typeID] = .init(hue: part.hue, round: part.cylinder == true, bulkBag: part.bulkBag == true)
            }
            if let size = part.modelSize, !part.deck {
                let label = part.modelLabel ?? ""
                let type = CargoType(name: label, shape: part.cylinder == true ? .cylinder : .box,
                                     lengthMM: size.x, widthMM: size.y, heightMM: size.z,
                                     weightKg: 0, hue: part.hue, pattern: t.pattern ?? part.pattern,
                                     bulkBag: part.bulkBag, drum: part.drum)
                let item = Placed(typeID: type.id, x: x, y: y, z: part.z, dx: dx, dy: dy, dz: part.dz, quarterTurns: part.quarterTurns)
                let child = makeNode(item, type: type)
                child.name = nil
                child.position = SCNVector3(Float((x + dx / 2 - p.dx / 2) / 1000),
                                            Float((part.z + part.dz / 2 - p.dz / 2) / 1000),
                                            Float((y + dy / 2 - p.dy / 2) / 1000))
                root.addChildNode(child)
                continue
            }
            let m = SCNMaterial()
            m.diffuse.contents = part.deck
                ? UIColor(red: 0.72, green: 0.55, blue: 0.36, alpha: 1)
                : UIColor(hue: part.hue, saturation: 0.5, brightness: 0.9, alpha: 1)
            m.lightingModel = .physicallyBased
            m.roughness.contents = 0.8
            let c = SCNNode()
            if part.cylinder == true {
                let upright = abs(dx - dy) < 1
                let alongX = abs(dy - part.dz) < 1
                let diameter = upright ? dx : part.dz
                let height = upright ? part.dz : (alongX ? dx : dy)
                // 旧セットには荷姿の区別がないため、既定のドラム缶寸法で判定。
                let standardDrum = (diameter == 585 && height == 880) || (diameter == 460 && height == 670)
                if part.bulkBag == true {
                    c.geometry = BulkBagModel.body(radius: CGFloat(diameter / 2000), height: CGFloat(height / 1000))
                    BulkBagModel.addLoops(to: c, diameter: diameter, height: height)
                } else if part.drum ?? standardDrum {
                    c.geometry = CargoSurface.drum(radius: CGFloat(diameter / 2000), height: CGFloat(height / 1000))
                } else {
                    c.geometry = SCNCylinder(radius: CGFloat(diameter / 2000), height: CGFloat(height / 1000))
                }
                if !upright {
                    c.eulerAngles = alongX ? SCNVector3(0, 0, Float.pi / 2) : SCNVector3(Float.pi / 2, 0, 0)
                }
            } else {
                c.geometry = SCNBox(width: CGFloat(dx / 1000), height: CGFloat(part.dz / 1000), length: CGFloat(dy / 1000),
                                    chamferRadius: CGFloat(min(dx, dy, part.dz) / 1000 * 0.03))
            }
            c.geometry?.materials = [m]
            if !part.deck, let g = c.geometry, let color = m.diffuse.contents as? UIColor {
                PatternPaint(t.pattern ?? part.pattern, color: color,
                             span: CGFloat(max(dx,dy,part.dz)/1000))?.apply(g, base: m)
            }
            // 親（荷物の中心）からの位置
            c.position = SCNVector3(Float((x + dx / 2 - p.dx / 2) / 1000),
                                    Float((part.z + part.dz / 2 - p.dz / 2) / 1000),
                                    Float((y + dy / 2 - p.dy / 2) / 1000))
            root.addChildNode(c)
        }
        if pieces.count > 1 {
            let layer = ContactLayer()
            layer.update(pieces, finishes: paints)
            layer.node.simdPosition = SIMD3(-Float(p.dx / 2000), -Float(p.dz / 2000), -Float(p.dy / 2000))
            root.addChildNode(layer.node)
        }
        // 外形：見えない箱（形の欠けたところもタップで選べるように）。
        // 中の荷物の表面と同じ位置にあり、描くとちらつくため、タップの判定だけに使う。
        let shell = SCNBox(width: CGFloat(p.dx / 1000), height: CGFloat(p.dz / 1000), length: CGFloat(p.dy / 1000), chamferRadius: 0)
        let sm = SCNMaterial()
        sm.lightingModel = .constant
        sm.colorBufferWriteMask = []
        sm.writesToDepthBuffer = false
        shell.materials = [sm]
        let sn = SCNNode(geometry: shell)
        sn.renderingOrder = 5
        root.addChildNode(sn)
        return root
    }

    private var modelCache: [String: SCNNode] = [:]

    private func cargoModel(_ p: Placed, type t: CargoType) -> SCNNode? {
        guard let label = t.cargoLabel else { return nil }
        switch label {
        case .tote, .squareCan, .pail, .beer, .crate, .powder, .rice: break
        default: return nil
        }
        let key = "\(label.names.en)-\(t.hue)-\(t.pattern?.rawValue ?? "")-\(t.lengthMM)-\(t.widthMM)-\(t.heightMM)"
        if modelCache[key] == nil { modelCache[key] = CargoModel(t).build(label) }
        guard let detail = modelCache[key]?.clone() else { return nil }
        detail.simdScale = SIMD3<Float>(Float(p.dx/1000), Float(p.dz/1000), Float(p.dy/1000))
        let parent = SCNNode()
        parent.addChildNode(detail)
        return parent
    }

    /// 模様は登録時の各面に貼り、配置の向きは形状と一緒に回す。
    private func modelPose(_ p: Placed, type t: CargoType) -> (local: Placed, rotation: simd_quatf) {
        let turns = p.quarterTurns ?? 0
        var local = p
        if turns % 2 != 0 { swap(&local.dx, &local.dy) }
        var rotation = simd_quatf(angle: -Float(turns) * .pi / 2, axis: SIMD3<Float>(0, 1, 0))
        let dims = [local.dx, local.dz, local.dy]
        let width = t.packingShape == .cylinder ? t.diameterMM : t.widthMM
        let original = [t.lengthMM, t.heightMM, width]
        if dims != original {
            let axes = Self.modelAxes(dims, original: original)
            local.dx = dims[axes[0]]
            local.dz = dims[axes[1]]
            local.dy = dims[axes[2]]
            let basis = matrix_identity_float3x3
            // 登録済みパレットの自動配置は従来の (x, y) → (y, -x) を維持する。
            let palletTurn = t.parts != nil && axes == [2, 1, 0]
            let x = palletTurn ? -basis[axes[0]] : basis[axes[0]]
            let y = basis[axes[1]]
            rotation = rotation * simd_quatf(simd_float3x3(columns: (x, y, simd_cross(x, y))))
        }
        return (local, rotation)
    }

    // SceneKit の順序は長さ・高さ・幅。等辺のときは立てた向きを優先する。
    private static func modelAxes(_ dims: [Double], original: [Double]) -> [Int] {
        let permutations = [[2,1,0],[0,2,1],[2,0,1],[1,0,2],[1,2,0]]
        return permutations.first { order in
            (0..<3).allSatisfy { dims[order[$0]] == original[$0] }
        } ?? [0,1,2]
    }

    private func makeNode(_ p: Placed, type t: CargoType) -> SCNNode {
        let (local, rotation) = modelPose(p, type: t)
        let n: SCNNode
        if let model = partsNode(local, type: t) ?? cargoModel(local, type: t) {
            n = model
        } else {
            n = SCNNode(geometry: geometry(for: local, type: t))
            if t.isBulkBag {
                BulkBagModel.addLoops(to: n, diameter: t.diameterMM, height: t.heightMM)
            }
            if t.packingShape == .cylinder, abs(local.dx - local.dy) >= 1 {
                n.eulerAngles = abs(local.dy - local.dz) < 1
                    ? SCNVector3(0, 0, Float.pi / 2) : SCNVector3(Float.pi / 2, 0, 0)
            }
        }
        n.simdOrientation = rotation * n.simdOrientation
        n.name = p.id.uuidString
        n.position = scenePos(p)
        return n
    }

    private func buildCargo(_ store: PlanStore) {
        cargoRoot.childNodes.forEach { $0.removeFromParentNode() }
        nodes.removeAll()
        refreshContacts(store, in: nil)
        cargoRoot.addChildNode(contacts.node)
        for p in store.placed {
            guard let t = store.type(p.typeID) else { continue }
            let n = makeNode(p, type: t)
            cargoRoot.addChildNode(n)
            nodes[p.id] = n
        }
    }

    private var highlighted: Set<UUID> = []

    private func updateHighlight() {
        guard let store else { return }
        highlight(store.placed, in: nodes, store: store)
        for unit in store.extras { highlight(unit.placed, in: extraNodes, store: store) }
        highlighted = selection
    }

    private func highlight(_ items: [Placed], in nodes: [UUID: SCNNode], store: PlanStore) {
        for p in items {
            let id = p.id
            guard let n = nodes[id] else { continue }
            // 密着した箱を半透明で重ねると視点によって描画順が変わる。
            // 通常の面は不透明のまま、選択した荷物の発光で区別する。
            n.isHidden = isFilteredOut(p.typeID)
            guard selection.contains(id) || highlighted.contains(id) else { continue }
            // パレットごとの荷物（中身の形つき）は、中の箱をまとめて光らせる
            if n.geometry == nil {
                let selected = selection.contains(id)
                n.enumerateChildNodes { child, _ in
                    guard child.categoryBitMask != ContactLayer.category, let source = child.geometry, (source.name == "sel") != selected,
                          let g = source.copy() as? SCNGeometry else { return }
                    g.materials = source.materials.map { original in
                        let m = (original.copy() as? SCNMaterial) ?? SCNMaterial()
                        m.emission.contents = selected ? UIColor.systemYellow.withAlphaComponent(0.6) : UIColor.black
                        return m
                    }
                    g.name = selected ? "sel" : nil
                    child.geometry = g
                }
                continue
            }
            // 選択中だけ別の材質にして光らせる（共有ジオメトリの色は変えない）
            if selection.contains(id) {
                if n.geometry?.name != "sel", let g = n.geometry?.copy() as? SCNGeometry {
                    g.materials = g.materials.map { original in
                        let m = (original.copy() as? SCNMaterial) ?? SCNMaterial()
                        m.emission.contents = UIColor.systemYellow.withAlphaComponent(0.6)
                        return m
                    }
                    g.name = "sel"
                    n.geometry = g
                }
            } else if n.geometry?.name == "sel", let t = store.type(p.typeID) {
                n.geometry = geometry(for: modelPose(p, type: t).local, type: t)
            }
        }
    }

    // MARK: - 角の白い丸（サイズ変更）

    private func updateHandles() {
        handleRoot.childNodes.forEach { $0.removeFromParentNode() }
        guard containerSelected else { return }
        if let unit = containerUnit {
            // 2台目以降はどれを選んだか分かるように外枠を青く囲む（サイズは数値で変える）
            if let bed = bed(for: unit) { outline(bed) }
            return
        }
        guard let c = resizeDraft ?? store?.container else { return }
        let l = Float(c.lengthMM / 1000), w = Float(c.widthMM / 1000), h = Float(c.heightMM / 1000)
        let r = CGFloat(max(0.04, min(0.15, max(l, w, h) * 0.018)))
        let sphere = SCNSphere(radius: r)
        sphere.firstMaterial?.diffuse.contents = UIColor.white
        sphere.firstMaterial?.lightingModel = .constant
        for ix in 0...1 { for iy in 0...1 { for iz in 0...1 {
            let n = SCNNode(geometry: sphere)
            n.name = "handle-\(ix)-\(iy)-\(iz)"
            n.simdPosition = origin + SIMD3<Float>(Float(ix) * l, Float(iz) * h, Float(iy) * w)
            n.renderingOrder = 200
            n.geometry?.firstMaterial?.readsFromDepthBuffer = false
            handleRoot.addChildNode(n)
        } } }
    }

    private func outline(_ bed: ExtraBed) {
        let c = bed.container
        let lo = origin + SIMD3<Float>(Float(bed.offset.x / 1000), 0, Float(bed.offset.y / 1000))
        let size = SIMD3<Float>(Float(c.lengthMM / 1000), Float(c.heightMM / 1000), Float(c.widthMM / 1000))
        let r = CGFloat(max(0.012, min(0.03, size.max() * 0.004)))
        for axis in 0..<3 {
            let u = (axis + 1) % 3, v = (axis + 2) % 3
            for a in [Float(0), 1] { for b in [Float(0), 1] {
                var center = lo
                center[axis] += size[axis] / 2
                center[u] += size[u] * a
                center[v] += size[v] * b
                let box = SCNBox(width: axis == 0 ? CGFloat(size.x) : r * 2, height: axis == 1 ? CGFloat(size.y) : r * 2,
                                 length: axis == 2 ? CGFloat(size.z) : r * 2, chamferRadius: 0)
                box.firstMaterial?.diffuse.contents = Theme.accentUI
                box.firstMaterial?.lightingModel = .constant
                let n = SCNNode(geometry: box)
                n.simdPosition = center
                handleRoot.addChildNode(n)
            } }
        }
    }

    private func hitHandle(at pt: CGPoint) -> (x: Int, y: Int, z: Int)? {
        guard containerSelected, containerUnit == nil else { return nil }
        let hits = view.hitTest(pt, options: [.searchMode: SCNHitTestSearchMode.all.rawValue, .rootNode: handleRoot,
                                              .ignoreHiddenNodes: true])
        if let name = hits.first?.node.name, name.hasPrefix("handle-") {
            let v = name.split(separator: "-").compactMap { Int($0) }
            if v.count == 3 { return (v[0], v[1], v[2]) }
        }
        // 指で押しやすいよう、画面上で近い丸も拾う
        var best: ((Int, Int, Int), CGFloat)?
        for n in handleRoot.childNodes {
            let sp = view.projectPoint(n.position)
            let d = hypot(CGFloat(sp.x) - pt.x, CGFloat(sp.y) - pt.y)
            if d < 36, d < (best?.1 ?? .infinity), let name = n.name {
                let v = name.split(separator: "-").compactMap { Int($0) }
                if v.count == 3 { best = ((v[0], v[1], v[2]), d) }
            }
        }
        return best.map { (x: $0.0.0, y: $0.0.1, z: $0.0.2) }
    }

    private enum ContainerHit {
        case primary
        case extra(UUID)
    }

    /// タップした輸送機器。箱の中の何もない空間も含む
    private func hitContainer(at pt: CGPoint) -> ContainerHit? {
        guard let c = store?.container else { return nil }
        var boxes: [(hit: ContainerHit, spec: ContainerSpec, near: Float)] = []
        if let t = rayDistance(pt, c, at: origin) { boxes.append((.primary, c, t)) }
        for bed in beds {
            let corner = origin + SIMD3<Float>(Float(bed.offset.x / 1000), 0, Float(bed.offset.y / 1000))
            if let t = rayDistance(pt, bed.container, at: corner) { boxes.append((.extra(bed.id), bed.container, t)) }
        }
        guard let front = boxes.min(by: { $0.near < $1.near }) else {
            // 箱の外側にはみ出した外枠の線など
            return view.hitTest(pt, options: [.searchMode: SCNHitTestSearchMode.all.rawValue, .rootNode: containerRoot]).isEmpty
                ? nil : .primary
        }
        // 屋根のない荷台は向こうが見えるので、指の下に見えている床の輸送機器を優先する
        if boxes.count > 1, front.spec.openTop, let f = floorPoint(pt, planeY: origin.y) {
            let p = SIMD2(f.x - Double(origin.x), f.z - Double(origin.z)) * 1000
            if p.x >= 0, p.x <= c.lengthMM, p.y >= 0, p.y <= c.widthMM { return .primary }
            if let bed = beds.first(where: { $0.contains(p) }) { return .extra(bed.id) }
        }
        return front.hit
    }

    /// 画面の点から伸ばした線が輸送機器の箱（床〜高さの範囲）に入るまでの割合（0〜1）。通らなければ nil
    private func rayDistance(_ pt: CGPoint, _ c: ContainerSpec, at corner: SIMD3<Float>) -> Float? {
        let a = view.unprojectPoint(SCNVector3(Float(pt.x), Float(pt.y), 0))
        let b = view.unprojectPoint(SCNVector3(Float(pt.x), Float(pt.y), 1))
        let o = SIMD3<Float>(a.x, a.y, a.z)
        let d = SIMD3<Float>(b.x - a.x, b.y - a.y, b.z - a.z)
        let lo = corner - SIMD3<Float>(0, Float(c.deckMM / 1000), 0)
        let hi = corner + SIMD3<Float>(Float(c.lengthMM / 1000), Float(c.heightMM / 1000), Float(c.widthMM / 1000))
        var tMin: Float = 0, tMax: Float = 1
        for i in 0..<3 {
            if abs(d[i]) < 1e-7 {
                if o[i] < lo[i] || o[i] > hi[i] { return nil }
            } else {
                var t1 = (lo[i] - o[i]) / d[i], t2 = (hi[i] - o[i]) / d[i]
                if t1 > t2 { swap(&t1, &t2) }
                tMin = max(tMin, t1); tMax = min(tMax, t2)
                if tMin > tMax { return nil }
            }
        }
        return tMin
    }

    /// 積んだ荷物が入っている範囲（mm）
    private func extents(_ placed: [Placed], _ c: ContainerSpec) -> (minX: Double, maxX: Double, minY: Double, maxY: Double, maxZ: Double) {
        guard !placed.isEmpty else { return (c.lengthMM, 0, c.widthMM, 0, 0) }
        return (placed.map(\.x).min()!, placed.map(\.maxX).max()!,
                placed.map(\.y).min()!, placed.map(\.maxY).max()!, placed.map(\.maxZ).max()!)
    }

    private func snap(_ v: Double) -> Double { (v / 10).rounded() * 10 }

    private func resizeChanged(_ g: UIPanGestureRecognizer) {
        guard let base = resizeBase, let corner = resizeCorner else { return }
        let pt = g.location(in: view)
        let ext = extents(resizeBasePlaced.filter { !$0.outside }, base)
        // 外に出した荷物にぶつからないところまで（輸送機器の横・前後にあるものだけ数える）
        let outs = resizeBasePlaced.filter { $0.outside }
        let eps = 0.5
        let bL = base.lengthMM, bW = base.widthMM
        let gap = 100.0
        // 奥行きを +x（手前側）へ伸ばす上限
        let limXPlus = outs.filter { $0.x >= bL - eps && $0.y < bW && $0.maxY > 0 }.map { $0.x - gap }.min() ?? .infinity
        // 奥行きを −x（奥側）へ伸ばす上限（新しい長さ）
        let limXMinus = outs.filter { $0.maxX <= eps && $0.y < bW && $0.maxY > 0 }.map { bL - ($0.maxX + gap) }.min() ?? .infinity
        // 幅を +y へ伸ばす上限
        let limYPlus = outs.filter { $0.y >= bW - eps && $0.x < bL && $0.maxX > 0 }.map { $0.y - gap }.min() ?? .infinity
        // 幅を −y へ伸ばす上限（新しい幅）
        let limYMinus = outs.filter { $0.maxY <= eps && $0.x < bL && $0.maxX > 0 }.map { bW - ($0.maxY + gap) }.min() ?? .infinity
        let minSize = 100.0
        var d = base
        var shiftX = 0.0, shiftY = 0.0
        if corner.z == 0 {
            // 下の角：床の上で動かして奥行き・幅を変える
            guard let f = floorPoint(pt, planeY: resizeOrigin0.y) else { return }
            let cx = snap((f.x - Double(resizeOrigin0.x)) * 1000)
            let cy = snap((f.z - Double(resizeOrigin0.z)) * 1000)
            if corner.x == 1 {
                d.lengthMM = max(minSize, ext.maxX, min(cx, Limits.containerLength, max(bL, limXPlus)))
            } else {
                let newL = max(minSize, base.lengthMM - ext.minX, min(base.lengthMM - cx, Limits.containerLength, max(bL, limXMinus)))
                shiftX = base.lengthMM - newL
                d.lengthMM = newL
            }
            if corner.y == 1 {
                d.widthMM = max(minSize, ext.maxY, min(cy, Limits.containerWidth, max(bW, limYPlus)))
            } else {
                let newW = max(minSize, base.widthMM - ext.minY, min(base.widthMM - cy, Limits.containerWidth, max(bW, limYMinus)))
                shiftY = base.widthMM - newW
                d.widthMM = newW
            }
        } else {
            // 上の角：上下に動かして高さを変える
            let top = resizeOrigin0 + SIMD3<Float>(Float(corner.x) * Float(base.lengthMM / 1000),
                                                    Float(base.heightMM / 1000),
                                                    Float(corner.y) * Float(base.widthMM / 1000))
            let a = view.projectPoint(SCNVector3(top.x, top.y, top.z))
            let b = view.projectPoint(SCNVector3(top.x, top.y + 1, top.z))
            let pxPerM = max(1, hypot(CGFloat(b.x - a.x), CGFloat(b.y - a.y)))
            let dy = -g.translation(in: view).y
            d.heightMM = min(max(snap(base.heightMM + Double(dy / pxPerM) * 1000), max(minSize, ext.maxZ)), Limits.containerHeight)
        }
        resizeDraft = d
        resizeDraftPlaced = resizeBasePlaced.map { var q = $0; q.x -= shiftX; q.y -= shiftY; return q }
        origin = resizeOrigin0 + SIMD3<Float>(Float(shiftX / 1000), 0, Float(shiftY / 1000))
        liveSize = d
        buildContainer(d)
        for q in resizeDraftPlaced { nodes[q.id]?.position = scenePos(q) }
        updateHandles()
    }

    private func resizeEnded() {
        guard let store, var d = resizeDraft else { clearResize(); return }
        if d.category == .custom {
            store.customContainer = d
        } else {
            d.edited = true
        }
        // 荷物の座標を先に直してから入れ物を変える
        store.placed = resizeDraftPlaced
        keepOrigin = true
        store.container = d
        clearResize()
        sync()
    }

    private func clearResize() {
        resizeCorner = nil
        resizeBase = nil
        resizeDraft = nil
        resizeBasePlaced = []
        resizeDraftPlaced = []
        liveSize = nil
        updateHandles()
    }

    // MARK: - 操作

    private func hitCargo(at pt: CGPoint) -> UUID? {
        let hits = view.hitTest(pt, options: [.searchMode: SCNHitTestSearchMode.all.rawValue, .categoryBitMask: 1])
        for h in hits {
            var n: SCNNode? = h.node
            while let c = n {
                if !c.isHidden, let name = c.name, let id = UUID(uuidString: name),
                   nodes[id] === c || extraNodes[id] === c { return id }
                n = c.parent
            }
        }
        return nil
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        guard previewContainer == nil else { return }
        let pt = g.location(in: view)
        if let id = hitCargo(at: pt) {
            if multiSelect && selectedUnit == store?.unitID(of: id) {
                // 同じ荷台の荷物だけをまとめて動かす。別の車両なら選択を切り替える。
                // 複数選択オン：選んでいる荷物をタップすると外し、ほかの荷物をタップすると追加する
                if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
            } else {
                // 複数選択オフ：1個だけ選ぶ（同じ荷物をもう一度タップすると外す）
                selection = selection == [id] ? [] : [id]
            }
            containerSelected = false
        } else if editMode, hitHandle(at: pt) != nil {
            selected = nil
        } else if editMode, let hit = hitContainer(at: pt) {
            // 輸送機器をタップ：1台目は角に白い丸、2台目以降は青い枠を出す
            selected = nil
            if case .extra(let id) = hit { containerUnit = id } else { containerUnit = nil }
            containerSelected = true
        } else {
            selected = nil
            containerSelected = false
        }
    }

    func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool { true }

    func gestureRecognizer(_ g: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        // 2本指の「角度」と「拡大・縮小」は同時に効かせる
        (g === pinch && other === twoFingerPan) || (g === twoFingerPan && other === pinch)
    }

    @objc private func twoFingerPanned(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: view)
        switch g.state {
        case .began:
            lastTwoFingerPoint = t
        case .changed:
            orbit(dx: t.x - lastTwoFingerPoint.x, dy: t.y - lastTwoFingerPoint.y)
            lastTwoFingerPoint = t
        default:
            lastTwoFingerPoint = .zero
        }
    }

    /// 回転・横倒しも、その荷物のある車両内で判定する。
    func adjusted(_ item: Placed, in unit: UUID?, search: Bool = false) -> Placed? {
        guard let store else { return nil }
        var target = CargoDrop(store: store, bed: bed(for: unit), beds: beds, moving: [item])
        target.allowFloor = item.outside
        var c = item
        if !c.outside {
            c.x = max(0, min(c.x, target.container.lengthMM - c.dx))
            c.y = max(0, min(c.y, target.container.widthMM - c.dy))
        }
        if let result = target.settle(c) { return result }
        return search ? nearestValid(c, target: target) : nil
    }

    private var invalidDropMessage: String {
        drop?.overweight == true ? tr("積載可能重量を超えます", "Exceeds the max load")
            : tr("そこには置けません", "Can't place it there")
    }

    private func beginDrag(_ p: Placed, at pt: CGPoint, store: PlanStore) {
        dragSource = selectedUnit
        let source = bed(for: dragSource)
        let offset = source?.offset ?? .zero
        let f = surfacePoint(pt, excluding: selection)
        dragGrabOffset = offset + SIMD2(p.x + p.dx / 2 - f.x, p.y + p.dy / 2 - f.y)
        let moving = selection.count == 1 ? [p] : store.items(in: dragSource).filter { selection.contains($0.id) }
        if moving.count > 1 {
            groupOriginal = moving
            groupCurrent = moving
            groupLeader = p
        } else {
            dragOriginal = p
            dragCurrent = p
        }
        drop = CargoDrop(store: store, bed: source, beds: beds, moving: moving)
        slots = buildSlots(dx: p.dx, dy: p.dy)
        for q in moving { (nodes[q.id] ?? extraNodes[q.id])?.isHidden = true }
        refreshContacts(store, in: dragSource, excluding: selection)
        showGhost(moving, valid: true)
    }

    /// 指の下のワールド座標を、移動先の荷台のローカル座標に変換する。
    private func dragCandidate(_ p: Placed, surface: SIMD3<Double>, store: PlanStore) -> Placed {
        let center = SIMD2(surface.x, surface.y) + dragGrabOffset
        let destination = beds.first { $0.contains(center) }
        if destination?.id != drop?.bed?.id {
            let moving = groupOriginal.isEmpty ? [p] : groupOriginal
            drop = CargoDrop(store: store, bed: destination, beds: beds, moving: moving)
            slots = buildSlots(dx: p.dx, dy: p.dy)
        }
        // 荷台の上で空きがない場合、近傍探索で勝手に壁の外へ降ろさない。
        let overMain = center.x >= 0 && center.x <= store.container.lengthMM &&
            center.y >= 0 && center.y <= store.container.widthMM
        drop?.allowFloor = !overMain && destination == nil
        let local = center - (destination?.offset ?? .zero)
        var c = p
        c.x = local.x - c.dx / 2
        c.y = local.y - c.dy / 2
        return c
    }

    /// 指の下にある荷物の面か床の点（輸送機器の座標、mm）。つかんでいる荷物と壁・天井は無視する
    private func surfacePoint(_ pt: CGPoint, excluding ids: Set<UUID>) -> SIMD3<Double> {
        let hits = view.hitTest(pt, options: [.searchMode: SCNHitTestSearchMode.all.rawValue, .categoryBitMask: 1])
        for h in hits {
            var n: SCNNode? = h.node
            var accept = false
            while let cur = n {
                if cur.name == "floor" { accept = true; break }
                if let name = cur.name, let hid = UUID(uuidString: name) { accept = !ids.contains(hid); break }
                n = cur.parent
            }
            guard accept else { continue }
            let w = h.simdWorldCoordinates
            return SIMD3(Double(w.x - origin.x) * 1000, Double(w.z - origin.z) * 1000, Double(w.y - origin.y) * 1000)
        }
        // 何もなければ床の高さの面
        if let g = floorPoint(pt, planeY: origin.y) {
            return SIMD3((g.x - Double(origin.x)) * 1000, (g.z - Double(origin.z)) * 1000, 0)
        }
        return SIMD3(0, 0, 0)
    }

    /// 近くの荷物や壁の端に 5cm 以内なら、ぴったりそろえる
    private func snapped(_ c0: Placed) -> Placed {
        guard let drop else { return c0 }
        let L = drop.container.lengthMM, W = drop.container.widthMM
        var c = c0
        let tol = 50.0
        var xs: [Double] = [0, L], ys: [Double] = [0, W]
        let pool = drop.fitsOutside(c) ? drop.outside : drop.inside
        for p in pool where p.id != c.id { xs += [p.x, p.maxX]; ys += [p.y, p.maxY] }
        func best(_ lo: Double, _ size: Double, _ edges: [Double]) -> Double {
            var out = lo, bestD = tol
            for e in edges {
                if abs(lo - e) < bestD { bestD = abs(lo - e); out = e }
                if abs(lo + size - e) < bestD { bestD = abs(lo + size - e); out = e - size }
            }
            return out
        }
        c.x = best(c.x, c.dx, xs)
        c.y = best(c.y, c.dy, ys)
        return c
    }

    /// 選んだ荷物をまとめて (tx, ty) だけ動かした結果。並びと高さの差はそのままにする。置けなければ nil
    private func movedGroup(_ tx: Double, _ ty: Double) -> [Placed]? {
        guard let drop else { return nil }
        var moved = groupOriginal.map { var q = $0; q.x += tx; q.y += ty; return q }
        let allInside = moved.allSatisfy { drop.fitsInside($0) }
        let allOutside = moved.allSatisfy { drop.fitsOutside($0) }
        guard allInside ? !drop.overweight : allOutside else { return nil }
        let pool = allInside ? drop.inside : drop.outside
        let packer = drop.packer
        let base = groupOriginal.map(\.z).min() ?? 0
        var newBase = 0.0
        for q in moved { newBase = max(newBase, packer.restingZ(for: q, placed: pool, ignoring: nil) - (q.z - base)) }
        for i in moved.indices {
            moved[i].z = newBase + (groupOriginal[i].z - base)
            moved[i].outside = allOutside
        }
        if allOutside {
            // 外では下に支えがないと浮いてしまうので、1個ずつ重力どおりに下ろす
            let dropped = Placed.dropOutside(pool + moved)
            let ids2 = Set(moved.map(\.id))
            moved = moved.map { m in dropped.first { $0.id == m.id && ids2.contains($0.id) } ?? m }
        }
        for q in moved where pool.contains(where: { q.overlaps($0) }) { return nil }
        if allInside {
            if moved.contains(where: { $0.maxZ > drop.container.heightMM + 0.5 }) { return nil }
            for q in moved where !packer.supported(q, placed: pool + moved, ignoring: q.id) { return nil }
        }
        return moved
    }

    private func nearestGroup(_ tx: Double, _ ty: Double) -> [Placed]? {
        var r = 20.0
        let dirs: [(Double, Double)] = [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1)]
        while r <= 400 {
            for (ux, uy) in dirs {
                if let m = movedGroup(tx + ux * r, ty + uy * r) { return m }
            }
            r *= 1.6
        }
        return nil
    }

    /// 画面上で、選んだ荷物の見た目の範囲を少し広げた中に指があれば、その荷物（一番近いもの）
    private func nearSelected(_ pt: CGPoint) -> UUID? {
        guard let store, !selection.isEmpty else { return nil }
        let margin: CGFloat = 36
        var best: (UUID, CGFloat)?
        let unit = selectedUnit
        let offset = bed(for: unit)?.offset ?? .zero
        for p in store.items(in: unit) where selection.contains(p.id) {
            var minX = CGFloat.infinity, maxX = -CGFloat.infinity, minY = CGFloat.infinity, maxY = -CGFloat.infinity
            for cx in [p.x, p.maxX] { for cy in [p.y, p.maxY] { for cz in [p.z, p.maxZ] {
                let w = SCNVector3(origin.x + Float((cx + offset.x) / 1000), origin.y + Float(cz / 1000), origin.z + Float((cy + offset.y) / 1000))
                let s = view.projectPoint(w)
                minX = min(minX, CGFloat(s.x)); maxX = max(maxX, CGFloat(s.x))
                minY = min(minY, CGFloat(s.y)); maxY = max(maxY, CGFloat(s.y))
            } } }
            guard pt.x >= minX - margin, pt.x <= maxX + margin, pt.y >= minY - margin, pt.y <= maxY + margin else { continue }
            let d = hypot(pt.x - (minX + maxX) / 2, pt.y - (minY + maxY) / 2)
            if best == nil || d < best!.1 { best = (p.id, d) }
        }
        return best?.0
    }

    // MARK: - 置く予定の影と吸い付き先

    /// 半透明の影を出す（置ける：水色、置けない：赤）
    private func showGhost(_ items: [Placed], valid: Bool) {
        ghostRoot.childNodes.forEach { $0.removeFromParentNode() }
        guard let store else { return }
        let offset = drop?.bed?.offset ?? .zero
        ghostRoot.simdPosition = SIMD3(Float(offset.x / 1000), 0, Float(offset.y / 1000))
        let color = valid ? Theme.accentUI : UIColor.systemRed
        for p in items {
            guard let t = store.type(p.typeID) else { continue }
            // ドラッグ中の影は外形だけなので、毎フレーム全パーツを生成しない。
            let n = t.parts == nil ? makeNode(p, type: t) : SCNNode()
            n.position = scenePos(p)
            n.name = nil   // 荷物として当たり判定されないように
            let m = SCNMaterial()
            m.diffuse.contents = color.withAlphaComponent(0.5)
            m.emission.contents = color.withAlphaComponent(0.25)
            m.lightingModel = .constant
            m.writesToDepthBuffer = false
            // 中身の形つきの荷物は外形の箱で影を出す
            if n.geometry == nil { n.eulerAngles = SCNVector3Zero }
            let g = (n.geometry?.copy() as? SCNGeometry)
                ?? SCNBox(width: CGFloat(p.dx / 1000), height: CGFloat(p.dz / 1000), length: CGFloat(p.dy / 1000), chamferRadius: 0)
            n.childNodes.forEach { $0.removeFromParentNode() }
            g.materials = [m]
            n.geometry = g
            n.renderingOrder = 10
            ghostRoot.addChildNode(n)
        }
    }

    private func clearGhost() {
        ghostRoot.childNodes.forEach { $0.removeFromParentNode() }
    }

    /// 吸い付き先の候補：輸送機器の四隅と、ほかの荷物の角にぴったり付く位置・真上に重ねる位置
    private func buildSlots(dx: Double, dy: Double) -> [SIMD2<Double>] {
        guard let drop else { return [] }
        let L = drop.container.lengthMM, W = drop.container.widthMM
        var s: [SIMD2<Double>] = [SIMD2(0, 0), SIMD2(L - dx, 0), SIMD2(0, W - dy), SIMD2(L - dx, W - dy)]
        for q in drop.inside + drop.outside {
            s += [SIMD2(q.x, q.y),                         // 真上にそろえて重ねる
                  SIMD2(q.maxX - dx, q.maxY - dy),         // 真上（反対の角でそろえる）
                  SIMD2(q.maxX, q.y), SIMD2(q.x - dx, q.y),  // 前後にくっつける
                  SIMD2(q.x, q.maxY), SIMD2(q.x, q.y - dy),  // 左右にくっつける
                  SIMD2(q.maxX, q.maxY - dy), SIMD2(q.x - dx, q.maxY - dy),
                  SIMD2(q.maxX - dx, q.maxY), SIMD2(q.maxX - dx, q.y - dy)]
            if !q.outside {
                s += [SIMD2(q.maxX, 0), SIMD2(q.maxX, W - dy), SIMD2(0, q.maxY), SIMD2(L - dx, q.maxY)]
            }
        }
        var seen = Set<String>()
        return s.filter { seen.insert("\(Int($0.x.rounded())),\(Int($0.y.rounded()))").inserted }
    }

    /// 指の位置の近くにある吸い付き先のうち、置けるもので一番近いもの
    private func slotPick(_ c: Placed) -> Placed? {
        let r = max(150, max(c.dx, c.dy) * 0.5)
        let near = slots.map { ($0, hypot($0.x - c.x, $0.y - c.y)) }
            .filter { $0.1 <= r }
            .sorted { $0.1 < $1.1 }
            .prefix(16)
        for (s, _) in near {
            var t = c
            t.x = s.x; t.y = s.y
            if let ok = drop?.settle(t) { return ok }
        }
        return nil
    }

    private func slotPickGroup(_ leader: Placed, _ lx: Double, _ ly: Double) -> [Placed]? {
        let r = max(150, max(leader.dx, leader.dy) * 0.5)
        let near = slots.map { ($0, hypot($0.x - lx, $0.y - ly)) }
            .filter { $0.1 <= r }
            .sorted { $0.1 < $1.1 }
            .prefix(16)
        for (s, _) in near {
            if let m = movedGroup(s.x - leader.x, s.y - leader.y) { return m }
        }
        return nil
    }

    private func nearestValid(_ c: Placed, target: CargoDrop) -> Placed? {
        let maxR = max(c.dx, c.dy) * 1.0
        var r = 20.0
        let dirs: [(Double, Double)] = [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1)]
        while r <= maxR {
            for (ux, uy) in dirs {
                var t = c
                t.x += ux * r; t.y += uy * r
                if let ok = target.settle(t) { return ok }
            }
            r *= 1.6
        }
        return nil
    }

    /// 画面を1本指でなぞったとき：全体を上下左右に動かす
    private func panCamera(by d: CGPoint) {
        autoFrame = false
        guard let cam = view.pointOfView else { return }
        let right = cam.simdWorldRight, up = cam.simdWorldUp
        let a = view.projectPoint(SCNVector3(target.x, target.y, target.z))
        let tb = target + right
        let b = view.projectPoint(SCNVector3(tb.x, tb.y, tb.z))
        let pxPerM = max(Float(hypot(CGFloat(b.x - a.x), CGFloat(b.y - a.y))), 1)
        let move = (-right * Float(d.x) + up * Float(d.y)) / pxPerM
        cam.simdWorldPosition += move
        target += move
    }

    /// 回転ボタンをドラッグしたとき：左右で水平に回り、上下で見下ろす角度を変える
    func orbit(dx: CGFloat, dy: CGFloat) {
        autoFrame = false
        guard let cam = view.pointOfView else { return }
        var offset = cam.simdWorldPosition - target
        let dist = simd_length(offset)
        guard dist > 1e-4 else { return }
        offset = simd_quatf(angle: -Float(dx) * 0.01, axis: [0, 1, 0]).act(offset)
        let right = simd_normalize(simd_cross([0, 1, 0], offset))
        let tilted = simd_quatf(angle: Float(dy) * 0.01, axis: right).act(offset)
        let elevation = asin(max(-1, min(1, tilted.y / dist)))
        if elevation > 0.03 && elevation < 1.55 { offset = tilted }
        cam.simdWorldPosition = target + offset
        cam.simdLook(at: target, up: [0, 1, 0], localFront: [0, 0, -1])
        fitPlayback()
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
        if let h = view.hitTest(pt, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue, .categoryBitMask: 1]).first {
            return h.simdWorldCoordinates
        }
        if let f = floorPoint(pt, planeY: 0) { return SIMD3<Float>(Float(f.x), Float(f.y), Float(f.z)) }
        // 何もない空中：今の注視点と同じ距離の点
        guard let cam = view.pointOfView else { return nil }
        let a = view.unprojectPoint(SCNVector3(Float(pt.x), Float(pt.y), 0))
        let b = view.unprojectPoint(SCNVector3(Float(pt.x), Float(pt.y), 1))
        let dir = simd_normalize(SIMD3<Float>(b.x - a.x, b.y - a.y, b.z - a.z))
        let t = target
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

        case .changed:
            guard let p = pinchPoint, g.scale > 0 else { return }
            autoFrame = false
            if previewContainer != nil { autoFramePlayback = false }
            let factor = Float(g.scale / lastPinchScale)
            lastPinchScale = g.scale
            // カメラを指の下の点に向かってまっすぐ近づける・遠ざける（その点は指の下に残る）
            let pos = cam.simdWorldPosition
            let toCam = pos - p
            var dist = simd_length(toCam) / factor
            dist = min(max(dist, 0.05), 300)
            let k = dist / max(simd_length(toCam), 1e-5)
            cam.simdWorldPosition = p + toCam * k
            // 回転の中心も同じ割合で寄せる（向きは変わらない）
            target = p + (target - p) * k
        default:
            pinchPoint = nil
        }
    }

    @objc private func panned(_ g: UIPanGestureRecognizer) {
        if previewContainer != nil {
            let delta = g.translation(in: view)
            autoFramePlayback = false
            panCamera(by: delta)
            g.setTranslation(.zero, in: view)
            return
        }
        guard let store else { return }
        let pt = g.location(in: view)
        switch g.state {
        case .began:
            cameraPanning = false
            if editMode, let corner = hitHandle(at: pt) {
                resizeCorner = corner
                resizeBase = store.container
                resizeBasePlaced = store.placed
                resizeOrigin0 = origin
                store.record()
                resizeDraft = store.container
                resizeDraftPlaced = store.placed
                liveSize = store.container
                return
            }
            // 選んでいる荷物をつかんだときだけ荷物を動かす。それ以外は全体を動かす
            // カメラを引いていて荷物が小さく見えても、選んだ荷物の近く（画面上で少し広めの範囲）なら荷物をつかむ
            // 複数選択オフのときは、選んでいない荷物でも触ったらそのまま選んで動かす（タップで選ぶ手間をなくす）
            let start = CGPoint(x: pt.x - g.translation(in: view).x, y: pt.y - g.translation(in: view).y)
            let grabbed: UUID? = {
                if let id = hitCargo(at: start) ?? hitCargo(at: pt) {
                    if selection.contains(id) { return id }
                    if editMode && !multiSelect {
                        selection = [id]
                        containerSelected = false
                        return id
                    }
                }
                return nearSelected(pt)
            }()
            guard editMode, let id = grabbed,
                  let p = store.items(in: selectedUnit).first(where: { $0.id == id }) else {
                cameraPanning = true
                lastPanPoint = pt
                return
            }
            // 抜き取り禁止：上に荷物が載っている荷物は動かせない
            if store.hasLoadOnTop(selection, in: selectedUnit) {
                message = PlanStore.loadOnTopMessage
                return
            }
            beginDrag(p, at: pt, store: store)
        case .changed:
            if cameraPanning {
                panCamera(by: CGPoint(x: pt.x - lastPanPoint.x, y: pt.y - lastPanPoint.y))
                lastPanPoint = pt
                return
            }
            if resizeCorner != nil { resizeChanged(g); return }
            if let leader = groupLeader {
                let f = surfacePoint(pt, excluding: selection)
                let l = dragCandidate(leader, surface: f, store: store)
                let tx = l.x - leader.x, ty = l.y - leader.y
                if let moved = slotPickGroup(leader, l.x, l.y) ?? movedGroup(tx, ty) ?? nearestGroup(tx, ty) {
                    groupCurrent = moved
                    showGhost(moved, valid: true)
                    message = nil
                } else {
                    groupCurrent = []   // 置けない場所で離したら動かさない
                    showGhost(groupOriginal.map { var q = $0; q.x += tx; q.y += ty; return q }, valid: false)
                    message = invalidDropMessage
                }
                return
            }
            guard let orig = dragOriginal else { return }
            // 指の下にある面（荷物の上面・床）に、つかんだ位置がついてくるように置く
            let f = surfacePoint(pt, excluding: [orig.id])
            let c = dragCandidate(orig, surface: f, store: store)
            guard let drop else { return }
            let aligned = snapped(c)
            if let ok = slotPick(c) ?? drop.settle(aligned) ?? nearestValid(aligned, target: drop) {
                dragCurrent = ok
                showGhost([ok], valid: true)
                message = nil
            } else {
                dragCurrent = nil   // 置けない場所で離したら動かさない
                var bad = c
                bad.z = max(0, f.z)
                showGhost([bad], valid: false)
                message = invalidDropMessage
            }
        case .ended, .cancelled, .failed:
            if cameraPanning { cameraPanning = false; return }
            if resizeCorner != nil { resizeEnded(); return }
            guard let target = drop else { return }
            if g.state == .ended {
                if groupLeader != nil, !groupCurrent.isEmpty {
                    store.move(groupCurrent, from: dragSource, to: target.bed?.id)
                } else if let c = dragCurrent {
                    store.move([c], from: dragSource, to: target.bed?.id)
                }
            }
            clearGhost()
            slots = []
            groupLeader = nil
            groupOriginal = []
            groupCurrent = []
            dragOriginal = nil
            dragCurrent = nil
            refreshContacts(store, in: dragSource)
            dragSource = nil
            drop = nil
            message = nil
            updateHighlight()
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
