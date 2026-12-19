import SwiftUI
import Combine
import ARKit
import SceneKit
import simd
import AVFoundation

struct CargoMeasureView: View {
    let add: (CargoType) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var meter = BoxMeter()
    @State private var draft: CargoType?
    @State private var confirmed: CargoType?
    @State private var denied = false
    @State private var authorized = false

    var body: some View {
        NavigationStack {
            Group {
                if !ARWorldTrackingConfiguration.isSupported {
                    ContentUnavailableView(tr("この端末ではAR計測を利用できません", "AR measurement is unavailable on this device"), systemImage: "arkit")
                } else if denied {
                    ContentUnavailableView {
                        Label(tr("カメラの使用を許可してください", "Allow camera access"), systemImage: "camera")
                    } actions: {
                        Button(tr("設定を開く", "Open Settings")) {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                UIApplication.shared.open(url)
                            }
                        }
                    }
                } else if authorized {
                    camera
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(tr("箱のAR計測", "Measure a box"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("閉じる", "Close")) { dismiss() }
                }
            }
        }
        .task(id: phase) {
            guard phase == .active, ARWorldTrackingConfiguration.isSupported else {
                meter.pause()
                return
            }
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            guard !Task.isCancelled else { return }
            denied = !allowed
            authorized = allowed
            if allowed && draft == nil { meter.start() }
        }
        .onDisappear { meter.pause() }
        .sheet(item: $draft, onDismiss: {
            if let confirmed {
                add(confirmed)
                dismiss()
            } else if phase == .active && authorized {
                meter.start()
            }
        }) { cargo in
            MeasuredCargoReview(cargo: cargo) { item in
                confirmed = item
                draft = nil
            }
        }
    }

    private var camera: some View {
        VStack(spacing: 0) {
            MeasureCamera(view: meter.view)
                .onReceive(Timer.publish(every: 0.2, on: .main, in: .common).autoconnect()) { _ in
                    meter.scan()
                }
                .overlay {
                    Image(systemName: "plus").font(.title.bold()).foregroundStyle(.white)
                        .shadow(color: .black, radius: 2)
                }
                .overlay(alignment: .top) {
                    Text(meter.hint).font(.headline).multilineTextAlignment(.center)
                        .padding(12).foregroundStyle(.white)
                        .background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 14))
                        .padding(8)
                }
            VStack(spacing: 8) {
                Picker("", selection: $meter.automatic) {
                    Text(tr("自動計測", "Auto")).tag(true)
                    Text(tr("手動（4点）", "Manual (4 points)")).tag(false)
                }
                .pickerStyle(.segmented)
                .onChange(of: meter.automatic) { _, _ in meter.start() }
                if let warning = meter.warning {
                    Text(warning).font(.subheadline).foregroundStyle(.red)
                }
                Text(meter.summary).font(.subheadline.monospacedDigit())
                HStack {
                    Button(tr("やり直す", "Reset")) { meter.start() }
                    Spacer()
                    Button {
                        if let result = meter.automatic ? meter.measuredBox : meter.capture() {
                            meter.pause()
                            draft = result
                        }
                    } label: {
                        Text(meter.automatic ? tr("サイズを使用", "Use size") : tr("点を記録", "Mark point") + "  \(meter.points.count + 1)/4")
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    .disabled(meter.automatic && !meter.locked)
                    if !meter.automatic {
                        Spacer()
                        Button(tr("1点戻る", "Undo")) { meter.undo() }.disabled(meter.points.isEmpty)
                    }
                }
            }
            .padding()
        }
    }
}

private struct MeasureCamera: UIViewRepresentable {
    let view: ARSCNView
    func makeUIView(context: Context) -> ARSCNView { view }
    func updateUIView(_ uiView: ARSCNView, context: Context) {}
}

@MainActor
private final class BoxMeter: NSObject, ObservableObject, ARSessionDelegate {
    let view = ARSCNView(frame: .zero)
    @Published var points: [SIMD3<Float>] = []
    @Published var warning: String?
    private let marks = SCNNode()

    @Published var automatic = true
    @Published private var sample: BoxScan?
    @Published private var count = 0
    private var running = false
    private var busy = false
    private var generation = 0
    var locked: Bool { count >= 3 }

    var measuredBox: CargoType? {
        guard locked, let size = sample?.size else { return nil }
        return CargoType(name: tr("計測した箱", "Measured box"),
                         lengthMM: Double((size.x * 1000).rounded()),
                         widthMM: Double((size.y * 1000).rounded()),
                         heightMM: Double((size.z * 1000).rounded()),
                         weightKg: 0, quantity: 1, custom: true)
    }

