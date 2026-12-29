import SwiftUI
import SceneKit
import UniformTypeIdentifiers

private extension UTType {
    static let loadWorkbook = UTType(filenameExtension: "xlsx") ?? UTType(importedAs: "org.openxmlformats.spreadsheetml.sheet")
}

struct PlanSaveMenu: View {
    @EnvironmentObject private var store: PlanStore
    @EnvironmentObject private var pro: ProStore
    let showPro: () -> Void
    let save: () -> Void
    @State private var document: LoadDocument?
    @State private var exporting = false
    @State private var sharedFile: SharedPlanFile?
    @State private var errorMessage: String?

    @State private var generating = false
    @State private var excel = false

    private func prepare(share: Bool, workbook: Bool = false) {
        guard pro.unlocked else { showPro(); return }
        guard !generating else { return }
        excel = workbook
        generating = true
        Task { @MainActor in
            defer { generating = false }
            do {
                let file: LoadDocument
                if workbook {
                    file = try await LoadDocument.excel(store: store)
                } else {
                    file = LoadDocument(store: store)
                }
                guard pro.unlocked else { showPro(); return }
                if share {
                    sharedFile = try SharedPlanFile(data: file.data, ext: workbook ? "xlsx" : "pdf")
                } else {
                    document = file
                    exporting = true
                }
            } catch {
                errorMessage = tr("ファイルを作成できませんでした", "Could not create file")
            }
        }
    }

    var body: some View {
        Menu {
            Button {
                if pro.unlocked { save() } else { showPro() }
            } label: {
                Label(tr("積付状態を保存", "Save this plan"), systemImage: pro.unlocked ? "tray.and.arrow.down" : "lock")
            }
            Button { prepare(share: true) } label: {
                Label(tr("PDFを共有", "Share PDF"), systemImage: pro.unlocked ? "square.and.arrow.up" : "lock")
            }
            Button { prepare(share: false) } label: {
                Label(tr("PDFを書き出す", "Export PDF"), systemImage: pro.unlocked ? "doc.richtext" : "lock")
            }
            Divider()
            Button { prepare(share: true, workbook: true) } label: {
                Label(tr("Excelを共有", "Share Excel"), systemImage: pro.unlocked ? "square.and.arrow.up" : "lock")
            }
            Button { prepare(share: false, workbook: true) } label: {
                Label(tr("Excelを書き出す", "Export Excel"), systemImage: pro.unlocked ? "tablecells" : "lock")
            }
        } label: {
            if generating { ProgressView() }
            else { Image(systemName: "square.and.arrow.down") }
        }
        .disabled(generating)
        .accessibilityLabel(tr("保存・PDF・Excel共有", "Save or share PDF or Excel"))
        .fileExporter(isPresented: $exporting, document: document, contentType: excel ? .loadWorkbook : .pdf,
                      defaultFilename: tr("積付図", "Load plan")) { result in
            if case .failure = result { errorMessage = tr("ファイルを保存できませんでした", "Could not save file") }
            document = nil
        }
        .sheet(item: $sharedFile) { file in
            PlanShareSheet(file: file) { error in
                sharedFile = nil
                if error != nil { errorMessage = tr("ファイルを共有できませんでした", "Could not share file") }
            }
        }
        .alert(errorMessage ?? "", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK") {}
        }
    }
}

/// 共有先がファイル名と形式を認識できるよう、共有中だけ専用の一時ファイルを保持。
private final class SharedPlanFile: Identifiable {
    let url: URL

    init(data: Data, ext: String) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        url = directory.appendingPathComponent(tr("積付図", "Load plan")).appendingPathExtension(ext)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            throw error
        }
    }

    deinit {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }
}

