import SwiftUI
import AVFoundation
import VisionKit
import PhotosUI

// 紙の荷物リストを撮影 → 読み取り → 確認と修正 → 荷物をまとめて作成

/// 確認画面で直せる荷物1種類。数値と単位は紙に書いてあるまま持ち、取り込むときに mm・kg へ直す
struct ScanDraft: Identifiable {
    let id = UUID()
    var include = true
    var name = ""
    var shape: CargoShape = .box
    var length: Double?
    var width: Double?
    var height: Double?
    var weight: Double?
    var quantity: Double?
    var lengthUnit: InputUnit
    var weightUnit: InputUnit
    /// 寸法の単位が紙に書いてあったか
    var unitWritten = false
    var check: Set<ScanField> = []
    /// 紙の該当部分の写し
    var strip: UIImage?

    init(record r: ScanRecord, guessed: InputUnit, strip: UIImage?) {
        name = r.name
        shape = r.cylinder ? .cylinder : .box
        length = r.length; width = r.width; height = r.height
        weight = r.weight; quantity = r.quantity
        lengthUnit = r.lengthUnit ?? guessed
        weightUnit = r.weightUnit ?? .weight
        unitWritten = r.lengthUnit != nil
        check = r.check
        self.strip = strip
    }

    private func millimeters(_ v: Double?) -> Double? {
        guard let v else { return nil }
        let mm = lengthUnit.metric(v)
        return (1...Limits.cargoSize).contains(mm) ? mm : nil
    }
    var sizeOK: Bool {
        millimeters(length) != nil && millimeters(height) != nil && (shape == .cylinder || millimeters(width) != nil)
    }
    // 空欄はそのまま取り込める。入力できない大きさの数字だけを止める
    func lengthOK(_ v: Double?) -> Bool { v == nil || millimeters(v) != nil }
    var weightOK: Bool { weight.map { (0...Limits.cargoWeight).contains(weightUnit.metric($0)) } ?? true }
    var quantityOK: Bool { quantity.map { $0 == $0.rounded() && (1...Double(Limits.cargoQuantity)).contains($0) } ?? true }
    var ready: Bool {
        lengthOK(length) && lengthOK(height) && (shape == .cylinder || lengthOK(width)) && weightOK && quantityOK
    }
    /// 名前でも数字でも、何か1つは入っている
    var hasContent: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            || [length, shape == .cylinder ? nil : width, height, weight, quantity].contains { $0 != nil }
    }

    /// 1個の容積（m³）。寸法がそろうまでは nil
    var volumeM3: Double? {
        guard sizeOK, let l = millimeters(length), let h = millimeters(height) else { return nil }
        return CargoType(name: "", shape: shape, lengthMM: l, widthMM: shape == .cylinder ? l : millimeters(width) ?? l,
                         heightMM: h, weightKg: 0, quantity: 1, hue: 0, custom: true).unitVolumeM3
    }

    /// 「70 × 140 × — cm・10 kg・3個」
    var summary: String {
        func text(_ v: Double?) -> String { v?.formatted(.number.precision(.fractionLength(0...2))) ?? "—" }
        let size = shape == .box ? [length, width, height].map(text).joined(separator: " × ")
                                 : "φ" + [length, height].map(text).joined(separator: " × ")
        return "\(size) \(lengthUnit.symbol)・\(text(weight)) \(weightUnit.symbol)・" + tr("\(text(quantity))個", "×\(text(quantity))")
    }

    func cargo(number: Int, hue: Double) -> CargoType? {
        guard ready, hasContent else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        var blanks: Set<CargoType.Blank> = []
        func size(_ v: Double?, _ blank: CargoType.Blank) -> Double {
            if let mm = millimeters(v) { return mm }
            blanks.insert(blank)
            return 1   // 空欄の印が付いている間は使われない
        }
        let l = size(length, .length), h = size(height, .height)
        let w = shape == .cylinder ? l : size(width, .width)
        if weight == nil { blanks.insert(.weight) }
        if quantity == nil { blanks.insert(.quantity) }
        var c = CargoType(name: trimmed.isEmpty ? tr("荷物 \(number)", "Item \(number)") : trimmed,
                          shape: shape, lengthMM: l, widthMM: w, heightMM: h,
                          weightKg: weight.map { weightUnit.metric($0) } ?? 0, quantity: quantity.map { Int($0) } ?? 1,
                          hue: hue, custom: true)
        if shape == .cylinder, blanks.contains(.length) { blanks.insert(.width) }
        c.blanks = blanks.isEmpty ? nil : blanks
        c.nameEdited = true
        return c
    }
}