    func scan() {
        guard running, automatic, !locked, !busy,
              let frame = view.session.currentFrame, case .normal = frame.camera.trackingState else { return }
        busy = true
        let token = generation
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = BoxScan.detect(frame)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.busy = false
                guard token == self.generation else { return }
                self.show(result)
            }
        }
    }

    private func show(_ result: BoxScan?) {
        marks.childNodes.forEach { $0.removeFromParentNode() }
        guard let result else {
            sample = nil
            count = 0
            return
        }
        if let sample, result.matches(sample) {
            count += 1
        } else {
            count = 1
        }
        sample = result
        for i in 0..<8 {
            let from = result.corners[i]
            let next = (i / 4) * 4 + (i + 1) % 4
            for j in (i < 4 ? [next, i + 4] : [next]) {
                let to = result.corners[j]
                let line = SCNNode(geometry: SCNCylinder(radius: 0.0015, height: CGFloat(distance(from, to))))
                line.geometry?.firstMaterial?.diffuse.contents = locked ? UIColor.systemGreen : UIColor.systemOrange
                line.geometry?.firstMaterial?.lightingModel = .constant
                line.simdPosition = (from + to) / 2
                line.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: normalize(to - from))
                marks.addChildNode(line)
            }
        }
    }

    var hint: String {
        if automatic {
            if locked { return tr("寸法を固定しました。枠を確認してください", "Size locked. Check the outline.") }
            if count > 0 { return tr("計測中…", "Scanning…") }
            return tr("箱の上面と側面、周りの床を斜め上から映し、少し動かしてください", "Frame the box and floor from an angle above. Move slowly.")
        }
        switch points.count {
        case 0: return tr("床をゆっくり映し、箱の手前下の角に＋を合わせます", "Slowly scan the floor, then aim + at the nearest bottom corner.")
        case 1: return tr("最初の点から長さ方向の隣の下角に合わせます", "Aim at the adjacent bottom corner along the length.")
        case 2: return tr("最初の点から幅方向の隣の下角に合わせます", "Aim at the other bottom corner adjacent to the first point.")
        default: return tr("最初の点の真上にある箱の上角に合わせます", "Aim at the top corner directly above the first point.")
        }
    }

    var summary: String {
        if automatic, let size = sample?.size {
            let dimensions = [size.x, size.y, size.z].map { Fmt.mm(Double(($0 * 1000).rounded())) }
            return tr("長さ × 幅 × 高さ  ", "L × W × H  ") + dimensions.joined(separator: " × ") + " " + DisplayUnits.Quantity.length.symbol
        }
        guard points.count > 1 else { return tr("水平な床や台に箱を置いてください", "Place the box on a level surface.") }
        return points.dropFirst().map { Fmt.mm(Double(distance(points[0], $0)) * 1000) }.joined(separator: " × ") + " " + DisplayUnits.Quantity.length.symbol
    }

    func start() {
        running = true
        generation += 1
        sample = nil
        count = 0
        points.removeAll()
        warning = nil
        marks.childNodes.forEach { $0.removeFromParentNode() }
        if marks.parent == nil { view.scene.rootNode.addChildNode(marks) }
        view.session.delegate = self
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal]
        view.session.run(config, options: [.resetTracking, .removeExistingAnchors])
    }

    func pause() {
        generation += 1
        running = false
        view.session.pause()
    }

    nonisolated func session(_ session: ARSession, didFailWithError error: Error) {
        Task { @MainActor [weak self] in
            self?.warning = tr("計測できません。やり直してください。", "AR failed. Tap Reset to retry.")
        }
    }

    func undo() {
        guard !points.isEmpty else { return }
        points.removeLast()
        marks.childNodes.last?.removeFromParentNode()
        warning = nil
    }

    func capture() -> CargoType? {
        warning = tr("箱の周りの床をゆっくり映してください", "Slowly scan the floor around the box.")
        guard let frame = view.session.currentFrame, case .normal = frame.camera.trackingState,
              !view.bounds.isEmpty else { return nil }
        let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        let camera = frame.camera.transform.columns.3
        let eye = SIMD3<Float>(camera.x, camera.y, camera.z)
        let point: SIMD3<Float>
        if let base = points.first {
            // 底面は最初の水平面に固定。上角だけは起点を通る鉛直線に視線を投影する。
            let far = view.unprojectPoint(SCNVector3(Float(center.x), Float(center.y), 1))
            let ray = normalize(SIMD3<Float>(far.x, far.y, far.z) - eye)
            let offset = base - eye
            warning = tr("角を確認し、少し離れて合わせ直してください", "Step back and aim at the corner again.")
            if points.count == 3 {
                let horizontal = SIMD3<Float>(ray.x, 0, ray.z)
                guard length(horizontal) > 0.2 else { return nil }
                let t = dot(offset, horizontal) / simd_length_squared(horizontal)
                let hit = eye + ray * t
                guard t > 0, hypot(hit.x - base.x, hit.z - base.z) < 0.05 else { return nil }
                point = SIMD3<Float>(base.x, hit.y, base.z)
                guard point.y > base.y else { return nil }
            } else {
                guard ray.y < -0.08, offset.y < 0 else { return nil }
                let hit = eye + ray * (offset.y / ray.y)
                if points.count == 2 {
                    let axis = normalize(points[1] - base)
                    let along = dot(hit - base, axis)
                    guard abs(along) < max(0.04, distance(hit, base) * 0.2) else {
                        warning = tr("最初の点から直角になる下角を選んでください", "Choose the bottom corner at a right angle from the first edge.")
                        return nil
                    }
                    point = hit - axis * along
                } else {
                    point = hit
                }
            }
            let mm = Double(distance(base, point)) * 1000
            guard mm >= 1, mm <= Limits.cargoSize else { return nil }
            if points.count == 3 {
                return CargoType(name: tr("計測した箱", "Measured box"),
                    lengthMM: (Double(distance(base, points[1])) * 1000).rounded(),
                    widthMM: (Double(distance(base, points[2])) * 1000).rounded(),
                    heightMM: mm.rounded(), weightKg: 0, quantity: 1, custom: true)
            }
        } else {
            guard let query = view.raycastQuery(from: center, allowing: .existingPlaneGeometry, alignment: .horizontal),
                  let hit = view.session.raycast(query).first else { return nil }
            let p = hit.worldTransform.columns.3
            point = SIMD3<Float>(p.x, p.y, p.z)
        }
        warning = nil
        let marker = SCNNode(geometry: SCNSphere(radius: 0.009))
        marker.geometry?.firstMaterial?.diffuse.contents = points.isEmpty ? UIColor.systemYellow : UIColor.cyan
        marker.geometry?.firstMaterial?.lightingModel = .constant
        marker.simdPosition = point
        if let base = points.first {
            let line = SCNNode(geometry: SCNCylinder(radius: 0.0025, height: CGFloat(distance(point, base))))
            line.geometry?.firstMaterial?.diffuse.contents = UIColor.cyan
            line.geometry?.firstMaterial?.lightingModel = .constant
            line.simdPosition = (base - point) / 2
            line.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: normalize(base - point))
            marker.addChildNode(line)
        }
        marks.addChildNode(marker)
        points.append(point)
        return nil
    }
}

