import SwiftUI
@preconcurrency import AVFoundation
import Vision
import CoreImage

// 紙の荷物リストの撮影：シャッターを押して撮る → 四隅を確かめて「決定」
// 写真ライブラリから選んだ写真も、同じ画面で読み取る範囲を決める
// iPhone標準の書類スキャナは、自動撮影を切ったりボタンを足したりできないので、自前で用意する

/// 紙の四隅。写真の左上を (0, 0)、右下を (1, 1) とした位置
struct PaperQuad: Equatable {
    enum Corner: CaseIterable, Hashable { case topLeft, topRight, bottomRight, bottomLeft }

    var topLeft = CGPoint(x: 0, y: 0)
    var topRight = CGPoint(x: 1, y: 0)
    var bottomRight = CGPoint(x: 1, y: 1)
    var bottomLeft = CGPoint(x: 0, y: 1)

    static let whole = PaperQuad()

    subscript(corner: Corner) -> CGPoint {
        get {
            switch corner {
            case .topLeft: return topLeft
            case .topRight: return topRight
            case .bottomRight: return bottomRight
            case .bottomLeft: return bottomLeft
            }
        }
        set {
            switch corner {
            case .topLeft: topLeft = newValue
            case .topRight: topRight = newValue
            case .bottomRight: bottomRight = newValue
            case .bottomLeft: bottomLeft = newValue
            }
        }
    }

    var points: [CGPoint] { Corner.allCases.map { self[$0] } }

    /// へこみやねじれがなく、つぶれてもいない四角か
    var usable: Bool {
        let p = points
        return p.indices.allSatisfy { i in
            let a = p[i], b = p[(i + 1) % 4], c = p[(i + 2) % 4]
            return (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x) > 0.01
        }
    }

    /// 写真を左へ90度回したときの四隅
    var turnedLeft: PaperQuad {
        func turn(_ p: CGPoint) -> CGPoint { CGPoint(x: p.y, y: 1 - p.x) }
        return PaperQuad(topLeft: turn(topRight), topRight: turn(bottomRight), bottomRight: turn(bottomLeft), bottomLeft: turn(topLeft))
    }

    /// 写真の中から紙を探す。見つからなければ写真全体
    static func detect(in image: CGImage, atLeast share: CGFloat = 0.15) -> PaperQuad {
        let request = VNDetectDocumentSegmentationRequest()
        try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        guard let paper = request.results?.first, paper.confidence > 0.7,
              paper.boundingBox.width * paper.boundingBox.height > share else { return .whole }
        func corner(_ p: CGPoint) -> CGPoint { CGPoint(x: min(max(p.x, 0), 1), y: min(max(1 - p.y, 0), 1)) }
        let quad = PaperQuad(topLeft: corner(paper.topLeft), topRight: corner(paper.topRight),
                             bottomRight: corner(paper.bottomRight), bottomLeft: corner(paper.bottomLeft))
        return quad.usable ? quad : .whole
    }
}

/// 撮った写真1枚と、その中の紙の四隅
struct PaperShot: Identifiable {
    let id = UUID()
    /// 向きを直してある写真
    var image: UIImage
    var quad: PaperQuad