struct ScanResult {
    var drafts: [ScanDraft] = []
    /// 荷物として扱わなかった行の写し
    var skipped: [UIImage] = []
    var guessed: InputUnit = .length
    /// 開けなかった写真の枚数
    var unopened = 0

    /// 紙の写真を順に読み取る。写真は保存せず、確認に使う部分だけを切り抜いて残す
    static func read(_ pages: [UIImage], source: ScanSource) -> ScanResult {
        var records: [(ScanRecord, UIImage?)] = []
        var out = ScanResult()
        for page in pages {
            autoreleasepool {
                guard var image = upright(page) else { return }
                let sheet: ScanPage
                switch source {
                case .camera:   // スキャナが紙をまっすぐに直している
                    guard let read = try? ScanReader.read(image) else { return }
                    sheet = read
                case .photos:
                    guard let read = try? ScanReader.readPhoto(image) else { return }
                    (image, sheet) = read
                }
                records += sheet.records.map { ($0, crop(image, $0.box)) }
                out.skipped += sheet.skipped.compactMap { crop(image, $0) }
            }
        }
        out.guessed = CargoSheetParser.guessUnit(records.map(\.0), imperial: DisplayUnits.imperial)
        out.drafts = records.map { ScanDraft(record: $0.0, guessed: out.guessed, strip: $0.1) }
        return out
    }

    /// 向きをそろえ、大きすぎる写真は読み取りに十分な大きさまで縮める
    private static func upright(_ image: UIImage) -> CGImage? {
        let pixels = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
        let longest = max(pixels.width, pixels.height)
        guard longest > 0 else { return nil }
        let ratio = min(1, 3200 / longest)
        if ratio == 1, image.imageOrientation == .up, let cg = image.cgImage { return cg }
        let size = CGSize(width: pixels.width * ratio, height: pixels.height * ratio)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }.cgImage
    }

    private static func crop(_ image: CGImage, _ box: CGRect) -> UIImage? {
        guard !box.isNull, box.width > 0, box.height > 0 else { return nil }
        let page = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let area = box.insetBy(dx: -CGFloat(image.width) * 0.02, dy: -max(8, min(box.height * 0.3, 40)))
            .intersection(page).integral
        guard area.width > 1, area.height > 1, let part = image.cropping(to: area) else { return nil }
        // 切り抜きだけを描き直し、元の大きな写真を手放せるようにする
        let ratio = min(1, 1200 / area.width)
        let size = CGSize(width: area.width * ratio, height: area.height * ratio)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIImage(cgImage: part).draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

// MARK: - 撮影と写真選び

enum ScanSource: String, Identifiable {
    case camera, photos
    var id: String { rawValue }
}

/// 紙の四隅を自動で見つけて、まっすぐに直す iPhone 標準のスキャナ。何枚でも続けて撮れる
private struct DocumentCamera: UIViewControllerRepresentable {
    let onFinish: ([UIImage]) -> Void
    let onCancel: () -> Void
    let onError: () -> Void

    static var denied: Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        return status == .denied || status == .restricted
    }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let camera = VNDocumentCameraViewController()
        camera.delegate = context.coordinator
        return camera
    }
    func updateUIViewController(_ controller: VNDocumentCameraViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        private let parent: DocumentCamera
        init(_ parent: DocumentCamera) { self.parent = parent }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            parent.onFinish((0..<scan.pageCount).map { scan.imageOfPage(at: $0) })
        }
        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) { parent.onCancel() }
        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) { parent.onError() }
    }
}