private struct MeasuredCargoReview: View {
    @Environment(\.dismiss) private var dismiss
    @State var cargo: CargoType
    let add: (CargoType) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(tr("名前", "Name"), text: $cargo.displayName)
                    NumberField(label: tr("長さ", "Length"), value: $cargo.lengthMM, maxValue: Limits.cargoSize)
                    NumberField(label: tr("幅", "Width"), value: $cargo.widthMM, maxValue: Limits.cargoSize)
                    NumberField(label: tr("高さ", "Height"), value: $cargo.heightMM, maxValue: Limits.cargoSize)
                } footer: {
                    Text(tr("ARの計測値は目安です。実寸を確認し、必要に応じて修正してください。",
                            "AR measurements are estimates. Verify the dimensions and correct them if needed."))
                }
                Section {
                    NumberField(label: tr("1個の重さ", "Weight each"), value: $cargo.weightKg,
                                unit: .weight, minValue: 0, maxValue: Limits.cargoWeight)
                    Stepper(tr("個数  \(cargo.quantity)", "Quantity  \(cargo.quantity)"),
                            value: $cargo.quantity, in: 1...Limits.cargoQuantity)
                } footer: {
                    Text(tr("重量は計測できません。実際の重さを入力してください。",
                            "AR cannot measure weight. Enter the actual weight."))
                }
            }
            .keyboardDone()
            .navigationTitle(tr("計測結果を確認", "Review measurements"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("再計測", "Remeasure")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("追加", "Add")) { add(cargo) }
                        .disabled(cargo.weightKg <= 0 || cargo.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