    /// 大きすぎる写真は、長いほうが longest ピクセルになるまで縮める。
    /// 見つけた紙が写真の paperShare より小さければ、表の一部だけを紙と間違えたとみなして写真全体を囲む
    init(image: UIImage, longest: CGFloat = .infinity, paperShare: CGFloat = 0.15) {
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let ratio = min(1, longest / max(pixels.width, pixels.height, 1))
        self.image = Self.drawn(image, size: CGSize(width: (pixels.width * ratio).rounded(), height: (pixels.height * ratio).rounded())) { size in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        quad = self.image.cgImage.map { PaperQuad.detect(in: $0, atLeast: paperShare) } ?? .whole
    }

    mutating func turnLeft() {
        let old = image, size = CGSize(width: image.size.height, height: image.size.width)
        image = Self.drawn(image, size: size) { size in
            guard let context = UIGraphicsGetCurrentContext() else { return }
            context.translateBy(x: 0, y: size.height)
            context.rotate(by: -.pi / 2)
            old.draw(in: CGRect(origin: .zero, size: old.size))
        }
        quad = quad.turnedLeft
    }

    /// 四隅に合わせて、紙を正面から見た形に直した写真
    func flattened() -> UIImage {
        guard quad != .whole, let cg = image.cgImage else { return image }
        let w = CGFloat(cg.width), h = CGFloat(cg.height)
        func corner(_ p: CGPoint) -> CIVector { CIVector(x: p.x * w, y: (1 - p.y) * h) }
        let flat = CIImage(cgImage: cg).applyingFilter("CIPerspectiveCorrection", parameters: [
            "inputTopLeft": corner(quad.topLeft), "inputTopRight": corner(quad.topRight),
            "inputBottomLeft": corner(quad.bottomLeft), "inputBottomRight": corner(quad.bottomRight),
        ])
        guard !flat.extent.isInfinite, flat.extent.width > 50, flat.extent.height > 50,
              let out = CIContext().createCGImage(flat, from: flat.extent) else { return image }
        return UIImage(cgImage: out)
    }

    private static func drawn(_ image: UIImage, size: CGSize, _ draw: @escaping (CGSize) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in draw(size) }
    }
}

/// 読み取りに渡す1枚
struct PaperPage {
    var image: UIImage
    /// 範囲を絞らず、写真全体を使う
    var whole = false
}

// MARK: - カメラ

final class PaperCameraModel: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "paper-camera")
    private var ready = false
    private var onPhoto: ((UIImage?) -> Void)?
    private(set) var device: AVCaptureDevice?

    @Published private(set) var running = false
    @Published private(set) var capturing = false
    @Published var flash = false
    var hasFlash: Bool { device?.hasFlash ?? false }

    static var available: Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        return AVCaptureDevice.default(for: .video) != nil && status != .denied && status != .restricted
    }

    /// カメラを使えなければ false を返す
    func start() async -> Bool {
        guard await AVCaptureDevice.requestAccess(for: .video) else { return false }
        let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) ?? AVCaptureDevice.default(for: .video)
        guard let camera else { return false }
        let ok = await withCheckedContinuation { (done: CheckedContinuation<Bool, Never>) in
            queue.async { [self] in
                if !ready { ready = configure(camera) }
                if ready, !session.isRunning { session.startRunning() }
                done.resume(returning: ready)
            }
        }
        await MainActor.run {
            device = camera
            running = ok
        }
        return ok
    }

    func stop() {
        queue.async { [self] in if session.isRunning { session.stopRunning() } }
        running = false
    }

    private func configure(_ camera: AVCaptureDevice) -> Bool {
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        guard let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input), session.canAddOutput(output) else { return false }
        session.addInput(input)
        session.addOutput(output)
        output.maxPhotoQualityPrioritization = .quality
        if (try? camera.lockForConfiguration()) != nil {
            if camera.isFocusModeSupported(.continuousAutoFocus) { camera.focusMode = .continuousAutoFocus }
            if camera.isExposureModeSupported(.continuousAutoExposure) { camera.exposureMode = .continuousAutoExposure }
            camera.unlockForConfiguration()
        }
        return true
    }

    func capture(angle: CGFloat, _ done: @escaping (UIImage?) -> Void) {
        guard running, !capturing else { return }
        capturing = true
        onPhoto = done
        let flash = flash
        queue.async { [self] in
            guard let connection = output.connection(with: .video), connection.isActive else {
                DispatchQueue.main.async { self.finish(nil) }
                return
            }
            if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
            let settings = AVCapturePhotoSettings()
            settings.photoQualityPrioritization = .quality
            if output.supportedFlashModes.contains(.on) { settings.flashMode = flash ? .on : .off }
            output.capturePhoto(with: settings, delegate: self)
        }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        let image = error == nil ? photo.fileDataRepresentation().flatMap(UIImage.init(data:)) : nil
        DispatchQueue.main.async { self.finish(image) }
    }

    private func finish(_ image: UIImage?) {
        capturing = false
        let done = onPhoto
        onPhoto = nil
        done?(image)
    }
}