/// 写真ライブラリから選ぶ iPhone 標準の画面。アプリに渡るのは選んだ写真だけなので、許可はいらない
private struct PhotoLibrary: UIViewControllerRepresentable {
    let onPick: ([NSItemProvider]) -> Void

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 10
        config.selection = .ordered
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ controller: PHPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        private let onPick: ([NSItemProvider]) -> Void
        init(onPick: @escaping ([NSItemProvider]) -> Void) { self.onPick = onPick }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            onPick(results.map(\.itemProvider))
        }
    }

    static func load(_ item: NSItemProvider) async -> UIImage? {
        guard item.canLoadObject(ofClass: UIImage.self) else { return nil }
        return await withCheckedContinuation { done in
            _ = item.loadObject(ofClass: UIImage.self) { image, _ in done.resume(returning: image as? UIImage) }
        }
    }
}

struct CargoScanView: View {
    let source: ScanSource
    let hasCargo: Bool
    /// 作った荷物と、今の荷物と入れ替えるかどうか
    let onImport: ([CargoType], Bool) -> Void
    @Environment(\.dismiss) private var dismiss

    private enum Phase { case pick, reading, review(ScanResult), unavailable }
    @State private var phase: Phase = .pick

    var body: some View {
        switch phase {
        case .pick:
            if source == .photos {
                PhotoLibrary(onPick: open).ignoresSafeArea()
            } else if !VNDocumentCameraViewController.isSupported || DocumentCamera.denied {
                unavailable
            } else {
                DocumentCamera(onFinish: { read($0) }, onCancel: { dismiss() }, onError: { phase = .unavailable })
                    .ignoresSafeArea()
            }
        case .reading:
            VStack(spacing: 14) {
                ProgressView()
                Text(tr("紙を読み取っています…", "Reading your list…")).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
        case .review(let result):
            ScanReviewView(result: result, source: source, hasCargo: hasCargo, onRetake: { phase = .pick }) { cargo, replace in
                onImport(cargo, replace)
                dismiss()
            }
        case .unavailable:
            unavailable
        }
    }

    private func open(_ items: [NSItemProvider]) {
        guard !items.isEmpty else { dismiss(); return }
        phase = .reading
        Task {
            var pages: [UIImage] = []
            for item in items {
                if let image = await PhotoLibrary.load(item) { pages.append(image) }
            }
            read(pages, unopened: items.count - pages.count)
        }
    }

    private func read(_ pages: [UIImage], unopened: Int = 0) {
        guard !pages.isEmpty || unopened > 0 else { dismiss(); return }
        phase = .reading
        Task {
            var result = await Task.detached(priority: .userInitiated) { [source] in ScanResult.read(pages, source: source) }.value
            result.unopened = unopened
            phase = .review(result)
        }
    }

    private var unavailable: some View {
        NavigationStack {
            ContentUnavailableView {
                Label(tr("カメラを使えません", "Camera unavailable"), systemImage: "camera.fill")
            } description: {
                Text(tr("iPhoneの設定で、Cargo Fit 3Dにカメラの使用を許可してください。",
                        "Allow Cargo Fit 3D to use the camera in Settings."))
            } actions: {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    Link(tr("設定を開く", "Open Settings"), destination: url).buttonStyle(.borderedProminent)
                }
            }
            .background(Theme.background)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("閉じる", "Close")) { dismiss() } } }
        }
    }
}

// MARK: - 確認と修正

