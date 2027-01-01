import Foundation
import libxlsxwriter

/// シート名・式はアプリ内で生成する。ユーザー入力は必ず文字列セルに書く。
struct LoadExcel {
    struct Item {
        let name: String
        let patternPNG: Data?
        let length, width, height: Double
        /// 以前の登録データで分からないときは nil（空欄にする）
        let weight: Double?
        let volume: Double
        let quantity: Int
        let color: UInt32
        let round: Bool
        /// パレットごと登録した荷物の、1枚分の内訳
        var contents: [Item] = []
    }

    struct Unit {
        let name, size: String
        let capacity, volume: Double
        let items: [Item]
        let map: Picture
        let mapNote: String
        /// 重さが未入力で、荷重分布図に入っていない荷物があるか
        let mapMissing: Bool
        /// パレット配置図（登録済みパレットがないときは nil）
        let pallets: Picture?
    }

    /// 72dpi・3倍で書き出した絵と、Excel上での高さ（px）
    struct Picture {
        let png: Data
        let height: Double
    }

    /// Load シートの列幅（px）
    private static func loadWidths(_ showPatterns: Bool) -> [UInt32] {
        [245] + (showPatterns ? [130] : []) + [112, 92, 110, 120, 130, 86, 140, 140]
    }
    /// 図を2つ並べるとき、左の図に使う列の数
    private static let leftColumns = 4

    /// 荷重分布図・パレット配置図の最大の大きさ（pt）。表の幅いっぱいに置く。
    static func mapArea(showPatterns: Bool, paired: Bool) -> CGSize {
        let widths = loadWidths(showPatterns)
        let left = widths.prefix(leftColumns).reduce(0, +), right = widths.dropFirst(leftColumns).reduce(0, +)
        let px = Double(paired ? min(left, right) : left + right) - 20
        return CGSize(width: px * 72 / 96, height: 190)
    }

    let units: [Unit]
    let unloaded: [Item]
    let kinds: Int
    let showPatterns: Bool
    let lengthSymbol, weightSymbol, volumeSymbol: String

    /// 模様の見本の大きさ（px）
    static let swatch = (width: 135, height: 36)
    /// iPhoneのプレビューは画像を約12px上・左に、列幅を約15%広く表示する。
    /// ずれても行からはみ出さないよう、画像を下に離して置く。
    private static let imageTop: Int32 = 18

    private typealias Sheet = UnsafeMutablePointer<lxw_worksheet>
    private typealias Style = UnsafeMutablePointer<lxw_format>