private struct PlanShareSheet: UIViewControllerRepresentable {
    let file: SharedPlanFile
    let finish: (Error?) -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [file.url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, error in
            DispatchQueue.main.async { finish(error) }
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct LoadDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf, .loadWorkbook] }
    let data: Data

    private init(data: Data) { self.data = data }

    @MainActor
    static func excel(store: PlanStore) async throws -> LoadDocument {
        let cargo = store.cargo
        let types = Dictionary(uniqueKeysWithValues: cargo.map { ($0.id, $0) })
        let units = [LoadUnit(container: store.container, placed: store.inside)] + store.extras
        let length = DisplayUnits.Quantity.length
        let weight = DisplayUnits.Quantity.weight
        let volume = DisplayUnits.Quantity.volume
        // 未積載分も含め、ブック全体で模様列の有無をそろえる。
        let showPatterns = cargo.contains { t in
            t.quantity > 0 && (t.pattern != nil || t.contents.contains { $0.type.pattern != nil })
        }
        // 模様のある荷物だけ、見本を一度だけ描く。
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = true
        let size = CGSize(width: LoadExcel.swatch.width, height: LoadExcel.swatch.height)
        let swatches = UIGraphicsImageRenderer(size: size, format: format)
        var patterns: [UUID: Data] = [:]
        let badges = PalletMap.badges(cargo)
        func excelItem(_ t: CargoType, _ n: Int, weight each: Double?) throws -> LoadExcel.Item {
            // パレットは配置図と同じ色・番号にする。
            let badge = badges[t.id]
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
            (badge?.color ?? t.uiColor).getRed(&red, green: &green, blue: &blue, alpha: nil)
            let rgb = (UInt32(red * 255) << 16) | (UInt32(green * 255) << 8) | UInt32(blue * 255)
            if let pattern = t.pattern, patterns[t.id] == nil {
                let image = swatches.image { ctx in
                    t.uiColor.setFill()
                    ctx.fill(CGRect(origin: .zero, size: size))
                    let cg = ctx.cgContext
                    cg.setStrokeColor(UIColor(white: 0.43, alpha: 1).cgColor)
                    cg.setLineWidth(1.4)
                    cg.setLineCap(.round)
                    cg.addPath(pattern.path(in: size, unit: 5).cgPath)
                    cg.strokePath()
                }
                guard let png = image.pngData() else { throw CocoaError(.fileWriteUnknown) }
                patterns[t.id] = png
            }
            let contents = try t.contents.map { try excelItem($0.type, $0.count, weight: $0.weight) }
            return LoadExcel.Item(name: badge.map { $0.symbol + " " + t.displayName } ?? t.displayName, patternPNG: patterns[t.id],
                length: length.display(t.lengthMM), width: length.display(t.widthMM),
                height: length.display(t.heightMM), weight: each.map { weight.display($0) },
                volume: volume.display(t.unitVolumeM3), quantity: n, color: rgb,
                round: t.packingShape == .cylinder, contents: contents)
        }
        func items(_ counts: [UUID: Int]) throws -> [LoadExcel.Item] {
            try cargo.compactMap { t in
                guard let n = counts[t.id], n > 0 else { return nil }
                return try excelItem(t, n, weight: t.weightKg)
            }
        }
        var remaining = types.mapValues { $0.loadableQuantity }
        let details = try units.map { unit -> LoadExcel.Unit in
            let c = unit.container
            var counts: [UUID: Int] = [:]
            for p in unit.placed {
                counts[p.typeID, default: 0] += 1
                remaining[p.typeID, default: 0] -= 1
            }
            let map = LoadMap(container: c, placed: unit.placed, types: types)
            let pallets = PalletMap(container: c, placed: unit.placed, badges: badges)
            let area = LoadExcel.mapArea(showPatterns: showPatterns, paired: pallets != nil)
            // 1画素＝1ピクセルとして書き出し、Excel側で 1/3 に縮めて表示する。
            func picture(_ image: UIImage) throws -> LoadExcel.Picture {
                guard let cg = image.cgImage, let png = UIImage(cgImage: cg).pngData() else { throw CocoaError(.fileWriteUnknown) }
                return .init(png: png, height: Double(image.size.height) * 96 / 72)
            }
            return LoadExcel.Unit(name: c.name, size: c.sizeText, capacity: weight.display(c.maxLoadKg),
                                  volume: volume.display(c.volumeM3), items: try items(counts),
                                  map: try picture(map.image(maxSize: area)), mapNote: map.note,
                                  pallets: try pallets.map { try picture($0.image(maxSize: area)) })
        }
        let workbook = LoadExcel(units: details, unloaded: try items(remaining), kinds: cargo.count,
                                 showPatterns: showPatterns, lengthSymbol: length.symbol,
                                 weightSymbol: weight.symbol, volumeSymbol: volume.symbol)
        let renderer = SceneController()
        let bytes = try await workbook.data { index in
            try autoreleasepool {
                try renderer.pdfViews(for: units[index], types: types).reversed().map { image in
                    guard let cg = image.cgImage, let png = UIImage(cgImage: cg).pngData() else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                    return png
                }
            }
        }
        return LoadDocument(data: bytes)
    }

    init(configuration: ReadConfiguration) throws {
        guard let bytes = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        data = bytes
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }

    @MainActor
    init(store: PlanStore) {
        let paper = CGRect(x: 0, y: 0, width: 595, height: 842)
        let ink = UIColor(red: 0.06, green: 0.19, blue: 0.31, alpha: 1)
        let tint = UIColor(red: 0.89, green: 0.96, blue: 1, alpha: 1)
        let date = Date().formatted(date: .abbreviated, time: .shortened)
        let cargo = store.cargo
        let units = [LoadUnit(container: store.container, placed: store.inside)] + store.extras
        let renderer = SceneController()
        let types = Dictionary(uniqueKeysWithValues: cargo.map { ($0.id, $0) })
        let badges = PalletMap.badges(cargo)
        let mapHeight: CGFloat = 84
        data = UIGraphicsPDFRenderer(bounds: paper).pdfData { context in
            var page = 0
            var y: CGFloat = 0
            func line(_ value: String, _ x: CGFloat, _ top: CGFloat, _ width: CGFloat,
                      _ size: CGFloat = 11, bold: Bool = false) {
                let style = NSMutableParagraphStyle()
                style.lineBreakMode = .byTruncatingTail
                (value as NSString).draw(in: CGRect(x: x, y: top, width: width, height: size * 1.5),
                    withAttributes: [.font: UIFont.systemFont(ofSize: size, weight: bold ? .bold : .regular),
                                     .foregroundColor: ink, .paragraphStyle: style])
            }
            /// 欄に収まらないときは文字を小さくする（数字の末尾が切れて読み違えないように）
            func fitted(_ value: String, _ x: CGFloat, _ top: CGFloat, _ width: CGFloat,
                        _ size: CGFloat = 10, bold: Bool = false, min smallest: CGFloat = 6) {
                var s = size
                while s > smallest, (value as NSString).size(withAttributes: [
                    .font: UIFont.systemFont(ofSize: s, weight: bold ? .bold : .regular)]).width > width { s -= 0.5 }
                line(value, x, top + (size - s) * 0.6, width, s, bold: bold)
            }
            // 荷物表の列（左端と幅）
            let cargoX: CGFloat = 52, cargoWidth: CGFloat = 118
            let sizeColumn = (x: CGFloat(174), width: CGFloat(116))
            let eachWeight = (x: CGFloat(294), width: CGFloat(56)), eachVolume = (x: CGFloat(354), width: CGFloat(58))
            let quantity = (x: CGFloat(416), width: CGFloat(34))
            let allWeight = (x: CGFloat(454), width: CGFloat(54)), allVolume = (x: CGFloat(512), width: CGFloat(51))
            func begin() {
                context.beginPage()
                page += 1
                line(tr("積付図", "Load plan"), 32, 25, 260, 20, bold: true)
                line(date, 340, 32, 223)
                line("Cargo Fit 3D    /    \(page)", 32, 808, 530, 10)
                y = 68
            }
            begin()
            let loaded = units.reduce(0) { $0 + $1.placed.count }
            line(tr("積載 \(loaded) / \(store.totalCount) 個　未積載 \(store.totalCount - loaded) 個",
                    "Loaded \(loaded) / \(store.totalCount)    Unloaded \(store.totalCount - loaded)"),
                 32, y, 531, 14, bold: true)
            y += 34

            @MainActor func table(_ title: String, _ detail: String, _ rows: [(CargoType, Int)],
                       unit: LoadUnit? = nil) {
                let pallets = unit.flatMap { PalletMap(container: $0.container, placed: $0.placed, badges: badges) }
                // パレットがあるときは2つの図を横に並べ、題名をそれぞれの上に書く。
                let viewsHeight: CGFloat = 180 + 12 + mapHeight + 12 + (pallets == nil ? 0 : 18)
                @MainActor func header(showViews: Bool = false) {
                    line(title, 32, y, 531, 14, bold: true)
                    line(detail, 32, y + 22, 531)
                    y += 44
                    if showViews, let unit {
                        autoreleasepool {
                            let images = renderer.pdfViews(for: unit, types: types)
                            for (i, image) in images.reversed().enumerated() {
                                let x = 32 + CGFloat(i) * 180
                                image.draw(in: CGRect(x: x, y: y, width: 171, height: 180))
                            }
                        }
                        // 3方向の図の下に荷重分布図
                        let map = LoadMap(container: unit.container, placed: unit.placed, types: types)
                        let top = y + 180 + 12
                        func place(_ picture: UIImage, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat) {
                            picture.draw(in: CGRect(x: x + (width - picture.size.width) / 2, y: y,
                                                    width: picture.size.width, height: picture.size.height))
                        }
                        if let pallets {
                            let area = CGSize(width: 256, height: mapHeight)
                            line(LoadMap.title, 32, top, 90, bold: true)
                            line(map.note, 112, top + 2, 180, 9)
                            place(map.image(maxSize: area, scale: 4), 32, top + 18, area.width)
                            line(PalletMap.title, 307, top, 90, bold: true)
                            line(PalletMap.note, 392, top + 2, 175, 9)
                            place(pallets.image(maxSize: area, scale: 4), 307, top + 18, area.width)
                        } else {
                            line(LoadMap.title, 32, top, 170, bold: true)
                            line(map.note, 32, top + 19, 175, 9)
                            line(tr("色が濃いほど重い　●は重心", "Darker is heavier, dot is the center"), 32, top + 34, 175, 9)
                            place(map.image(maxSize: CGSize(width: 350, height: mapHeight), scale: 4), 213, top, 350)
                        }
                        y += viewsHeight
                    }
                    tint.setFill()
                    UIRectFill(CGRect(x: 32, y: y, width: 531, height: 25))
                    fitted(tr("荷物", "Cargo"), cargoX, y + 6, cargoWidth, bold: true)
                    fitted(tr("寸法", "Dimensions"), sizeColumn.x, y + 6, sizeColumn.width, bold: true)
                    fitted(tr("単重", "Unit weight"), eachWeight.x, y + 6, eachWeight.width, bold: true)
                    fitted(tr("1個の容積", "Unit volume"), eachVolume.x, y + 6, eachVolume.width, bold: true)
                    fitted(tr("個数", "Qty"), quantity.x, y + 6, quantity.width, bold: true)
                    fitted(tr("合計重量", "Total weight"), allWeight.x, y + 6, allWeight.width, bold: true)
                    fitted(tr("合計容積", "Total volume"), allVolume.x, y + 6, allVolume.width, bold: true)
                    y += 26
                }
                if y + 98 + (unit == nil ? 0 : viewsHeight) > 794 { begin() }
                header(showViews: true)
                @MainActor func row(_ item: CargoType, _ count: Int, weight: Double?, indent: CGFloat = 0) {
                    if y + 26 > 794 { begin(); header() }
                    let swatch = CGRect(x: 33 + indent, y: y + 6, width: 14, height: 14)
                    if let badge = badges[item.id] {
                        let mark = swatch.insetBy(dx: -1.5, dy: -1.5)
                        badge.color.setFill()
                        UIBezierPath(roundedRect: mark, cornerRadius: 4).fill()
                        PalletMap.draw("\(badge.number)", at: CGPoint(x: mark.midX, y: mark.midY),
                                       size: badge.number < 10 ? 11 : 9, color: badge.textColor)
                    } else {
                        item.uiColor.setFill()
                        UIRectFill(swatch)
                    }
                    if badges[item.id] == nil, let pattern = item.pattern {
                        let cg = context.cgContext
                        cg.saveGState()
                        cg.clip(to: swatch)
                        cg.translateBy(x: swatch.minX, y: swatch.minY)
                        cg.setStrokeColor(UIColor(white: 0.43, alpha: 1).cgColor)
                        cg.setLineWidth(0.6)
                        cg.setLineCap(.round)
                        cg.addPath(pattern.path(in: swatch.size, unit: 2.2).cgPath)
                        cg.strokePath()
                        cg.restoreGState()
                    }
                    fitted(item.displayName, cargoX + indent, y + 5, cargoWidth - indent, 11, min: 8)
                    fitted(item.sizeText, sizeColumn.x, y + 6, sizeColumn.width)
                    fitted(weight.map { Fmt.kg($0) } ?? "—", eachWeight.x, y + 6, eachWeight.width)
                    fitted(Fmt.cargoVolume(item.unitVolumeM3), eachVolume.x, y + 6, eachVolume.width)
                    fitted(String(count), quantity.x, y + 6, quantity.width)
                    fitted(weight.map { Fmt.kg($0 * Double(count)) } ?? "—", allWeight.x, y + 6, allWeight.width)
                    fitted(Fmt.cargoVolume(item.unitVolumeM3 * Double(count)), allVolume.x, y + 6, allVolume.width)
                    y += 26
                }
                for (item, count) in rows {
                    row(item, count, weight: item.weightKg)
                    // パレットごと登録した荷物は、すぐ下に1枚分の内訳を出す。
                    let contents = item.contents
                    guard !contents.isEmpty else { continue }
                    if y + 46 > 794 { begin(); header() }
                    let total = contents.reduce(0) { $0 + $1.count }
                    line(tr("1パレットの内訳（荷物 \(total) 個）", "Contents per pallet (\(total) items)"),
                         52, y + 3, 480, 9, bold: true)
                    y += 20
                    for content in contents {
                        row(content.type, content.count, weight: content.weight, indent: 19)
                    }
                    tint.setFill()
                    UIRectFill(CGRect(x: 32, y: y + 2, width: 531, height: 1))
                    y += 6
                }
                y += 18
            }

            for (index, unit) in units.enumerated() {
                let c = unit.container
                var counts: [UUID: Int] = [:]
                for p in unit.placed { counts[p.typeID, default: 0] += 1 }
                var rows: [(CargoType, Int)] = []
                var weight = 0.0
                var volume = 0.0
                for item in cargo {
                    guard let count = counts[item.id] else { continue }
                    rows.append((item, count))
                    weight += item.weightKg * Double(count)
                    volume += item.unitVolumeM3 * Double(count)
                }
                let ratio = Fmt.pct(c.volumeM3 > 0 ? volume / c.volumeM3 : 0)
                let load = "\(Fmt.kg(weight)) / \(Fmt.kg(c.maxLoadKg))"
                let count = unit.placed.count
                table("\(index + 1)   \(c.name)   ·   \(c.sizeText)",
                      tr("積載 \(count) 個　重量 / 最大積載量  \(load)　容積率 \(ratio)",
                         "Loaded \(count)    Weight / Capacity  \(load)    Volume \(ratio)"), rows, unit: unit)
            }
            let remaining = cargo.map { ($0, store.notLoaded(of: $0)) }.filter { $0.1 > 0 }
            if !remaining.isEmpty {
                table(tr("未積載", "Unloaded"), tr("外に出した荷物を含む", "Includes items moved outside"), remaining)
            }
        }
    }
}

