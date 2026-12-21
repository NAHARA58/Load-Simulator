import SwiftUI
import SceneKit
import UniformTypeIdentifiers

struct PlanSaveMenu: View {
    @EnvironmentObject private var store: PlanStore
    let save: () -> Void
    @State private var document: LoadPDF?
    @State private var exporting = false
    @State private var sharedPDF: SharedPDF?
    @State private var errorMessage: String?

    private func preparePDF(share: Bool) {
        do {
            let pdf = LoadPDF(store: store)
            if share {
                sharedPDF = try SharedPDF(data: pdf.data)
            } else {
                document = pdf
                exporting = true
            }
        } catch {
            errorMessage = share ? tr("PDFを共有できませんでした", "Could not share PDF")
                                 : tr("PDFを保存できませんでした", "Could not save PDF")
        }
    }

    var body: some View {
        Menu {
            Button(action: save) {
                Label(tr("積付状態を保存", "Save this plan"), systemImage: "tray.and.arrow.down")
            }
            Button { preparePDF(share: true) } label: {
                Label(tr("PDFを共有", "Share PDF"), systemImage: "square.and.arrow.up")
            }
            Button { preparePDF(share: false) } label: {
                Label(tr("PDFを書き出す", "Export PDF"), systemImage: "doc.richtext")
            }
        } label: {
            Image(systemName: "square.and.arrow.down")
        }
        .accessibilityLabel(tr("保存・PDF共有", "Save or share PDF"))
        .fileExporter(isPresented: $exporting, document: document, contentType: .pdf,
                      defaultFilename: tr("積付図", "Load plan")) { result in
            if case .failure = result { errorMessage = tr("PDFを保存できませんでした", "Could not save PDF") }
            document = nil
        }
        .sheet(item: $sharedPDF) { file in
            PDFShareSheet(file: file) { error in
                sharedPDF = nil
                if error != nil { errorMessage = tr("PDFを共有できませんでした", "Could not share PDF") }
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
private final class SharedPDF: Identifiable {
    let url: URL

    init(data: Data) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        url = directory.appendingPathComponent(tr("積付図.pdf", "Load plan.pdf"))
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

private struct PDFShareSheet: UIViewControllerRepresentable {
    let file: SharedPDF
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

private struct LoadPDF: FileDocument {
    static var readableContentTypes: [UTType] { [.pdf] }
    let data: Data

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
        let labels = [tr("左斜め上", "Left angle"), tr("真上", "Top"), tr("右斜め上", "Right angle")]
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
            func begin() {
                context.beginPage()
                page += 1
                line(tr("積付図", "Load plan"), 32, 25, 260, 20, bold: true)
                line(date, 340, 32, 223)
                line("Load Simulator    /    \(page)", 32, 808, 530, 10)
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
                @MainActor func header(showViews: Bool = false) {
                    line(title, 32, y, 531, 14, bold: true)
                    line(detail, 32, y + 22, 531)
                    y += 44
                    if showViews, let unit {
                        autoreleasepool {
                            let images = renderer.pdfViews(for: unit, types: types)
                            for (i, image) in images.enumerated() {
                                let x = 32 + CGFloat(i) * 180
                                line(labels[i], x, y, 171, 11, bold: true)
                                image.draw(in: CGRect(x: x, y: y + 18, width: 171, height: 180))
                            }
                        }
                        y += 210
                    }
                    tint.setFill()
                    UIRectFill(CGRect(x: 32, y: y, width: 531, height: 25))
                    line(tr("荷物", "Cargo"), 52, y + 5, 133, bold: true)
                    line(tr("寸法", "Dimensions"), 187, y + 5, 155, bold: true)
                    line(tr("単重", "Unit weight"), 345, y + 5, 85, bold: true)
                    line(tr("個数", "Qty"), 431, y + 5, 45, bold: true)
                    line(tr("合計重量", "Weight"), 479, y + 5, 83, bold: true)
                    y += 26
                }
                if y + 98 + (unit == nil ? 0 : 210) > 794 { begin() }
                header(showViews: true)
                for (item, count) in rows {
                    if y + 26 > 794 { begin(); header() }
                    item.uiColor.setFill()
                    UIRectFill(CGRect(x: 35, y: y + 7, width: 11, height: 11))
                    line(item.displayName, 52, y + 5, 132)
                    line(item.sizeText, 187, y + 5, 155, 10)
                    line(Fmt.kg(item.weightKg), 345, y + 5, 83)
                    line(String(count), 431, y + 5, 46)
                    line(Fmt.kg(item.weightKg * Double(count)), 479, y + 5, 84)
                    y += 26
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