    @MainActor
    func data(images: (Int) throws -> [Data]) async throws -> Data {
        let file = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString).appendingPathExtension("xlsx")
        defer { try? FileManager.default.removeItem(at: file) }
        let failure = CocoaError(.fileWriteUnknown)
        let workbook = file.deletingLastPathComponent().path.withCString { dir in
            var options = lxw_workbook_options()
            options.tmpdir = dir
            return workbook_new_opt(file.path, &options)
        }
        guard let book = workbook else { throw failure }
        var closed = false
        defer { if !closed { lxw_workbook_free(book) } }
        func check(_ code: lxw_error) throws {
            guard code == LXW_NO_ERROR else { throw failure }
        }
        func style(_ bg: UInt32? = nil, bold: Bool = false, number: String? = nil) throws -> Style {
            guard let f = workbook_add_format(book) else { throw failure }
            if let bg { format_set_bg_color(f, bg) }
            if bold { format_set_bold(f) }
            if let number { format_set_num_format(f, number) }
            format_set_align(f, UInt8(LXW_ALIGN_VERTICAL_CENTER.rawValue))
            return f
        }
        let title = try style(0x122C43, bold: true)
        format_set_font_color(title, 0xFFFFFF)
        format_set_font_size(title, 14)
        let header = try style(0xDDEFFA, bold: true)
        let total = try style(0xE4F5ED, bold: true)
        let decimal = try style(number: "#,##0.0#####")
        let percent = try style(number: "0.0%")
        var colors: [UInt32: Style] = [:]
        var contentRows = 0
        for item in units.flatMap(\.items) + unloaded where !item.contents.isEmpty {
            contentRows += item.contents.count + 4
        }
        func sheet(_ name: String, _ widths: [UInt32]) throws -> Sheet {
            guard let s = workbook_add_worksheet(book, name) else { throw failure }
            for (i, width) in widths.enumerated() {
                try check(worksheet_set_column_pixels(s, UInt16(i), UInt16(i), width, nil))
            }
            worksheet_set_landscape(s)
            worksheet_fit_to_pages(s, 1, 0)
            worksheet_set_default_row(s, 21, 0)
            // プレビューは標準の行高を使った行を低く数え、画像が上にずれるので、行ごとに高さを書く。
            for r in 0..<UInt32(units.count + kinds + 20 + contentRows) {
                try check(worksheet_set_row_pixels(s, r, 28, nil))
            }
            return s
        }
        func text(_ s: Sheet, _ r: UInt32, _ c: UInt16, _ value: String, _ f: Style? = nil) throws {
            try check(worksheet_write_string(s, r, c, value, f))
        }
        func number(_ s: Sheet, _ r: UInt32, _ c: UInt16, _ value: Double,
                    _ f: Style? = nil, _ formula: String? = nil) throws {
            if let formula {
                try check(worksheet_write_formula_num(s, r, c, formula, f, value))
            } else {
                try check(worksheet_write_number(s, r, c, value, f))
            }
        }
        // 荷物表の列位置と数式の参照先を同じ列番号から決める。
        let lengthCol: UInt16 = showPatterns ? 2 : 1
        let widthCol = lengthCol + 1
        let heightCol = lengthCol + 2
        let eachCol = lengthCol + 3
        let eachVolumeCol = lengthCol + 4
        let qtyCol = lengthCol + 5
        let weightCol = lengthCol + 6
        let volumeCol = lengthCol + 7
        let totalCols = [qtyCol, weightCol, volumeCol]
        let letters = Array("ABCDEFGHIJ")
        func column(_ index: UInt16) -> Character { letters[Int(index)] }
        func heading(_ s: Sheet, _ r: UInt32, _ name: String) throws {
            try check(worksheet_set_row(s, r, 30, nil))
            try check(worksheet_merge_range(s, r, 0, r, volumeCol, name, title))
        }
        func labels(_ s: Sheet, _ r: UInt32, _ values: [String]) throws {
            for (i, value) in values.enumerated() { try text(s, r, UInt16(i), value, header) }
        }
        let qty = tr("個数", "Qty")
        let weight = tr("重量", "Weight") + " (" + weightSymbol + ")"
        let volume = tr("容積", "Volume") + " (" + volumeSymbol + ")"
        let sum = tr("合計", "Total")
        var summaryWidths: [UInt32] = [245, showPatterns ? 130 : 100, 110, 126, 130, 106, 130, 116, 140]
        if showPatterns { summaryWidths.append(116) }
        let summary = try sheet(tr("積み付け集計", "Summary"), summaryWidths)
        try heading(summary, 0, tr("積み付け集計", "Load summary"))
        try labels(summary, 1, [tr("輸送機器数", "Units"), tr("種類", "Types"), tr("総個数", "All items"),
                                tr("積載済み", "Loaded"), tr("未積載", "Unloaded"), "", "", ""])
        try number(summary, 2, 0, Double(units.count))
        try number(summary, 2, 1, Double(kinds))
        try labels(summary, 4, [tr("輸送機器", "Transport"), tr("明細", "Sheet"), qty, weight,
                                tr("積載上限", "Max load") + " (" + weightSymbol + ")",
                                tr("重量率", "Load %"), volume, tr("容積率", "Volume %")])
        worksheet_freeze_panes(summary, 5, 1)