struct ExportDemo: View {
    @State private var text = "…"
    var body: some View {
        Text(text).task {
            let d = UserDefaults.standard
            let store = PlanStore()
            func c(_ n: String, _ l: Double, _ w: Double, _ h: Double, _ kg: Double, _ q: Int, _ s: CargoShape = .box, _ hue: Double) -> CargoType {
                CargoType(name: n, shape: s, lengthMM: l, widthMM: w, heightMM: h, weightKg: kg, quantity: q, hue: hue, custom: true, nameEdited: true)
            }
            var cargo = [c("つくえ", 580, 250, 500, 5, 50, .box, 0.8), c("ラック (W180×H180cm)", 500, 1800, 1800, 0, 1, .box, 0.3),
                         c("ドラム缶", 585, 585, 880, 200, 6, .cylinder, 0.55), c("小箱", 100, 100, 50, 0.5, 30, .box, 0.1),
                         c("とても長い名前の荷物で欄に収まらないもの", 2400, 1100, 1250.0, 1234.5, 2, .box, 0.15), c("巨大な機械", 12000, 2300, 2300, 12500, 1, .box, 0.0)]
            if d.bool(forKey: "exportPattern") { cargo[0].pattern = CargoPattern.allCases.first }
            store.cargo = cargo
            store.container = Catalog.containers.first { $0.id == "truck-4t-wing" } ?? Catalog.containers[0]
            store.extras = []
            store.placed = Packer(container: store.container, types: Dictionary(uniqueKeysWithValues: cargo.map { ($0.id, $0) }), mode: .saved).pack(cargo).placed
            let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0], name = d.string(forKey: "exportDemo")!
            do {
                try LoadDocument(store: store).data.write(to: dir.appendingPathComponent(name + ".pdf"))
                try await LoadDocument.excel(store: store).data.write(to: dir.appendingPathComponent(name + ".xlsx"))
                text = "DONE"
            } catch { text = "\(error)" }
        }
    }
}