/// カメラに写っているもの。端末の向きに合わせて回す
private struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    let device: AVCaptureDevice?
    /// 撮った写真を正しい向きにする角度
    @Binding var angle: CGFloat

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    final class Coordinator {
        var rotation: AVCaptureDevice.RotationCoordinator?
        var watch: NSKeyValueObservation?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.preview.session = session
        view.preview.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        guard let device, context.coordinator.rotation == nil else { return }
        let rotation = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: view.preview)
        context.coordinator.rotation = rotation
        let angle = $angle
        // 写真も、画面に見えているとおりの向きで撮る（机の上の紙を真上から撮ると、重力からは向きが決まらないため）
        context.coordinator.watch = rotation.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) { [weak view] r, _ in
            let value = r.videoRotationAngleForHorizonLevelPreview
            DispatchQueue.main.async {
                if let c = view?.preview.connection, c.isVideoRotationAngleSupported(value) { c.videoRotationAngle = value }
                angle.wrappedValue = value
            }
        }
    }
}

// MARK: - 画面

struct PaperCameraView: View {
    let onFinish: ([PaperPage]) -> Void
    let onCancel: () -> Void
    let onError: () -> Void
    /// 写真ライブラリから選び直す。カメラで撮るときは nil
    let onReselect: (() -> Void)?
    @StateObject private var camera = PaperCameraModel()
    @Environment(\.scenePhase) private var scenePhase
    @State private var shots: [PaperShot]
    /// 確認している写真。撮影中は nil
    @State private var index: Int?
    /// 撮り直した写真を入れる場所。nil なら最後に足す
    @State private var replacing: Int?
    @State private var angle: CGFloat = 90
    @State private var working = false
    @State private var failed = false
    @State private var confirmLeave = false

    init(shots: [PaperShot] = [], onFinish: @escaping ([PaperPage]) -> Void, onCancel: @escaping () -> Void, onError: @escaping () -> Void = {},
         onReselect: (() -> Void)? = nil) {
        _shots = State(initialValue: shots)
        _index = State(initialValue: shots.isEmpty ? nil : 0)
        self.onFinish = onFinish
        self.onCancel = onCancel
        self.onError = onError
        self.onReselect = onReselect
    }