        // 戻り値は合計の行番号（Excelの式で使う1始まり）と、再計算前の表示値。
        func table(_ s: Sheet, _ row: UInt32, _ items: [Item]) throws -> (row: UInt32, values: [Double]) {
            let suffix = " (" + lengthSymbol + ")"
            var headers = [tr("荷物", "Cargo"), tr("長さ / 径", "L / Dia.") + suffix,
                           tr("幅", "Width") + suffix, tr("高さ", "Height") + suffix,
                           tr("単重", "Each") + " (" + weightSymbol + ")",
                           tr("1個の容積", "Each vol.") + " (" + volumeSymbol + ")", qty,
                           tr("合計重量", "Total wt.") + " (" + weightSymbol + ")",
                           tr("合計容積", "Total vol.") + " (" + volumeSymbol + ")"]
            if showPatterns { headers.insert(tr("模様", "Pattern"), at: 1) }
            try labels(s, row, headers)
            var values = [0.0, 0.0, 0.0]
            var r = row + 1
            for item in items {
                if colors[item.color] == nil {
                    let f = try style(item.color, number: "@")
                    format_set_text_wrap(f)
                    colors[item.color] = f
                }
                try text(s, r, 0, item.name, colors[item.color])
                if showPatterns {
                    try check(worksheet_set_row_pixels(s, r, 36, nil))
                    if item.patternPNG == nil { try check(worksheet_write_blank(s, r, 1, colors[item.color])) }
                }
                if let png = item.patternPNG {
                    // セルの中に入れ、セルの大きさに合わせて伸び縮みさせる。余白は荷物の色で塗る。
                    var options = lxw_image_options()
                    options.cell_format = colors[item.color]
                    try png.withUnsafeBytes { buffer in
                        let bytes = buffer.bindMemory(to: UInt8.self).baseAddress
                        try check(worksheet_embed_image_buffer_opt(s, r, 1, bytes, buffer.count, &options))
                        // プレビュー用。左に約48px・上に約12pxずれる分を戻し、150×35pxでセルに合わせる。
                        var preview = lxw_image_options()
                        preview.x_offset = 48
                        preview.y_offset = 12
                        preview.x_scale = 0.75 * 150 / Double(Self.swatch.width)
                        preview.y_scale = 0.75 * 35 / Double(Self.swatch.height)
                        try XlsxPreview.marker.withCString { mark in
                            preview.description = mark
                            try check(worksheet_insert_image_buffer_opt(s, r, 1, bytes, buffer.count, &preview))
                        }
                    }
                }
                try number(s, r, lengthCol, item.length, decimal)
                if !item.round { try number(s, r, widthCol, item.width, decimal) }
                try number(s, r, heightCol, item.height, decimal)
                if let each = item.weight { try number(s, r, eachCol, each, decimal) }
                let n = Double(item.quantity)
                let lineWeight = n * (item.weight ?? 0)
                let lineVolume = n * item.volume
                try number(s, r, qtyCol, n)
                let j = r + 1
                func cell(_ col: UInt16) -> String { "\(column(col))\(j)" }
                if item.weight != nil { try number(s, r, weightCol, lineWeight, decimal, "=\(cell(eachCol))*\(cell(qtyCol))") }
                let base = item.round ? "PI()*(\(cell(lengthCol))/2)^2" : "\(cell(lengthCol))*\(cell(widthCol))"
                let divisor = lengthSymbol == "in" ? 1728 : 1_000_000_000
                try number(s, r, eachVolumeCol, item.volume, decimal, "=\(base)*\(cell(heightCol))/\(divisor)")
                try number(s, r, volumeCol, lineVolume, decimal, "=\(cell(eachVolumeCol))*\(cell(qtyCol))")
                values[0] += n
                values[1] += lineWeight
                values[2] += lineVolume
                r += 1
            }
            try text(s, r, 0, sum, total)
            for (i, col) in totalCols.enumerated() {
                // 重さの分からない荷物があるときは、途中までの合計を出さない。
                if i == 1, items.contains(where: { $0.weight == nil }) { continue }
                let letter = column(col)
                let formula = items.isEmpty ? nil : "=SUM(\(letter)\(row+2):\(letter)\(r))"
                try number(s, r, col, values[i], i == 0 ? total : decimal, formula)
            }
            return (r+1, values)
        }

        /// 荷物表の下に、パレットごとの1枚分の内訳を並べる。上の合計には足さない。
        func breakdown(_ s: Sheet, after row: UInt32, _ items: [Item]) throws {
            var next = row + 1
            for item in items where !item.contents.isEmpty {
                try heading(s, next, item.name + "　×\(item.quantity)　" + tr("1パレットの内訳", "Contents per pallet"))
                next = try table(s, next + 1, item.contents).row + 1
            }
        }