struct ScanReviewView: View {
    let source: ScanSource
    let unopened: Int
    let hasCargo: Bool
    let onRetake: () -> Void
    let onImport: ([CargoType], Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var drafts: [ScanDraft]
    @State private var skipped: [UIImage]
    @State private var commonUnit: InputUnit
    @State private var askImport = false
    @State private var leaving: Leaving?
    /// まとめて削除する（「荷物の入力」画面の編集と同じ）
    @State private var editing = false
    /// キーボードが出ている
    @State private var typing = false

    private enum Leaving { case close, retake }

    init(result: ScanResult, source: ScanSource, hasCargo: Bool, onRetake: @escaping () -> Void, onImport: @escaping ([CargoType], Bool) -> Void) {
        _drafts = State(initialValue: result.drafts)
        _skipped = State(initialValue: result.skipped)
        _commonUnit = State(initialValue: result.guessed)
        self.hasCargo = hasCargo
        self.source = source
        unopened = result.unopened
        self.onRetake = onRetake
        self.onImport = onImport
    }

    private var chosen: [ScanDraft] { drafts.filter { $0.include && $0.hasContent } }
    private var unfinished: Int { chosen.filter { !$0.ready }.count }
    private var sizeBlank: Int { chosen.filter { !$0.sizeOK }.count }
    private var hasUnwrittenUnit: Bool { drafts.contains { !$0.unitWritten } }

    var body: some View {
        NavigationStack {
            Group {
                if drafts.isEmpty && skipped.isEmpty { empty } else if editing { editList } else { list }
            }
            .background(Theme.background)
            .navigationTitle(tr("読み取り結果", "Results"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { if drafts.isEmpty { dismiss() } else { leaving = .close } } label: {
                        Image(systemName: "chevron.backward").fontWeight(.semibold)
                    }
                    .accessibilityLabel(tr("閉じる", "Close"))
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    if !drafts.isEmpty {
                        Button(editing ? tr("完了", "Done") : tr("編集", "Edit")) { withAnimation { editing.toggle() } }
                    }
                    Button(retakeTitle) { if drafts.isEmpty { onRetake() } else { leaving = .retake } }
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in typing = true }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in typing = false }
            .alert(tr("読み取った内容を破棄しますか？", "Discard these results?"),
                   isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }), presenting: leaving) { next in
                Button(tr("破棄する", "Discard"), role: .destructive) {
                    if next == .close { dismiss() } else { onRetake() }
                }
                Button(tr("キャンセル", "Cancel"), role: .cancel) {}
            }
        }
    }

    private var retakeTitle: String {
        source == .camera ? tr("撮り直す", "Retake") : tr("選び直す", "Reselect")
    }
    private var unopenedNote: String {
        tr("開けなかった写真が\(unopened)枚あります。iCloudにある写真は、通信できる場所で選び直してください。",
           "Photos that couldn't be opened: \(unopened). If they are in iCloud, connect to the internet and select them again.")
    }

    private var empty: some View {
        ContentUnavailableView {
            Label(tr("荷物を読み取れませんでした", "No cargo found"), systemImage: "doc.text.magnifyingglass")
        } description: {
            Text((unopened > 0 ? unopenedNote + "\n\n" : "")
                + (source == .camera
                    ? tr("明るい場所で、紙全体が入るように撮ってください。\n", "Use good light and fit the whole page in the frame. ")
                    : tr("文字がはっきり写った写真を選んでください。\n", "Choose a photo where the writing is clear. "))
                + tr("1行に1種類ずつ、次のように書くと読み取りやすくなります。\n\n",
                     "Write one item per line, like this:\n\n") + CargoScanExample.text)
        } actions: {
            Button(retakeTitle, action: onRetake).buttonStyle(.borderedProminent)
        }
    }

    /// 1種類を1行に縮めて、続けて削除しやすくした一覧
    private var editList: some View {
        List {
            Section {
                ForEach(drafts) { draft in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(draft.name.isEmpty ? tr("（名前なし）", "(no name)") : draft.name)
                            .font(.headline).foregroundStyle(draft.name.isEmpty ? Theme.muted : Theme.ink)
                        Text(draft.summary).font(.caption).foregroundStyle(Theme.muted)
                    }
                    .opacity(draft.include ? 1 : 0.5)
                }
                .onDelete { offsets in
                    drafts.remove(atOffsets: offsets)
                    if drafts.isEmpty { editing = false }
                }
            } footer: {
                Text(tr("数字や名前を直すときは「完了」を押して、一覧に戻ってください。", "To change names or numbers, tap Done and go back to the list."))
            }
        }
        .themedList()
        .environment(\.editMode, .constant(.active))
    }

    private var list: some View {
        List {
            Section {
                if hasUnwrittenUnit {
                    HStack {
                        Text(tr("寸法の単位", "Size unit")).foregroundStyle(Theme.ink)
                        Spacer(minLength: 12)
                        Picker(tr("寸法の単位", "Size unit"), selection: $commonUnit) {
                            ForEach(commonUnit.choices, id: \.self) { Text($0.symbol).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 190)
                    }
                    .onChange(of: commonUnit) { _, unit in
                        for i in drafts.indices where !drafts[i].unitWritten { drafts[i].lengthUnit = unit }
                    }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if unopened > 0 { Text(unopenedNote).foregroundStyle(.red) }
                    if hasUnwrittenUnit {
                        Text(tr("紙に単位が書かれていない荷物の単位です。数字の大きさから推測したので、違うときは選び直してください。",
                                "Used for items with no unit on the paper. This is a guess from the numbers, so change it if it's wrong."))
                    }
                    Text(tr("紙の写しと見比べて、違うところを直してください。オレンジの欄は、特に確認が必要です。空欄のままでも作成できます（重さは0kg、個数は1個として扱います）。",
                            "Compare each item with the paper and fix any mistakes. Check the orange fields carefully. You can leave fields blank (weight counts as 0 and quantity as 1)."))
                }
            }

            ForEach($drafts) { $draft in
                Section {
                    ScanDraftCard(draft: $draft)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) { drafts.removeAll { $0.id == draft.id } } label: {
                                Label(tr("削除", "Delete"), systemImage: "trash")
                            }
                        }
                }
            }

            if !skipped.isEmpty {
                Section {
                    ForEach(Array(skipped.enumerated()), id: \.offset) { index, image in
                        HStack(spacing: 10) {
                            ScanStrip(image: image)
                            Button(tr("荷物にする", "Add")) { restore(index) }
                                .font(.subheadline.weight(.semibold))
                                .buttonStyle(.borderless)
                                .fixedSize()
                        }
                    }
                } header: {
                    Text(tr("荷物として扱わなかった行", "Lines not used as cargo"))
                } footer: {
                    Text(tr("荷物が入っていたら「荷物にする」を押して、内容を入力してください。",
                            "If one of these is cargo, tap Add and enter its details."))
                }
            }
        }
        .themedList()
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            // 入力中は「荷物を作成」を隠し、キーボードを閉じるボタンだけを出す
            if typing { doneButton } else { importBar }
        }
    }

    /// 標準のキーボード用ボタンは、下に固定したボタンがあるこの画面では出ないので、同じ見た目で置く
    private var doneButton: some View {
        HStack {
            Spacer()
            Button {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            } label: {
                Text(tr("完了", "Done"))
                    .font(.body.weight(.semibold))
                    .padding(.horizontal, 18)
                    .frame(minHeight: 44)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.line, lineWidth: 0.75))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.accent)
        }
        .padding(.horizontal)
        .padding(.vertical, 6)
    }

    private var importBar: some View {
        VStack(spacing: 6) {
            if unfinished > 0 {
                Text(tr("入力できない数字（赤い欄）がある荷物が\(unfinished)種類あります。直すか、チェックを外してください。",
                        "Items with invalid numbers (red): \(unfinished). Fix them or uncheck the item."))
                    .font(.footnote).foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if unfinished == 0, sizeBlank > 0 {
                Text(tr("サイズが空欄の荷物（\(sizeBlank)種類）は、作成後に入力するまで積込みの計算に入りません。",
                        "Items with blank sizes (\(sizeBlank)) are left out of loading until you enter the size."))
                    .font(.footnote).foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Button {
                if hasCargo { askImport = true } else { finish(replace: false) }
            } label: {
                Label(tr("\(chosen.count)種類の荷物を作成", chosen.count == 1 ? "Create 1 item" : "Create \(chosen.count) items"), systemImage: "shippingbox")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .font(.headline).buttonBorderShape(.roundedRectangle(radius: 14))
            .disabled(chosen.isEmpty || unfinished > 0)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(Theme.background)
        .confirmationDialog(tr("今の荷物はどうしますか？", "What about the current cargo?"),
                            isPresented: $askImport, titleVisibility: .visible) {
            Button(tr("今の荷物に追加する", "Add to current cargo")) { finish(replace: false) }
            Button(tr("今の荷物と入れ替える", "Replace current cargo"), role: .destructive) { finish(replace: true) }
            Button(tr("キャンセル", "Cancel"), role: .cancel) {}
        }
    }

    private func restore(_ index: Int) {
        guard skipped.indices.contains(index) else { return }
        drafts.append(ScanDraft(record: ScanRecord(), guessed: commonUnit, strip: skipped.remove(at: index)))
    }

    private func finish(replace: Bool) {
        // 隣り合う荷物を見分けやすいよう、色見本を順に使う
        let hues = HuePalette.presets
        let start = Int.random(in: 0..<hues.count)
        let cargo = chosen.enumerated().compactMap { i, d in
            d.cargo(number: i + 1, hue: hues[(start + i * 3) % hues.count])
        }
        guard !cargo.isEmpty else { return }
        onImport(cargo, replace)
    }
}

enum CargoScanExample {
    static var text: String {
        DisplayUnits.imperial
            ? tr("段ボールA　16×12×12in　22lb　20個", "Carton A  16×12×12 in  22 lb  20 pcs")
            : tr("段ボールA　400×300×300mm　10kg　20個", "Carton A  400×300×300 mm  10 kg  20 pcs")
    }
}

/// 紙の写し
private struct ScanStrip: View {
    let image: UIImage
    var body: some View {
        Image(uiImage: image)
            .resizable()
            .aspectRatio(image.size, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Theme.line, lineWidth: 0.75))
            .frame(maxWidth: .infinity, maxHeight: 110)
            .accessibilityLabel(tr("紙の写し", "Copy of the paper"))
    }
}

private struct ScanDraftCard: View {
    @Binding var draft: ScanDraft

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let strip = draft.strip { ScanStrip(image: strip) }
            HStack(spacing: 10) {
                Button { draft.include.toggle() } label: {
                    Image(systemName: draft.include ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(draft.include ? Theme.accent : Theme.muted)
                        .frame(width: 34, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(tr("この荷物を取り込む", "Include this item"))
                .accessibilityAddTraits(draft.include ? .isSelected : [])
                TextField(tr("名前（空欄でも可）", "Name (optional)"), text: Binding(
                    get: { draft.name }, set: { draft.name = $0; draft.check.remove(.name) }))
                    .font(.headline)
                    .scanField(draft.check.contains(.name) ? .check : .normal)
            }
            if draft.include { fields }
        }
        .padding(.vertical, 4)
        .opacity(draft.include ? 1 : 0.5)
    }

    @ViewBuilder private var fields: some View {
        Picker(tr("形", "Shape"), selection: $draft.shape) {
            ForEach(CargoShape.allCases) { Text($0.label).tag($0) }
        }
        .pickerStyle(.segmented)
        HStack(alignment: .bottom, spacing: 8) {
            if draft.shape == .box {
                size(tr("長さ", "Length"), \.length)
                size(tr("幅", "Width"), \.width)
            } else {
                size(tr("直径", "Diameter"), \.length)
            }
            size(tr("高さ", "Height"), \.height)
            InputUnitMenu(title: tr("長さ", "Length"), selection: Binding(
                get: { draft.lengthUnit }, set: { draft.lengthUnit = $0; draft.unitWritten = true }))
                .frame(height: 40)
        }
        HStack(alignment: .bottom, spacing: 8) {
            ScanNumberField(title: tr("1個の重さ", "Weight each"), value: $draft.weight,
                            state: !draft.weightOK ? .invalid : draft.weight == nil ? .blank : draft.check.contains(.weight) ? .check : .normal) {
                draft.check.remove(.weight)
            }
            InputUnitMenu(title: tr("重量", "Weight"), selection: $draft.weightUnit)
                .frame(height: 40)
            ScanNumberField(title: tr("個数", "Quantity"), value: $draft.quantity, whole: true,
                            state: !draft.quantityOK ? .invalid : draft.quantity == nil ? .blank : draft.check.contains(.quantity) ? .check : .normal) {
                draft.check.remove(.quantity)
            }
        }
        if let volume = draft.volumeM3 {
            Text(Fmt.itemVolume(volume, quantity: draft.quantityOK ? draft.quantity.map { Int($0) } : nil))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func size(_ title: String, _ path: WritableKeyPath<ScanDraft, Double?>) -> some View {
        ScanNumberField(title: title, value: $draft[dynamicMember: path],
                        state: !draft.lengthOK(draft[keyPath: path]) ? .invalid : draft[keyPath: path] == nil ? .blank : draft.check.contains(.size) ? .check : .normal) {
            draft.check.remove(.size)
        }
    }
}

private enum ScanFieldState {
    case normal, check, blank, invalid
    var color: Color {
        switch self {
        case .normal: return Theme.line
        case .check: return .orange
        case .blank: return Theme.line
        case .invalid: return .red
        }
    }
    var fill: Color { self == .normal ? .white : self == .blank ? Theme.muted.opacity(0.08) : color.opacity(0.1) }
}

private extension View {
    func scanField(_ state: ScanFieldState) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 40)
            .background(state.fill, in: shape)
            .overlay(shape.strokeBorder(state.color, lineWidth: state == .normal || state == .blank ? 1 : 1.5).allowsHitTesting(false))
    }
}

/// 空欄にできる数値入力。1文字ごとに反映し、キーボードを閉じる前に作成を押しても直した値を使う
private struct ScanNumberField: View {
    let title: String
    @Binding var value: Double?
    var whole = false
    let state: ScanFieldState
    let onEdit: () -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(Theme.muted).lineLimit(1).minimumScaleFactor(0.7)
            TextField(title, text: $text, prompt: Text(tr("未入力", "Empty")).font(.footnote))
                .keyboardType(whole ? .numberPad : .decimalPad)
                .font(.body.monospacedDigit())
                .foregroundStyle(Theme.ink)
                .focused($focused)
                .scanField(state)
                .contentShape(Rectangle())
                .onTapGesture { focused = true }
                .accessibilityLabel(title)
                .accessibilityValue(state == .check ? text + tr("、要確認", ", needs checking") : text)
        }
        .onAppear { text = Self.format(value) }
        .onChange(of: text) { _, new in
            guard focused else { return }
            value = Double(new.replacingOccurrences(of: ",", with: "."))
            onEdit()
        }
        .onChange(of: value) { _, new in
            if !focused { text = Self.format(new) }
        }
    }

    private static func format(_ v: Double?) -> String {
        v?.formatted(.number.grouping(.never).precision(.fractionLength(0...3))) ?? ""
    }
}