    var body: some View {
        Group {
            if let index, shots.indices.contains(index) { adjust(index) } else { shoot }
        }
        .overlay {
            if working {
                ProgressView().controlSize(.large).tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.black.opacity(0.35))
            }
        }
        .alert(tr("撮影できませんでした", "Couldn't take the photo"), isPresented: $failed) {
            Button("OK") {}
        } message: {
            Text(tr("もう一度シャッターを押してください。", "Tap the shutter button again."))
        }
        .alert(tr("撮った写真を破棄しますか？", "Discard your photos?"), isPresented: $confirmLeave) {
            Button(tr("破棄する", "Discard"), role: .destructive, action: onCancel)
            Button(tr("キャンセル", "Cancel"), role: .cancel) {}
        }
    }

    // MARK: 撮影

    private var shoot: some View {
        VStack(spacing: 0) {
            HStack {
                Button { closeCamera() } label: { roundIcon("chevron.backward") }
                    .accessibilityLabel(tr("戻る", "Back"))
                Spacer()
                if camera.hasFlash {
                    Button { camera.flash.toggle() } label: {
                        roundIcon(camera.flash ? "bolt.fill" : "bolt.slash", on: camera.flash)
                    }
                    .accessibilityLabel(tr("フラッシュ", "Flash"))
                    .accessibilityValue(camera.flash ? tr("オン", "On") : tr("オフ", "Off"))
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            CameraPreview(session: camera.session, device: camera.running ? camera.device : nil, angle: $angle)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            VStack(spacing: 12) {
                Text(tr("紙全体が入るように撮ってください", "Fit the whole page in the frame"))
                    .font(.footnote).foregroundStyle(.white.opacity(0.85))
                Button(action: takePhoto) {
                    Circle().fill(.white).frame(width: 64, height: 64)
                        .padding(5)
                        .overlay(Circle().strokeBorder(.white, lineWidth: 3))
                        .opacity(camera.running && !camera.capturing ? 1 : 0.4)
                }
                .disabled(!camera.running || camera.capturing || working)
                .accessibilityLabel(tr("シャッター", "Shutter"))
            }
            .padding(.vertical, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.ignoresSafeArea())
        .task { if await !camera.start() { onError() } }
        .onDisappear { camera.stop() }
        .onChange(of: scenePhase) { _, phase in
            // ほかのアプリから戻ったとき
            if phase == .active, index == nil { Task { _ = await camera.start() } }
        }
    }

    private func roundIcon(_ name: String, on: Bool = false) -> some View {
        Image(systemName: name)
            .font(.body.weight(.semibold))
            .foregroundStyle(on ? .black : .white)
            .frame(width: 44, height: 44)
            .background(on ? Color.yellow : Color.white.opacity(0.18), in: Circle())
            .contentShape(Circle())
    }

    private func closeCamera() {
        // 前に撮った写真があれば、その確認に戻る
        if shots.isEmpty { onCancel() } else {
            index = min(replacing ?? shots.count - 1, shots.count - 1)
            replacing = nil
        }
    }

    private func takePhoto() {
        camera.capture(angle: angle) { photo in
            guard let photo else { failed = true; return }
            working = true
            Task {
                let shot = await Task.detached(priority: .userInitiated) { PaperShot(image: photo) }.value
                if let at = replacing, shots.indices.contains(at) {
                    shots[at] = shot
                    index = at
                } else {
                    shots.append(shot)
                    index = shots.count - 1
                }
                replacing = nil
                working = false
            }
        }
    }

    // MARK: 四隅の確認

    private func adjust(_ i: Int) -> some View {
        NavigationStack {
            VStack(spacing: 0) {
                PaperCornerEditor(image: shots[i].image, quad: $shots[i].quad)
                    .id(shots[i].id)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                VStack(spacing: 10) {
                    Text(onReselect == nil ? tr("丸い印を動かして、紙の四隅に合わせてください", "Drag the dots to the corners of the page")
                         : tr("丸い印を動かして、読み取る範囲に合わせてください", "Drag the dots around the area to read"))
                        .font(.footnote).foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center)
                    if shots.count > 1 {
                        HStack(spacing: 20) {
                            pageButton("chevron.left", tr("前の写真", "Previous photo"), to: i - 1)
                            Text("\(i + 1) / \(shots.count)").font(.subheadline.monospacedDigit()).foregroundStyle(Theme.ink)
                            pageButton("chevron.right", tr("次の写真", "Next photo"), to: i + 1)
                        }
                    }
                    HStack(spacing: 12) {
                        tool(tr("回転", "Rotate"), "rotate.left") { shots[i].turnLeft() }
                        if onReselect == nil {
                            tool(tr("もう1枚撮る", "Add a page"), "plus.viewfinder") {
                                replacing = nil
                                index = nil
                            }
                            .disabled(shots.count >= 10)
                        } else {
                            tool(tr("写真全体", "Whole photo"), "arrow.up.left.and.arrow.down.right") { shots[i].quad = .whole }
                                .disabled(shots[i].quad == .whole)
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 10)
            }
            .background(Theme.background)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { if onReselect == nil { confirmLeave = true } else { onCancel() } } label: { Image(systemName: "chevron.backward").fontWeight(.semibold) }
                        .accessibilityLabel(tr("戻る", "Back"))
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if let onReselect {
                        Button(tr("選び直す", "Reselect"), action: onReselect)
                    } else {
                        Button(tr("撮り直す", "Retake")) {
                            replacing = i
                            index = nil
                        }
                    }
                    Button(tr("決定", "Use")) { finish() }
                        .fontWeight(.bold)
                }
            }
        }
        .tint(Theme.accent)
        .disabled(working)
    }

    private func pageButton(_ icon: String, _ label: String, to page: Int) -> some View {
        Button { index = page } label: { Image(systemName: icon).frame(width: 44, height: 32) }
            .disabled(!shots.indices.contains(page))
            .accessibilityLabel(label)
    }

    private func tool(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(Theme.chip, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func finish() {
        working = true
        let shots = shots
        Task {
            let pages = await Task.detached(priority: .userInitiated) { shots.map { shot in autoreleasepool { PaperPage(image: shot.flattened(), whole: shot.quad == .whole) } } }.value
            onFinish(pages)
        }
    }
}

/// 写真の上の四隅を指で動かす。動かしている間は、その部分を拡大して見せる
private struct PaperCornerEditor: View {
    let image: UIImage
    @Binding var quad: PaperQuad
    @State private var active: PaperQuad.Corner?
    /// 動かし始めたときの位置。指が印の真上になくても、印が飛ばないようにする
    @State private var start: CGPoint?

    var body: some View {
        GeometryReader { area in
            let ratio = min(area.size.width / image.size.width, area.size.height / image.size.height)
            let size = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
            ZStack(alignment: .topLeading) {
                Image(uiImage: image).resizable().frame(width: size.width, height: size.height)
                outline(size).fill(Theme.accent.opacity(0.05))
                outline(size).stroke(Theme.accent, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                ForEach(PaperQuad.Corner.allCases, id: \.self) { corner in
                    handle(corner, size)
                }
                if let active { loupe(active, size) }
            }
            .frame(width: size.width, height: size.height)
            .coordinateSpace(name: "paper")
            .position(x: area.size.width / 2, y: area.size.height / 2)
        }
    }

    private func outline(_ size: CGSize) -> Path {
        Path { p in
            p.addLines(quad.points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) })
            p.closeSubpath()
        }
    }

    private func handle(_ corner: PaperQuad.Corner, _ size: CGSize) -> some View {
        Circle()
            .fill(.white)
            .overlay(Circle().strokeBorder(Theme.accent, lineWidth: 3))
            .frame(width: 24, height: 24)
            .opacity(active == corner ? 0.5 : 1)
            .shadow(color: .black.opacity(0.25), radius: 2)
            .frame(width: 56, height: 56)   // 指で押さえやすい広さ
            .contentShape(Circle())
            .position(x: quad[corner].x * size.width, y: quad[corner].y * size.height)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("paper"))
                    .onChanged { g in
                        let from = start ?? quad[corner]
                        start = from
                        active = corner
                        var next = quad
                        next[corner] = CGPoint(x: min(max(from.x + g.translation.width / size.width, 0), 1),
                                               y: min(max(from.y + g.translation.height / size.height, 0), 1))
                        // 四角がねじれる位置へは動かさない
                        if next.usable { quad = next }
                    }
                    .onEnded { _ in
                        active = nil
                        start = nil
                    }
            )
            .accessibilityLabel(label(corner))
    }

    private func label(_ corner: PaperQuad.Corner) -> String {
        switch corner {
        case .topLeft: return tr("左上の角", "Top left corner")
        case .topRight: return tr("右上の角", "Top right corner")
        case .bottomRight: return tr("右下の角", "Bottom right corner")
        case .bottomLeft: return tr("左下の角", "Bottom left corner")
        }
    }

    /// 指で隠れる部分を、反対側の上の隅に拡大して出す
    private func loupe(_ corner: PaperQuad.Corner, _ size: CGSize) -> some View {
        let p = quad[corner], zoom: CGFloat = 3, side: CGFloat = 120
        return ZStack {
            Color.black
            ZStack {
                Image(uiImage: image).resizable()
                outline(CGSize(width: size.width * zoom, height: size.height * zoom)).stroke(Theme.accent, lineWidth: 2)
            }
            .frame(width: size.width * zoom, height: size.height * zoom)
            .offset(x: (0.5 - p.x) * size.width * zoom, y: (0.5 - p.y) * size.height * zoom)
            Circle().strokeBorder(Theme.accent, lineWidth: 2).frame(width: 14, height: 14)
        }
        .frame(width: side, height: side)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(.white, lineWidth: 3))
        .shadow(color: .black.opacity(0.3), radius: 4)
        .position(x: p.x < 0.5 ? size.width - side / 2 - 4 : side / 2 + 4, y: side / 2 + 4)
        .allowsHitTesting(false)
    }
}