        let loadWidths = Self.loadWidths(showPatterns)
        // 3方向の図は、表の幅いっぱいに3等分して並べる（元の絵は 684×720 ピクセル・72dpi）。
        let viewWidth = (Double(loadWidths.reduce(0, +)) - 28) / 3
        let viewHeight = viewWidth * 720 / 684
        func insert(_ s: Sheet, _ row: UInt32, _ col: UInt16, _ png: Data, x: Double, scale: Double) throws {
            var options = lxw_image_options()
            options.x_offset = Int32(x)
            options.y_offset = Self.imageTop
            options.x_scale = scale
            options.y_scale = scale
            try png.withUnsafeBytes { buffer in
                try check(worksheet_insert_image_buffer_opt(s, row, col,
                    buffer.bindMemory(to: UInt8.self).baseAddress, buffer.count, &options))
            }
        }
        var sums = [0.0, 0.0, 0.0]
        var capacity = 0.0, space = 0.0
        for (i, unit) in units.enumerated() {
            await Task.yield()
            try Task.checkCancellation()
            let name = "Load \(i+1)"
            let s = try sheet(name, loadWidths)
            worksheet_set_portrait(s)   // 図が大きいので、表まで1枚に収まるよう縦に印刷する
            try heading(s, 0, "\(i+1)   " + unit.name)
            try check(worksheet_merge_range(s, 1, 0, 1, volumeCol, unit.size, header))
            try check(worksheet_set_row_pixels(s, 2, UInt32(viewHeight) + 34, nil))
            let views = try images(i)
            guard views.count == 3 else { throw failure }
            for (index, bytes) in views.enumerated() {
                try insert(s, 2, 0, bytes, x: 6 + Double(index) * (viewWidth + 8), scale: viewWidth / (684 * 96 / 72))
            }
            // 荷重分布図と、パレットがあるときは右にパレット配置図
            let split = UInt16(Self.leftColumns)
            let mapTitle = LoadMap.title + "　" + unit.mapNote
                + (unit.mapMissing ? tr("（重さが未入力の荷物を除く）", " (excl. cargo without weight)") : "")
            if let pallets = unit.pallets {
                try check(worksheet_merge_range(s, 3, 0, 3, split - 1, mapTitle, header))
                try check(worksheet_merge_range(s, 3, split, 3, volumeCol, PalletMap.title + "　" + PalletMap.note, header))
                try insert(s, 4, split, pallets.png, x: 6, scale: 1.0 / 3)
            } else {
                try check(worksheet_merge_range(s, 3, 0, 3, volumeCol, mapTitle + "　"
                    + tr("（色が濃いほど重い　●は重心）", "(darker is heavier, dot is the center)"), header))
            }
            try check(worksheet_set_row_pixels(s, 4, UInt32(unit.map.height) + 34, nil))
            try insert(s, 4, 0, unit.map.png, x: 6, scale: 1.0 / 3)
            let result = try table(s, 5, unit.items)
            try breakdown(s, after: result.row, unit.items)
            let r = UInt32(i + 5)
            try text(summary, r, 0, unit.name)
            try text(summary, r, 1, name)
            for (j, col) in totalCols.enumerated() {
                let dest: UInt16 = [2, 3, 6][j]
                sums[j] += result.values[j]
                try number(summary, r, dest, result.values[j], j == 0 ? nil : decimal, "='\(name)'!\(column(col))\(result.row)")
            }
            capacity += unit.capacity
            space += unit.volume
            try number(summary, r, 4, unit.capacity, decimal)
            try number(summary, r, 5, unit.capacity > 0 ? result.values[1]/unit.capacity : 0,
                       percent, "=IFERROR(D\(r+1)/E\(r+1),0)")
            try number(summary, r, 7, unit.volume > 0 ? result.values[2]/unit.volume : 0,
                       percent, "=IFERROR(G\(r+1)/\(unit.volume),0)")
        }
        let last = UInt32(units.count + 5)
        try text(summary, last, 0, sum, total)
        for (col, letter, value) in [(2,"C",sums[0]), (3,"D",sums[1]), (4,"E",capacity), (6,"G",sums[2])] {
            try number(summary, last, UInt16(col), value, col == 2 ? total : decimal, "=SUM(\(letter)6:\(letter)\(last))")
        }
        try number(summary, last, 5, capacity > 0 ? sums[1]/capacity : 0, percent, "=IFERROR(D\(last+1)/E\(last+1),0)")
        try number(summary, last, 7, space > 0 ? sums[2]/space : 0, percent, "=IFERROR(G\(last+1)/\(space),0)")
        try heading(summary, last+2, tr("未積載の荷物", "Unloaded cargo"))
        let rest = try table(summary, last+3, unloaded)
        try breakdown(summary, after: rest.row, unloaded)
        try number(summary, 2, 2, sums[0]+rest.values[0], total, "=D3+E3")
        try number(summary, 2, 3, sums[0], nil, "=C\(last+1)")
        try number(summary, 2, 4, rest.values[0], nil, "=\(column(qtyCol))\(rest.row)")
        closed = true
        try check(workbook_close(book))
        let result = try Data(contentsOf: file)
        return showPatterns ? try XlsxPreview.apply(to: result) : result
    }
}
