import Foundation
import CoreGraphics
import CoreImage
import ImageIO
import Vision

// 紙に書いた荷物の一覧を読み取る（文字認識と、荷物1種類ずつへの組み立て）。
// 画面に関わるものは CargoScanView.swift に置く。処理はすべて端末内で行う。

// MARK: - 読み取った文字

/// 文字のまとまり1つ。位置はページの左上が原点（ピクセル）
struct ScanToken {
    var text: String
    var box: CGRect
    /// 行を切り出して読み直した文字
    var reread = false
}

/// Vision が返す1行（表では1マスごとに分かれることが多い）
struct ScanLine {
    var tokens: [ScanToken]
    /// 文字の並びの傾き（ラジアン。右下がりが正）
    var angle: CGFloat = 0
    /// 上下の行の数字を、縦書きの1つの言葉として読んでしまったもの
    var stacked = false
}

enum ScanField: Hashable { case name, size, weight, quantity }

/// 紙から読み取った荷物1種類。数値は紙に書いてあるまま持つ
struct ScanRecord {
    var name = ""
    var cylinder = false
    /// 円柱のときは length が直径
    var length: Double?
    var width: Double?
    var height: Double?
    var weight: Double?
    var quantity: Double?
    /// 紙に単位が書いてあったときだけ入る
    var lengthUnit: InputUnit?
    var weightUnit: InputUnit?
    /// 2回の読み取りで食い違った、または並び順から推測した項目
    var check: Set<ScanField> = []
    /// 表の中の行。名前だけでも荷物として扱う
    var inTable = false
    /// ページ内の位置（紙の写しを切り抜くため）
    var box: CGRect = .null

    var hasSize: Bool { length != nil || width != nil || height != nil }
    var hasNumbers: Bool { hasSize || weight != nil || quantity != nil }
    /// 読み取れた項目の数（寸法は1つずつ数える）
    /// 傾きを直したときの行の高さ
    fileprivate var level: CGFloat = 0
    /// 品名を読めず、上の行の品名を入れたとき、その品名のますの場所
    fileprivate var inherited: CGRect?
    /// 左右に2つ以上の表が並ぶ紙で、何番目の表か
    fileprivate var block = 0
    fileprivate var filled: Int {
        [length, cylinder ? height : width, height, weight, quantity].filter { $0 != nil }.count + (name.isEmpty ? 0 : 1)
    }
    fileprivate var sized: Bool { length != nil && height != nil && (cylinder || width != nil) }
    fileprivate func sameSize(_ o: ScanRecord) -> Bool {
        cylinder == o.cylinder && length == o.length && width == o.width && height == o.height && lengthUnit == o.lengthUnit
    }
}

struct ScanPage {
    var records: [ScanRecord] = []
    /// 荷物として扱わなかった行（見落としを利用者が確かめられるように残す）
    var skipped: [CGRect] = []
    /// 表の中で、寸法などの数字が抜けている場所
    fileprivate var holes: [CGRect] = []
    /// 寸法はそろっていて、個数だけが抜けている場所
    fileprivate var countHoles: [CGRect] = []
    /// 個数だけが抜けている行の、個数の欄の左右の端まで
    fileprivate var digitHoles: [CGRect] = []
    /// 表の中で、品名だけが抜けている場所
    fileprivate var nameHoles: [CGRect] = []
    /// 表の見出しの場所
    fileprivate var heading: CGRect = .null
    /// 見出しの中に「品名」がある
    fileprivate var named = false
    /// 読み取りの良さ。寸法がそろった荷物を重く数え、ばらばらになった行の多さでは勝てないようにする
    fileprivate var score: Int {
        records.reduce(0) { sum, r in
            let rest = [r.weight, r.quantity].filter { $0 != nil }.count + (r.name.contains(where: \.isLetter) ? 1 : 0)
            return sum + (r.sized ? 6 + rest : rest >= 2 ? 1 : 0)
        }
    }
    /// 文字の並びの傾き（ラジアン。右下がりが正）
    var angle: CGFloat = 0
    /// 行ごとの傾きのばらつき。紙でないものを紙と間違えて補正すると大きくなる
    fileprivate var warp: CGFloat = 0

    /// 同じ紙を2回読んだ結果を突き合わせる。よく読めているほうを使い、違うところに印を付ける
    static func compare(_ a: ScanPage, _ b: ScanPage) -> ScanPage {
        func shared(_ p: CGRect, _ q: CGRect) -> CGFloat {
            (min(p.maxY, q.maxY) - max(p.minY, q.minY)) / max(min(p.height, q.height), 1)
        }
        func near(_ p: ScanRecord, _ q: ScanRecord) -> CGFloat { p.block == q.block ? shared(p.box, q.box) : -.infinity }
        let split = (a.records + b.records).contains { $0.block > 0 }
        var out = ScanPage()
        var rest = b.records
        for r in a.records {
            guard let i = rest.indices.max(by: { near(rest[$0], r) < near(rest[$1], r) }),
                  near(rest[i], r) > 0.5 else {
                var alone = r
                alone.check = [.name, .size, .weight, .quantity]
                out.records.append(alone)
                continue
            }
            let other = rest.remove(at: i)
            var use = other.filled > r.filled ? other : r
            let compared = other.filled > r.filled ? r : other
            if use.name != compared.name { use.check.insert(.name) }
            if !use.hasSize, compared.hasSize {
                (use.cylinder, use.length, use.width, use.height, use.lengthUnit)
                    = (compared.cylinder, compared.length, compared.width, compared.height, compared.lengthUnit)
                use.check.insert(.size)
            } else if !use.sameSize(compared) { use.check.insert(.size) }
            if use.weight != compared.weight || use.weightUnit != compared.weightUnit {
                if use.weight == nil { (use.weight, use.weightUnit) = (compared.weight, compared.weightUnit) }
                use.check.insert(.weight)
            }
            if use.quantity != compared.quantity {
                use.quantity = use.quantity ?? compared.quantity
                use.check.insert(.quantity)
            }
            if use.name.isEmpty || (use.inherited != nil && compared.inherited == nil && !compared.name.isEmpty) {
                (use.name, use.inherited) = (compared.name, compared.inherited)
            }
            use.box = r.box.union(other.box)
            out.records.append(use)
        }
        for r in rest {
            var alone = r
            alone.check = [.name, .size, .weight, .quantity]
            out.records.append(alone)
        }
        out.records.sort { ($0.block, $0.box.midY) < ($1.block, $1.box.midY) }
        // 片方だけにあり、すぐ隣とまったく同じ荷物は、同じ行が2つに分かれて読まれたもの
        let all: Set<ScanField> = [.name, .size, .weight, .quantity]
        for i in out.records.indices.dropFirst().reversed() {
            let p = out.records[i - 1], r = out.records[i]
            guard p.block == r.block, r.hasSize, p.check == all || r.check == all, p.name == r.name, p.sameSize(r), p.weight == r.weight,
                  p.quantity == nil || r.quantity == nil || p.quantity == r.quantity,
                  abs(p.box.midY - r.box.midY) < 0.5 * max(p.box.height, r.box.height) else { continue }
            out.records.remove(at: p.check == all && r.check != all ? i - 1 : i)
        }
        // 片方で荷物として読めた行は、除いた行から外す
        out.skipped = a.skipped.filter { s in !out.records.contains { shared($0.box, s) > 0.6 && (!split || ($0.box.minX < s.maxX && $0.box.maxX > s.minX)) } }
        return out
    }
}

// MARK: - 文字認識

enum ScanReader {
    /// 読み方を変えて2回読み、食い違ったところを「要確認」にする。
    /// 認識の自信の値は、正しく読めていても低く出ることが多く、目印には使えないため
    static func read(_ image: CGImage) throws -> ScanPage {
        page(try recognize(image), in: image, filling: true)
    }

    /// ページ全体を1回読んだ結果
    private struct Reading {
        var lines: [ScanLine]
        var japanese: Bool
        var correction: Bool
    }

    private static func recognize(_ image: CGImage) throws -> [Reading] {
        func reading(_ japanese: Bool, _ correction: Bool) throws -> Reading {
            Reading(lines: try lines(in: image, japanese: japanese, correction: correction), japanese: japanese, correction: correction)
        }
        let first = try reading(true, false)
        let hasJapanese = first.lines.contains { $0.tokens.contains { $0.text.range(of: "[\\p{Han}\\p{Hiragana}\\p{Katakana}]", options: .regularExpression) != nil } }
        // 英数字だけの紙は、英語として読むほうが正確
        return hasJapanese ? [first, try reading(true, true)] : [try reading(false, false), first]
    }

    /// filling が true なら、表で抜けた数字を読み直して埋める（時間がかかるので、使う画像が決まってから行う）
    private static func page(_ readings: [Reading], in image: CGImage, filling: Bool) -> ScanPage {
        // 読み直しは1回だけ行い、2つの結果の両方で使う（読み直した文字には必ず「要確認」が付く）
        var readings = readings
        var added: [ScanLine] = []
        // 左右に表が並んでいるかは、どちらかの読み方で分かればよい
        let splits = readings.lazy.map { CargoSheetParser().findSplits(in: $0.lines) }.first { !$0.isEmpty } ?? []
        let parser = CargoSheetParser(splits: splits)
        shareHeading(&readings, parser)
        if filling {
            let parts = partLines(readings[0], in: image, parser)
            for i in readings.indices { readings[i].lines = blend(parts, into: readings[i].lines) }
            shareHeading(&readings, parser)
            added = missingLines(readings[0], in: image, parser)
            added += missingCounts(readings, added, in: image, parser)
            added += missingNames(readings, added, in: image, parser)
        }
        let pages = readings.map { parser.parse(blend(added, into: $0.lines)) }
        var page = ScanPage.compare(pages[0], pages[1])
        page.heading = pages[0].heading.isNull ? pages[1].heading : pages[0].heading
        if filling {
            // 品名のますに文字があるのに読めなかったものは、上の行と結合されたますではない。違う品名を入れず、空欄にする
            let known = (readings.flatMap(\.lines) + added).filter { !$0.stacked }.flatMap(\.tokens).map(\.box)
            for i in page.records.indices {
                guard let cell = page.records[i].inherited, let ink = writing(in: cell, image),
                      !known.contains(where: { $0.midY > ink.minY && $0.midY < ink.maxY && $0.maxX > ink.minX && $0.minX < ink.maxX }) else { continue }
                page.records[i].name = ""
                page.records[i].check.insert(.name)
            }
        }
        let lines = readings[0].lines
        let angles = lines.map(\.angle).sorted()
        page.angle = angles.isEmpty ? 0 : angles[angles.count / 2]
        let long = lines.filter { l in
            let box = l.tokens.reduce(CGRect.null) { $0.union($1.box) }
            return box.width > box.height * 4
        }.map(\.angle).sorted()
        if long.count >= 8 { page.warp = long[long.count * 9 / 10] - long[long.count / 10] }
        if abs(page.angle) < 0.035 {
            // 数字だけの短い文字では傾きが返らないことがあるので、文字どうしの位置からも求める
            page.angle = atan(CargoSheetParser.tilt(lines.filter { !$0.stacked }.flatMap(\.tokens).map(\.box), step: 0.005, count: 72))
        }
        return page
    }

    /// 片方の読み方でしか見出しが見つからなければ、もう片方でも同じ見出しを使う
    private static func shareHeading(_ readings: inout [Reading], _ parser: CargoSheetParser) {
        let pages = readings.map { parser.parse($0.lines) }
        guard let to = pages.firstIndex(where: { $0.heading.isNull || !$0.named }), let from = pages.firstIndex(where: { !$0.heading.isNull && $0.named }) else { return }
        let area = pages[from].heading
        func inside(_ t: ScanToken) -> Bool { t.box.midY > area.minY && t.box.midY < area.maxY }
        let heading = readings[from].lines.compactMap { line -> ScanLine? in
            var line = line
            line.tokens = line.tokens.filter(inside)
            return line.tokens.isEmpty ? nil : line
        }
        readings[to].lines = readings[to].lines.compactMap { line -> ScanLine? in
            var line = line
            line.tokens.removeAll(where: inside)
            return line.tokens.isEmpty ? nil : line
        } + heading
    }

    /// 小さな数字はページ全体では読み飛ばされやすい。抜けた項目があれば、ページを分けて大きくしてから読む
    private static func partLines(_ reading: Reading, in image: CGImage, _ parser: CargoSheetParser) -> [ScanLine] {
        let page = parser.parse(reading.lines)
        guard page.records.isEmpty || page.records.contains(where: { !$0.sized || $0.quantity == nil }) else { return [] }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let across = 2, down = w > h ? 2 : 3
        let width = w / (CGFloat(across) - 0.15 * CGFloat(across - 1)), height = h / (CGFloat(down) - 0.15 * CGFloat(down - 1))
        var found: [ScanLine] = []
        for y in 0..<down {
            for x in 0..<across {
                let part = CGRect(x: CGFloat(x) * width * 0.85, y: CGFloat(y) * height * 0.85, width: width, height: height)
                guard let strip = enlarged(image, part) else { continue }
                // 切り口にかかった文字は使わない（ページの端は切り口ではない）
                let inside = CGRect(x: x == 0 ? -1 : strip.area.minX + 4, y: y == 0 ? -1 : strip.area.minY + 4, width: 0, height: 0)
                    .union(CGRect(x: x == across - 1 ? w + 1 : strip.area.maxX - 4, y: y == down - 1 ? h + 1 : strip.area.maxY - 4, width: 0, height: 0))
                found += unseen(relocated(strip, reading) { inside.contains($0) }, in: found)
            }
        }
        return found
    }

    /// 読み直した文字を足す。数字が「1SUU」のような並びに読まれていた場所は、読み直した数字に置き換える
    private static func blend(_ found: [ScanLine], into lines: [ScanLine]) -> [ScanLine] {
        let numbers = found.flatMap(\.tokens).filter { $0.text.range(of: "^\\d{2,5}$", options: .regularExpression) != nil }
        let kept = lines.compactMap { line -> ScanLine? in
            var line = line
            line.tokens.removeAll { t in
                guard t.text.count <= 5, t.text.contains(where: \.isLetter) else { return false }
                return numbers.contains { n in
                    let shared = n.box.intersection(t.box)
                    return !shared.isNull && shared.width * shared.height > 0.5 * max(n.box.width * n.box.height, t.box.width * t.box.height)
                }
            }
            return line.tokens.isEmpty ? nil : line
        }
        return kept + unseen(found, in: kept)
    }

    /// 表で数字が抜けた行は、その行だけを切り出して読み直す。
    /// ページ全体では、縦に並んだ数字が縦書きとして読まれることがあるため
    private static func missingLines(_ reading: Reading, in image: CGImage, _ parser: CargoSheetParser) -> [ScanLine] {
        var added: [ScanLine] = []
        var page = parser.parse(reading.lines)
        // 切り出す幅を変えると読めることがある
        for inset in [0, 0.1, -0.15] as [CGFloat] {
            let holes = (page.holes + (inset == 0 ? page.countHoles : [])).prefix(60)
            guard !holes.isEmpty else { break }
            let found = holes.flatMap { reread($0.insetBy(dx: $0.width * inset, dy: 0), in: image, reading) }
            added += unseen(found, in: reading.lines + added)
            page = parser.parse(reading.lines + added)
        }
        return added
    }

    /// 「机」「台」のような1文字の品名は読み飛ばされやすい。同じ文字を3つ並べた画像にすると読める
    private static func missingNames(_ readings: [Reading], _ added: [ScanLine], in image: CGImage, _ parser: CargoSheetParser) -> [ScanLine] {
        let pages = readings.map { parser.parse(blend(added, into: $0.lines)) }
        // どちらかの読み方で読めていれば、そちらを使う
        let holes = pages[0].nameHoles.filter { a in pages[1].nameHoles.contains { $0.intersects(a.insetBy(dx: 0, dy: a.height * 0.3)) } }
        return holes.prefix(40).compactMap { hole -> ScanLine? in
            guard let ink = writing(in: hole, image), let text = tripled(ink, in: image, where: { $0.contains(where: \.isLetter) }) else { return nil }
            return ScanLine(tokens: [ScanToken(text: text, box: ink.insetBy(dx: 0, dy: ink.height * 0.15), reread: true)])
        }
    }

    /// 広い欄の端に1文字だけ書かれた「1」などの個数は読み飛ばされやすい。数字だけを切り出して読む
    private static func missingCounts(_ readings: [Reading], _ added: [ScanLine], in image: CGImage, _ parser: CargoSheetParser) -> [ScanLine] {
        let pages = readings.map { parser.parse(blend(added, into: $0.lines)) }
        let holes = pages[0].digitHoles.filter { a in pages[1].digitHoles.contains { $0.intersects(a.insetBy(dx: 0, dy: a.height * 0.3)) } }
        return holes.prefix(60).compactMap { hole -> ScanLine? in
            guard let ink = writing(in: hole, image, digits: true) else { return nil }
            var text = tripled(ink, in: image) { $0.range(of: "^[\\dIl|!]{1,3}$", options: .regularExpression) != nil }?
                .replacingOccurrences(of: "[Il|!]", with: "1", options: .regularExpression)
            // 細い縦棒1本なら「1」
            if text == nil, ink.width < ink.height * 0.3 { text = "1" }
            guard let text, Int(text) ?? 0 > 0 else { return nil }
            return ScanLine(tokens: [ScanToken(text: text, box: ink.insetBy(dx: 0, dy: ink.height * 0.15), reread: true)])
        }
    }

    /// 切り出した文字を3つ並べて読み、2つ以上で同じに読めたものを返す
    private static func tripled(_ ink: CGRect, in image: CGImage, where usable: (String) -> Bool) -> String? {
        guard let part = enlarged(image, ink.insetBy(dx: -ink.height * 0.1, dy: 0)) else { return nil }
        let w = CGFloat(part.image.width), h = CGFloat(part.image.height), gap = h * 0.5
        let size = CGSize(width: (w + gap) * 3 + gap, height: h * 2)
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let shade = brightness(of: part.image)
        context.setFillColor(CGColor(red: shade, green: shade, blue: shade, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        for k in 0..<3 { context.draw(part.image, in: CGRect(x: gap + CGFloat(k) * (w + gap), y: h / 2, width: w, height: h)) }
        guard let strip = context.makeImage(), let found = try? lines(in: strip, japanese: true, correction: false) else { return nil }
        var texts = ["", "", ""]
        for t in found.flatMap(\.tokens).sorted(by: { $0.box.minX < $1.box.minX }) {
            // 3つがつながって読まれていれば、3等分する
            let n = max(1, min(3, Int((t.box.width / (w + gap)).rounded())))
            let from = min(max(Int((t.box.midX - gap / 2 - CGFloat(n - 1) / 2 * (w + gap)) / (w + gap)), 0), 2)
            let chars = Array(t.text)
            guard chars.count % n == 0 else { continue }
            for k in 0..<n where from + k < 3 { texts[from + k] += String(chars[(chars.count / n * k)..<(chars.count / n * (k + 1))]) }
        }
        let counts = Dictionary(grouping: texts.filter(usable), by: { $0 }).mapValues(\.count)
        guard let best = counts.max(by: { $0.value < $1.value }), best.value >= 2 else { return nil }
        return best.key
    }

    private static func gray(_ image: CGImage) -> (pixels: [UInt8], width: Int, height: Int)? {
        let w = image.width, h = image.height
        var pixels = [UInt8](repeating: 0, count: w * h)
        let drawn = pixels.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return drawn ? (pixels, w, h) : nil
    }

    private static func brightness(of image: CGImage) -> CGFloat {
        guard let g = gray(image), !g.pixels.isEmpty else { return 1 }
        return CGFloat(g.pixels.sorted()[g.pixels.count * 3 / 4]) / 255
    }

    /// ますの中に文字が書かれていれば、その範囲を返す。上下のけい線や、結合されたますのまん中に書かれた隣の行の文字を拾わないよう、高さのまん中だけを見る
    private static func writing(in cell: CGRect, _ image: CGImage, digits: Bool = false) -> CGRect? {
        let area = cell.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height)).integral
        guard !area.isNull, area.width > 8, area.height > 8, let part = image.cropping(to: area), let g = gray(part) else { return nil }
        let rows = (g.height * 3 / 10)..<(g.height * 7 / 10)
        let band = rows.flatMap { y in g.pixels[(y * g.width)..<((y + 1) * g.width)] }.sorted()
        guard !band.isEmpty else { return nil }
        let dark = Int(Double(band[band.count * 3 / 4]) * 0.66)
        // 縦のけい線は、上から下まで続いている
        func darkness(_ x: Int, _ rows: Range<Int>) -> Int { rows.reduce(0) { $0 + (Int(g.pixels[$1 * g.width + x]) < dark ? 1 : 0) } }
        let counts = (0..<g.width).map { x in darkness(x, 0..<g.height) * 10 > g.height * 9 ? 0 : darkness(x, rows) }
        let need = CGFloat(g.height * g.height) * (digits ? 0.012 : 0.035)
        guard CGFloat(counts.reduce(0, +)) > need else { return nil }
        // 左から続く文字のまとまり
        let reach = digits ? g.height / 3 : g.height
        let pale = Int(Double(band[band.count * 3 / 4]) * 0.8), edge = max(g.height / 10, 2)
        var start = 0
        while let first = counts.indices.first(where: { $0 >= start && counts[$0] >= 2 }) {
            var last = first
            for x in first..<g.width where counts[x] >= 2 { if x - last > reach { break }; last = x }
            start = last + 1
            guard last - first > g.height / (digits ? 25 : 5) else { continue }
            if digits {
                // 上下の端まで続いている縦線は、数字の「1」ではなくけい線
                let columns = max(first - 1, 0)...min(last + 1, g.width - 1)
                func touched(_ rows: Range<Int>) -> Bool {
                    rows.filter { y in columns.contains { Int(g.pixels[y * g.width + $0]) < pale } }.count * 2 > rows.count
                }
                if last - first < g.height / 3, touched(0..<edge) || touched((g.height - edge)..<g.height) { continue }
                guard CGFloat(counts[first...last].reduce(0, +)) > need else { continue }
            }
            return CGRect(x: area.minX + CGFloat(first), y: area.minY, width: CGFloat(last - first + 1), height: area.height)
        }
        return nil
    }

    /// すでに読めている文字と重なるものを除く
    private static func unseen(_ found: [ScanLine], in lines: [ScanLine]) -> [ScanLine] {
        let known = lines.filter { !$0.stacked }.flatMap(\.tokens).map(\.box)
        return found.compactMap { line in
            var line = line
            line.tokens.removeAll { token in
                known.contains { k in
                    let shared = k.intersection(token.box)
                    return !shared.isNull && shared.width * shared.height > 0.3 * min(k.width * k.height, token.box.width * token.box.height)
                }
            }
            return line.tokens.isEmpty ? nil : line
        }
    }

    private static func reread(_ hole: CGRect, in image: CGImage, _ reading: Reading) -> [ScanLine] {
        guard let strip = enlarged(image, hole) else { return [] }
        // 端に写り込んだ上下の行と、切り口にかかってけたが欠けたかもしれない数字は使わない
        return relocated(strip, reading) { box in
            abs(box.midY - strip.area.midY) < strip.area.height * 0.3 && box.minX > strip.area.minX + 3 && box.maxX < strip.area.maxX - 3
        }
    }

    /// 切り出した画像を読み、文字の位置をもとのページの位置に直す
    private static func relocated(_ strip: (image: CGImage, area: CGRect, scale: CGFloat), _ reading: Reading,
                                  where usable: (CGRect) -> Bool) -> [ScanLine] {
        guard let found = try? lines(in: strip.image, japanese: reading.japanese, correction: reading.correction) else { return [] }
        // 縦に並んだ数字は、横倒しや上下逆さまの文字として読まれることがある（「880」が「088」になる）
        return found.filter { !$0.stacked && abs($0.angle) < 1 }.compactMap { line in
            let tokens = line.tokens.compactMap { token -> ScanToken? in
                var t = token
                t.reread = true
                t.box = CGRect(x: strip.area.minX + t.box.minX / strip.scale, y: strip.area.minY + t.box.minY / strip.scale,
                               width: t.box.width / strip.scale, height: t.box.height / strip.scale)
                return usable(t.box) ? t : nil
            }
            return tokens.isEmpty ? nil : ScanLine(tokens: tokens, angle: line.angle)
        }
    }

    private static func enlarged(_ image: CGImage, _ rect: CGRect) -> (image: CGImage, area: CGRect, scale: CGFloat)? {
        let area = rect.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height)).integral
        guard !area.isNull, area.width > 8, area.height > 8, let part = image.cropping(to: area) else { return nil }
        let scale: CGFloat = 2
        let size = CGSize(width: area.width * scale, height: area.height * scale)
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(part, in: CGRect(origin: .zero, size: size))
        return context.makeImage().map { ($0, area, scale) }
    }

    typealias PhotoPage = (image: CGImage, page: ScanPage)

    /// 写真から読むとき。紙の写り方がまちまちなので、向きを直しながら読み、いちばんよく読めたものを使う。
    /// 返す画像は、読み取った位置を切り抜くためのもの
    static func readPhoto(_ image: CGImage, findPaper: Bool = true) throws -> PhotoPage {
        func attempt(_ image: CGImage) throws -> (image: CGImage, readings: [Reading], page: ScanPage) {
            let readings = try recognize(image)
            return (image, readings, page(readings, in: image, filling: false))
        }
        var best = try attempt(image)
        /// 行の傾き。上端と下端の大きいほう
        func slant(_ a: (image: CGImage, readings: [Reading], page: ScanPage)) -> CGFloat {
            let skew = CargoSheetParser.skew(of: a.readings[0].lines)
            return max(abs(skew.slope(at: 0)), abs(skew.slope(at: CGFloat(a.image.height))))
        }
        func improve(_ other: CGImage?, flattened: Bool = false, leveled: Bool = false) {
            guard let other, let next = try? attempt(other), !next.page.records.isEmpty else { return }
            if best.page.score > 0 {
                // 紙でないものを紙と間違えて補正すると、行がかえって傾く
                if flattened, next.page.warp >= best.page.warp + 0.02 || slant(next) > slant(best) + 0.01 { return }
                // 行が水平になっていれば、点数が少し下がっても、読み直しや切り抜きの位置が正確になる
                let allowance = leveled && slant(next) < 0.01 ? 0.8 : 1
                guard Double(next.page.score) >= Double(best.page.score) * allowance else { return }
            }
            best = next
        }
        // 文字の並びが傾いていれば水平に直す。横向きや逆さまに撮った写真もここで起こす
        if abs(best.page.angle) > 0.035 {
            improve(render(CIImage(cgImage: image).transformed(by: CGAffineTransform(rotationAngle: best.page.angle))))
        }
        if findPaper { improve(straightened(best.image, heading: best.page.heading), flattened: true) }
        // 紙を見つけ損ねると、行が上と下で違う向きに傾いたまま残る。行が水平になるように直して読み直す
        improve(leveled(best.image, CargoSheetParser.skew(of: best.readings[0].lines)), leveled: true)
        return (best.image, page(best.readings, in: best.image, filling: true))
    }

    private static func render(_ image: CIImage) -> CGImage? {
        guard !image.extent.isInfinite, image.extent.width > 50, image.extent.height > 50 else { return nil }
        // 回してできた余白は白で埋める
        let area = image.extent.integral
        return CIContext().createCGImage(image.composited(over: CIImage(color: .white).cropped(to: area)), from: area)
    }

    /// 表の行が水平になるように直す。もともと水平なら nil
    private static func leveled(_ image: CGImage, _ skew: CargoSheetParser.Skew) -> CGImage? {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let ends = [skew.slope(at: 0), skew.slope(at: h)]
        guard ends.contains(where: { abs($0) > 0.006 }), ends.allSatisfy({ abs($0) < 0.3 }), abs(skew.b) * w < 0.5 else { return nil }
        func corner(_ x: CGFloat, _ y: CGFloat) -> CIVector {
            CIVector(x: skew.x0 + (x - skew.x0) / (1 + skew.b * (x - skew.x0)), y: h - skew.level(x, y))
        }
        return render(CIImage(cgImage: image).applyingFilter("CIPerspectiveTransform", parameters: [
            "inputTopLeft": corner(0, 0), "inputTopRight": corner(w, 0),
            "inputBottomLeft": corner(0, h), "inputBottomRight": corner(w, h),
        ]))
    }

    /// 写真の中から紙を見つけて、正面から見た形に直す。紙が見つからなければ nil
    private static func straightened(_ image: CGImage, heading: CGRect) -> CGImage? {
        let request = VNDetectDocumentSegmentationRequest()
        try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        guard let paper = request.results?.first, paper.confidence > 0.7,
              paper.boundingBox.width * paper.boundingBox.height > 0.15 else { return nil }
        let w = CGFloat(image.width), h = CGFloat(image.height)
        // 黒い見出しの下の白い部分だけを紙と間違えたもの。そのまま使うと見出しが切り落とされる
        if !heading.isNull {
            let top = [paper.topLeft, paper.topRight].map { CGPoint(x: $0.x * w, y: (1 - $0.y) * h) }
            let along = (heading.midX - top[0].x) / max(top[1].x - top[0].x, 1)
            if heading.maxY < top[0].y + (top[1].y - top[0].y) * along { return nil }
        }
        func corner(_ p: CGPoint) -> CIVector { CIVector(x: p.x * w, y: p.y * h) }
        let flat = CIImage(cgImage: image).applyingFilter("CIPerspectiveCorrection", parameters: [
            "inputTopLeft": corner(paper.topLeft), "inputTopRight": corner(paper.topRight),
            "inputBottomLeft": corner(paper.bottomLeft), "inputBottomRight": corner(paper.bottomRight),
        ])
        return render(flat)
    }

    static func lines(in image: CGImage, japanese: Bool, correction: Bool) throws -> [ScanLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = japanese ? ["ja-JP", "en-US"] : ["en-US"]
        request.usesLanguageCorrection = correction
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        let w = CGFloat(image.width), h = CGFloat(image.height)
        func pixels(_ r: CGRect) -> CGRect {
            CGRect(x: r.minX * w, y: (1 - r.maxY) * h, width: r.width * w, height: r.height * h)
        }
        return (request.results ?? []).compactMap { observation in
            guard let best = observation.topCandidates(1).first else { return nil }
            let whole = pixels(observation.boundingBox)
            let text = best.string
            let count = CGFloat(max(text.count, 1))
            var tokens: [ScanToken] = []
            var start = text.startIndex
            while start < text.endIndex {
                if text[start].isWhitespace { start = text.index(after: start); continue }
                let end = text[start...].firstIndex(where: \.isWhitespace) ?? text.endIndex
                // 文字ごとの位置が取れないときは、文字数の割合で分ける
                let from = CGFloat(text.distance(from: text.startIndex, to: start)) / count
                let to = CGFloat(text.distance(from: text.startIndex, to: end)) / count
                var box = CGRect(x: whole.minX + whole.width * from, y: whole.minY,
                                 width: whole.width * (to - from), height: whole.height)
                if let r = try? best.boundingBox(for: start..<end) {
                    let p = pixels(r.boundingBox)
                    if p.width > 0, p.height > 0 { box = p }
                }
                tokens.append(ScanToken(text: String(text[start..<end]), box: box))
                start = end
            }
            let dx = (observation.topRight.x - observation.topLeft.x) * w
            let dy = (observation.topLeft.y - observation.topRight.y) * h
            return tokens.isEmpty ? nil : ScanLine(tokens: tokens, angle: atan2(dy, dx),
                                                   stacked: whole.height > whole.width * 1.3 && text.count > 1)
        }
    }
}

// MARK: - 荷物への組み立て

private struct Rx {
    let regex: NSRegularExpression
    init(_ pattern: String) {
        regex = try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }
    func all(_ s: String) -> [NSTextCheckingResult] {
        regex.matches(in: s, range: NSRange(location: 0, length: (s as NSString).length))
    }
    func first(_ s: String) -> NSTextCheckingResult? { all(s).first }
    func hits(_ s: String) -> Bool { first(s) != nil }
}

private extension NSTextCheckingResult {
    func text(_ group: Int, in s: String) -> String? {
        let r = range(at: group)
        return r.location == NSNotFound ? nil : (s as NSString).substring(with: r)
    }
    func number(_ group: Int, in s: String) -> Double? { text(group, in: s).flatMap(Double.init) }
}

struct CargoSheetParser {
    /// 左右に並んだ表の分け方。nil なら文字の並びから調べる
    var splits: [Split]?

    // 表の見出し
    private enum Kind { case name, size, length, width, height, diameter, weight, totalWeight, quantity, other }
    private struct Column {
        var kind: Kind
        var minX: CGFloat
        var maxX: CGFloat
        /// 「高さ×幅×奥行」のように高さが先に書かれた寸法欄で、高さが何番目か
        var heightIndex = 2
        /// 「長さ」とはっきり書かれた欄（「奥行」「縦」などと区別する）
        var saysLength = false
        /// 欄の数字がほとんど5や10の倍数
        var even = false
        /// 見出しではなく、中身の文字の並びから分かった場所
        var exact = false
        /// 中身が数字ばかりの列
        var numbers = false
        /// 「物品 No.」の「物品」のような、品名とは言いきれない見出し
        var weakName = false
        /// 「No.」「番号」のような行番号の見出し
        var index = false
    }
    private static let strongName = Rx("品名|名称|品目|名前|item|name|description")
    private static let lengthWord = Rx("長さ|^長|length|^L(?![a-z])")

    /// 長さと幅の決め方をそろえる。「長さ」と書いてあればそこを長さとし、
    /// 「幅・奥行」「横・縦」などは、見出しを読めなかったときと同じく紙の並び順に長さ・幅とする
    private static func ordered(_ header: Header) -> Header {
        var h = header
        guard let l = h.columns.firstIndex(where: { $0.kind == .length }), let w = h.columns.firstIndex(where: { $0.kind == .width }),
              !h.columns[l].saysLength, h.columns[w].minX < h.columns[l].minX else { return h }
        h.columns[l].kind = .width
        h.columns[w].kind = .length
        return h
    }

    private struct Header {
        var columns: [Column] = []
        var lengthUnit: InputUnit?
        var weightUnit: InputUnit?
        /// 個数を「正」の字で数えている表
        var tally = false
        /// 表の数字1文字の幅。分からなければ0
        var digit: CGFloat = 0
        /// 見出しではなく、中身から寸法の欄と分かった
        var sizeGuessed = false
        /// 見出しのない表で、文字の並びから欄を決めたもの
        var inferred = false
        /// 欄の場所を、見出しではなく中身の文字の並びから決めたもの
        var laned = false

        /// 数字の並びから補った長さ・幅・高さの欄を、次の行からの見出しとして使う
        mutating func adopt(_ sides: [Column]) {
            columns.removeAll { [.length, .width, .height].contains($0.kind) }
            columns += sides
        }
    }

    private static let lengthUnit = "(?:mm|cm|ミリ|センチ|メートル|インチ|inch(?:es)?|in(?![a-z])|ft(?![a-z])|m(?![a-z0-9]))"
    private static let weightUnit = "(?:kg(?![a-wyz])|k\\s?[q9](?![a-z0-9])|キロ(?:グラム)?|トン|ポンド|グラム|lbs?(?![a-z])|oz(?![a-z])|tons?(?![a-z])|t(?![a-z])|k(?![a-z])|g(?![a-z]))"
    private static let quantityUnit = "(?:個(?!室|人|所|別)|脚|面|コ(?![ァ-ヶー])|ケース|ケ(?![ァ-ヶー])|ヶ|箱|本(?!脚)|缶|袋|枚|台|体|巻|束|梱包|梱|丁|基|セット|パレット|p[ce]s?(?![a-z\\p{L}])|pieces?(?![a-z])|ctns?(?![a-z])|cartons?(?![a-z])|box(?:es)?(?![a-z])|bags?(?![a-z])|drums?(?![a-z])|sets?(?![a-z])|ea(?![a-z])|units?(?![a-z])|c/?s(?![a-z])|p/?l(?![a-z]))"
    private static let number = "(\\d+(?:\\.\\d+)?)(?!\\d|\\.\\d)"
    /// 寸法の最後の数字が、実は重さや個数ではないことを確かめる
    private static let notOther = "(?!\\s*(?:" + weightUnit + "|" + quantityUnit + "))"

    private static let part = "([LWDH])?\\s*[:=]?\\s*" + number + "\\s*(" + lengthUnit + ")?\\s*([LWDH](?![a-z]))?"
    private static let size3 = Rx("(?<![\\d.])" + part + "\\s*×\\s*" + part + "\\s*×\\s*" + part + notOther)
    private static let size2 = Rx("(?<![\\d.×])" + part + "\\s*×\\s*" + part + notOther)
    private static let round = Rx("(?:(?:φ|直径|(?<!直)径|diameter|dia\\.?)\\s*[:=]?\\s*" + number + "\\s*(" + lengthUnit + ")?|(?<![\\d.])" + number + "\\s*(" + lengthUnit + ")?\\s*φ)"
        + "(?:[\\s×、,/]*(?:H|高さ|高|長さ|L)?\\s*[:=]?\\s*" + number + "\\s*(" + lengthUnit + ")?" + notOther + ")?")
    /// 「250×H600」のように、高さの前に数字が1つだけあるもの。直径の「φ」が抜けたか、「6250」のように数字に読まれている
    private static let lostRound = Rx("(?<![\\p{L}\\d.×])(?<!×\\s)(?:[04689]\\s)?" + number + "\\s*(" + lengthUnit + ")?\\s*×\\s*H\\s*" + number + "\\s*(" + lengthUnit + ")?")
    /// 上と同じで、区切りの点も読めなかったもの（「1800 H630」）
    private static let lostRoundLoose = Rx("(?<![\\p{L}\\d.×])(?<!×\\s)(?:[04689]\\s)?(\\d{3,})\\s*(" + lengthUnit + ")?\\s+H\\s*" + number + "\\s*(" + lengthUnit + ")?")
    private static let labelLength = Rx("(?:長さ|長|縦|たて|タテ|奥行き?|length|(?<![a-z\\d])[LD])\\s*[:=]?\\s*" + number + "\\s*(" + lengthUnit + ")?" + notOther)
    private static let labelWidth = Rx("(?:幅|巾|横|よこ|ヨコ|width|(?<![a-z\\d])W)\\s*[:=]?\\s*" + number + "\\s*(" + lengthUnit + ")?" + notOther)
    private static let labelHeight = Rx("(?:高さ|高|厚さ|厚み|height|(?<![a-z\\d])H)\\s*[:=]?\\s*" + number + "\\s*(" + lengthUnit + ")?" + notOther)
    private static let labelTotalWeight = Rx("(?:総重量|合計重量|重量計|total\\s*(?:weight|wt\\.?))\\s*[:=]?\\s*" + number + "\\s*(" + weightUnit + ")?")
    private static let labelWeight = Rx("(?:重量|重さ|単重|質量|weight|wt\\.?|g\\.?w\\.?)\\s*[:=]?\\s*" + number + "\\s*(" + weightUnit + ")?")
    // 「4tトラック」「10t車」は輸送機器の呼び名なので重さにしない
    private static let unitWeight = Rx("(?<![\\d.])" + number + "\\s*(" + weightUnit + ")(?!\\s*(?:トラック|車|ウイング|ウィング|平ボディ|用|truck))")
    private static let labelQuantity = Rx("(?:数量|個数|員数|本数|枚数|箱数|qty\\.?|quantity|数)\\s*[:=]?\\s*(\\d+)(?!\\d|\\.\\d)(?:\\s*" + quantityUnit + ")?")
    // 「12個入」は中身の数なので個数にしない
    private static let unitQuantity = Rx("(?<![\\d.])(\\d+)\\s*" + quantityUnit + "(?!\\s*(?:入|目))")
    private static let timesQuantity = Rx("(?<![a-z0-9])[×x*]\\s*(\\d+)(?!\\d|\\.\\d)")
    private static let bare = Rx("(?<![\\p{L}\\d.\\-/])" + number + "\\s*(" + lengthUnit + ")?(?![\\p{L}\\d\\-/])")

    private static let noise = Rx("0\\d{1,4}-\\d{1,4}-\\d{3,4}"
        + "|(?<!\\d)\\d{4}\\s*[/年.\\-]\\s*\\d{1,2}\\s*[/月.\\-]\\s*\\d{1,2}(?!\\d)\\s*日?"
        + "|\\d{1,2}\\s*月\\s*\\d{1,2}\\s*日|(?<![\\d/])\\d{1,2}/\\d{1,2}(?:/\\d{1,2})?(?![\\d/])"
        + "|\\d+(?:\\.\\d+)?\\s*(?:m3|cbm|才(?!\\p{L}))")
    private static let total = Rx("^\\s*(?:合\\s*[計言訃]|小\\s*[言訃]|総\\s*計|小\\s*計|総合計|計(?!\\p{L})|sub\\s*total|total|grand)")
    private static let pageUnit = Rx("(?:単\\s*位|units?)\\s*[:=]?\\s*\\(?\\s*(c\\s?m|m\\s?m|" + lengthUnit + ")")
    private static let leadingNumber = Rx("^\\s*(?:no\\.?\\s*\\d{1,3}(?=\\s)|\\d{1,3}\\s*[.):、](?!\\d)|[・•●○◯■□◆◇★☆※\\-*]+)\\s*")
    private static let leadingIndex = Rx("^\\s*\\d{1,3}\\s+(?=\\p{L})")
    /// 「1人用」「1段」のような言葉は除く
    private static let ruleAsOne = Rx("^1(?=[\\p{Han}\\p{Katakana}])(?![人段号階口枚連台個本面列名畳組式脚箱次])")
    private static let gluedNumber = Rx("^\\d{1,3}[\\s/.、|Il\\])]*(?=[\\p{L}(])")
    private static let sectionTitle = Rx("^\\s*[【〔［\\[<〈《≪■●◆▼○◎]|^\\s*[くｸ].*[>〉》≫]\\s*$")
    /// 備考などに書かれた寸法
    private static let writtenSize = Rx("\\d\\s*×|[φ×LWDH]\\s?\\d")
    /// 「73cm×」「180cm」のように、寸法が途中で分かれて読まれたもの
    private static let sizePart = Rx("\\d\\s*(?:" + lengthUnit + ")\\s*×|^\\s*\\d+(?:\\.\\d+)?\\s*(?:" + lengthUnit + ")\\s*$")
    /// 表の下の注意書き
    private static let note = Rx("^\\s*(?:※|注\\s*[)\\d:])")
    private static let ditto = Rx("^\\s*(?:〃|々|同上|同じ|\"|''|′′|ditto)\\s*$")
    private static let roundWords = Rx("ドラム|円柱|円筒|円卓|円形|丸テーブル|丸椅子|丸イス|丸いす|ロール|パイプ|ペール|丸缶|drum|cylinder|roll(?![a-z])|pipe|pail")
    private static let leftoverLabels = Rx("(?<![\\d\\p{L}])(?:品名|品目|名称|名前|荷物名?|商品名?|貨物|寸法|サイズ|大きさ|重量|重さ|単重|総重量|数量|個数|直径|長さ|幅|高さ|size|dimensions?|weight|qty\\.?|quantity|約|各)\\s*[:=]?(?=\\s|$|[:=])|(?:品名|item|name|description)\\s*[:=]\\s*")
    private static let headerUnit = Rx("(?:^|[(\\[/\\s:]|[\\p{Han}\\p{Hiragana}\\p{Katakana}])(mm|cm|m|in|ft|kg|t|g|lbs?|oz)\\s*[)\\]]?$")

    private static let unitOnly = Rx("^[(\\[]?(?:mm|cm|m|in|ft|kg|t|g|lbs?|oz)[)\\]]?$")

    private static let kinds: [(Kind, Rx)] = [
        (.totalWeight, Rx("総重量|合計重量|重量計|計重量|total\\s*w")),
        // 「規格（幅×奥行×高さ）」は、規格と書いてあっても寸法の欄
        (.size, Rx("(?:幅|W).{0,4}[x*×✕✖╳⨯メ〆・/].{0,4}(?:奥|D|長|縦|高|H)")),
        (.other, Rx("^no\\.?$|番号|連番|記号|場所|配置|設置|部屋|部署|室名|フロア|^階数?$|^棟$|建屋|ランク|材質|仕様|^S/?N$|分類|判定|メーカー|型番|型式|規格|特記|移転先|移転元|移設先|移設元|^位置$|所在|写真|搬入|搬出|移動先|有無|備考|メモ|remark|note|容積|体積|才数|m3|cbm|入数|金額|単価|price|届|行先|コード|code")),
        (.size, Rx("寸法|外寸|内寸|サイズ|大きさ|size|dimension|(?:縦|長|L|W|H|高|幅|横|D|奥).{0,4}[×x*・/].{0,4}(?:縦|長|L|W|H|高|幅|横|D|奥)")),
        (.weight, Rx("重量|重さ|単重|質量|weight|^wt|^g\\.?w|^\\(?(?:単位\\s*[:.]?\\s*)?kg\\)?$")),
        (.quantity, Rx("数量|個数|台数|員数|本数|枚数|箱数|ケース数|qty|quantity|pcs|^数$|^count$")),
        (.diameter, Rx("直径|^径|^φ|^dia")),
        (.height, Rx("高さ|^高|厚さ|厚み|height|^H(?![a-z])")),
        (.width, Rx("幅|巾|^横|よこ|ヨコ|width|^W(?![a-z])")),
        (.length, Rx("長さ|^長$|^縦|たて|タテ|^奥|奥行|length|^[LD](?![a-z])")),
        (.name, Rx("品名|品目|項目|物品(?!リスト|一覧)|備品名?|什器|名称|名前|荷物|商品|品番|内容|貨物|荷姿|item|name|description|cargo|goods|product")),
        // 「品名」が「品夂」「品各」などと読まれたもの
        (.name, Rx("^品[\\p{Han}\\p{Katakana}]$")),
    ]

    // MARK: 行へのまとめ

    /// 傾いた手書きでもつながるように、行の右端の文字と高さを比べながら右へつなぐ
    static func rows(_ lines: [ScanLine], skew known: Skew? = nil) -> [[ScanToken]] {
        var rows: [[ScanToken]] = []
        let skew = known ?? CargoSheetParser.skew(of: lines)
        for line in lines.sorted(by: { $0.tokens[0].box.minX < $1.tokens[0].box.minX }) {
            let head = line.tokens[0].box
            var best: (index: Int, overlap: CGFloat)?
            for (i, row) in rows.enumerated() {
                guard let last = row.last?.box, last.midX < head.midX else { continue }
                // 間の欄が空いている表でも、紙の傾きの分だけ高さを直して比べる
                let shift = skew.follow(last.midX, last.midY, to: head.midX) - last.midY
                let shared = min(last.maxY + shift, head.maxY) - max(last.minY + shift, head.minY)
                let overlap = shared / max(min(last.height, head.height), 1)
                if overlap > 0.45, overlap > (best?.overlap ?? 0) { best = (i, overlap) }
            }
            if let best { rows[best.index] += line.tokens } else { rows.append(line.tokens) }
        }
        func middle(_ row: [ScanToken]) -> CGFloat {
            row.reduce(0) { $0 + skew.level($1.box) } / CGFloat(row.count)
        }
        return rows.sorted { middle($0) < middle($1) }
    }

    /// 紙の行の傾き。斜めから撮った写真では行どうしが平行にならず、上のほうと下のほうで傾きが違う。
    /// 横位置 x0 での高さが c の行は、傾き a + b·c で進む
    struct Skew {
        var x0: CGFloat = 0
        var a: CGFloat = 0
        var b: CGFloat = 0
        /// その場所を通る行の、x0 での高さ
        func level(_ x: CGFloat, _ y: CGFloat) -> CGFloat { (y - a * (x - x0)) / max(1 + b * (x - x0), 0.2) }
        func level(_ box: CGRect) -> CGFloat { level(box.midX, box.midY) }
        /// (x, y) を通る行の、別の横位置での高さ
        func follow(_ x: CGFloat, _ y: CGFloat, to other: CGFloat) -> CGFloat {
            let c = level(x, y)
            return c + (a + b * c) * (other - x0)
        }
        func slope(at y: CGFloat) -> CGFloat { a + b * y }
    }

    static func skew(of lines: [ScanLine]) -> Skew {
        let lines = lines.filter { !$0.stacked }
        let boxes = lines.flatMap(\.tokens).map(\.box)
        let whole = tilt(of: lines)
        var skew = Skew(x0: 0, a: whole, b: 0)
        guard lines.count >= 40, let left = boxes.map(\.minX).min(), let right = boxes.map(\.maxX).max(),
              let top = boxes.map(\.minY).min(), let bottom = boxes.map(\.maxY).max(), right > left, bottom > top else { return skew }
        skew.x0 = (left + right) / 2
        let height = boxes.map(\.height).sorted()[boxes.count / 2]
        let span = bottom - top, center = (top + bottom) / 2, bin = max(height / 4, 1)
        // 近くの文字どうしの高さの差。遠くだけを見ると、1行ずれた並びもそろって見えてしまう
        var pairs: [(y: CGFloat, dx: CGFloat, dy: CGFloat, weight: CGFloat)] = []
        for a in boxes {
            for b in boxes where b.minX > a.maxX && b.minX - a.maxX < height * 16 && abs(b.midY - a.midY) < height * 2.5 {
                let dx = b.midX - a.midX
                pairs.append((a.midY, dx, b.midY - a.midY, 1 / (1 + dx / (8 * height))))
            }
        }
        guard pairs.count >= 20 else { return skew }
        var best: (score: CGFloat, middle: CGFloat, half: CGFloat) = (0, whole, 0)
        /// 表のまん中での傾き middle と、下端とまん中での傾きの差 half を変えながら、文字がいちばんはっきり横の行にそろうところを探す
        func search(_ m: CGFloat, _ h: CGFloat, _ steps: (CGFloat, CGFloat), _ counts: (Int, Int)) {
            var sums = [CGFloat](repeating: 0, count: Int(span * 1.6 / bin) + 4)
            for i in -counts.0...counts.0 {
                for k in -counts.1...counts.1 {
                    let middle = m + CGFloat(i) * steps.0, half = h + CGFloat(k) * steps.1
                    let b = half / (span / 2), t = Skew(x0: skew.x0, a: middle - b * center, b: b)
                    var near: CGFloat = 0
                    for p in pairs { near += max(0, 0.4 - abs(p.dy - (t.a + b * p.y) * p.dx) / height) * p.weight }
                    guard near > 0 else { continue }
                    for n in sums.indices { sums[n] = 0 }
                    for box in boxes {
                        let at = (t.level(box) - top + span * 0.3) / bin
                        guard at > 0, Int(at) + 1 < sums.count else { continue }
                        let f = at - at.rounded(.down)
                        sums[Int(at)] += 1 - f
                        sums[Int(at) + 1] += f
                    }
                    var score: CGFloat = 0
                    for n in 1..<sums.count { score += sums[n] * (sums[n] + sums[n - 1]) }
                    if score * near > best.score { best = (score * near, middle, half) }
                }
            }
        }
        search(0, 0, (0.0025, 0.005), (32, 10))
        guard best.score > 0 else { return skew }
        search(best.middle, best.half, (0.0006, 0.0012), (4, 4))
        skew.b = best.half / (span / 2)
        skew.a = best.middle - skew.b * center
        return skew
    }

    private static func tilt(of lines: [ScanLine]) -> CGFloat {
        let angles = lines.map(\.angle).sorted()
        let middle = angles.isEmpty ? 0 : angles[angles.count / 2]
        return tilt(lines.flatMap(\.tokens).map(\.box), near: abs(middle) < 0.06 ? tan(middle) : 0)
    }

    /// 紙の傾き（右へ1進むと下へいくつずれるか）。文字がいちばん横一列にそろう傾きを探す。
    /// 初めの値では約0.1度ずつ、左右3度まで
    static func tilt(_ boxes: [CGRect], step: CGFloat = 0.0018, count: Int = 30, near expected: CGFloat? = nil) -> CGFloat {
        let sample = boxes.count > 300 ? Array(boxes.prefix(300)) : boxes
        guard sample.count > 3 else { return 0 }
        let height = sample.map(\.height).sorted()[sample.count / 2]
        var best: (slope: CGFloat, score: CGFloat) = (0, -1)
        for k in -count...count {
            let slope = CGFloat(k) * step
            var score = -abs(CGFloat(k)) * 0.01
            for i in sample.indices {
                for j in sample.indices where sample[j].minX > sample[i].maxX {
                    let off = abs(sample[j].midY - sample[i].midY - (sample[j].midX - sample[i].midX) * slope) / height
                    // 近くの文字どうしほど重く見る
                    if off < 0.4 { score += (0.4 - off) * height * 8 / (height * 8 + sample[j].midX - sample[i].midX) }
                }
            }
            // 行の多い表では1行ずれた並びもそろって見えるので、文字そのものの傾きに近いほうを選ぶ
            if let expected { score *= max(0, 1 - 4 * abs(slope - expected)) }
            if score > best.score { best = (slope, score) }
        }
        return best.slope
    }

    // MARK: 文字の整え方

    private static func clean(_ raw: String) -> String {
        // 丸数字は行番号として使われるので、ただの数字に変わる前に外す。「執務机①」のように言葉の後ろに付いたものは名前の一部として残す
        var s = "", part = ""
        for c in raw {
            guard let v = c.unicodeScalars.first?.value, (0x2460...0x2473).contains(v) else { part.append(c); continue }
            guard let last = part.last ?? s.last, last.isLetter || last == ")" || last == "）" else { continue }
            s += part.precomposedStringWithCompatibilityMapping + String(c)
            part = ""
        }
        s += part.precomposedStringWithCompatibilityMapping
        // 「1,200」→「1200」
        while let m = Rx("(\\d)[,，](\\d{3})(?!\\d)").first(s) {
            s = (s as NSString).replacingCharacters(in: m.range, with: m.text(1, in: s)! + m.text(2, in: s)!)
        }
        // 「48,5」は小数点の読み違い
        s = s.replacingOccurrences(of: "(?<=\\d),(?=\\d{1,2}(?!\\d))", with: ".", options: .regularExpression)
        return s
    }

    /// 長さを変えずに、記号と数字の読み違いをそろえる（文字と位置の対応を保つため）
    private static func normalize(_ raw: String) -> String {
        let s = NSMutableString(string: raw)
        for c in ["Φ", "Ø", "ø", "⌀", "∅", "ф", "Ф"] {
            s.replaceOccurrences(of: c, with: "φ", range: NSRange(location: 0, length: s.length))
        }
        for c in ["|", "｜", "│", "¦"] {   // 表のけい線
            s.replaceOccurrences(of: c, with: " ", range: NSRange(location: 0, length: s.length))
        }
        for m in Rx("(?<![a-z])[Oo](?=\\d)|(?<=\\d)[Oo](?![a-z])").all(s as String) { s.replaceCharacters(in: m.range, with: "0") }
        for m in Rx("(?<=\\d)[lI](?=\\d)|(?<![a-z\\d])[lI](?=0)").all(s as String) { s.replaceCharacters(in: m.range, with: "1") }
        let times = Rx("\\d\\s*(?:" + lengthUnit + "|φ|[LWDH])?\\s*([x*×✕✖╳⨯✗✘хХメ〆乂+])(?=\\s*[φLWDH]?\\s*\\d)")
        for m in times.all(s as String) { s.replaceCharacters(in: m.range(at: 1), with: "×") }
        // 「W800・D800・H700」「φ250・H600」の区切り。点は「-」「.」「'」などにも読まれるので、記号なら何でも区切りとみなす
        for m in Rx("\\d\\s?(?:" + lengthUnit + ")?\\s{0,2}([^\\p{L}\\p{N}\\s×()])(?=\\s{0,2}[LWDHφ]\\s?\\d)").all(s as String) { s.replaceCharacters(in: m.range(at: 1), with: "×") }
        // 「φ250・H600」の φ は「$」「◎」「•」「中」「ゆ」「め」など、写真ごとに違う字に読まれる。
        // 字を決めつけず、高さの前の数字に付いた記号や1文字を φ とみなす
        let roundSize = "(?=\\s?\\d+(?:\\.\\d+)?\\s?(?:" + lengthUnit + ")?\\s*×?\\s*H\\s?\\d)"
        for m in Rx("(?<![\\p{L}\\p{N}])(?:[^\\p{L}\\p{N}\\s×.,\\-()/]|[中のゆめゅぬ日申Ο〇Qoqpbe])" + roundSize).all(s as String) where m.range.length == 1 {
            s.replaceCharacters(in: m.range, with: "φ")
        }
        // 手書きの「φ」は「中」や「$」と読まれることがある
        for m in Rx("[中$¢](?=\\s?\\d+(?:\\.\\d+)?\\s*×)").all(s as String) { s.replaceCharacters(in: m.range, with: "φ") }
        return s as String
    }

    private static func inputUnit(_ raw: String?) -> InputUnit? {
        guard let u = raw?.lowercased().replacingOccurrences(of: " ", with: "") else { return nil }
        switch u {
        case "mm", "ミリ": return .mm
        case "cm", "センチ": return .cm
        case "m", "メートル": return .m
        case "in", "inch", "inches", "インチ": return .inch
        case "ft": return .ft
        case "kg", "kq", "k9", "k", "キロ", "キログラム": return .kg
        case "t", "ton", "tons", "トン": return .t
        case "g", "グラム": return .g
        case "lb", "lbs", "ポンド": return .lb
        case "oz": return .oz
        default: return nil
        }
    }

    // MARK: 1行の読み取り

    /// 「90cm×45cm×」の続きが読めず、隣の個数を3つ目の寸法にしていないか
    private static func takesQuantity(_ m: NSTextCheckingResult, _ row: Row, _ header: Header?) -> Bool {
        guard header?.laned == true, NSIntersectionRange(m.range(at: 6), m.range(at: 10)).length == 0 else { return false }
        let second = row.span(m.range(at: 6)), third = row.span(m.range(at: 10))
        guard third.0 > second.0, let c = column(at: third, in: header) else { return false }
        return c.kind == .quantity && c.minX > second.1
    }

    /// 途中経過。読み取った部分は空白で消していき、残った文字を名前にする
    private struct Row {
        var tokens: [ScanToken]
        var ranges: [NSRange]
        var text: String

        init(_ source: [ScanToken]) {
            tokens = []; ranges = []
            var joined = ""
            for t in source {
                var s = CargoSheetParser.clean(t.text)
                // 表のけい線やごみが数字にくっついて「50)」「.70」と読まれたもの
                if !tokens.isEmpty, let m = Rx("^[.・']?(\\d+(?:\\.\\d+)?)[)\\]」]?$").first(s) { s = m.text(1, in: s) ?? s }
                guard !s.isEmpty else { continue }
                // 「12. 5kg」のように小数点の後ろで切れていれば、つなげて読む
                let split = tokens.count > 1 && s.first?.isNumber == true
                    && joined.range(of: "\\d\\.$", options: .regularExpression) != nil
                if !joined.isEmpty, !split { joined += " " }
                ranges.append(NSRange(location: (joined as NSString).length, length: (s as NSString).length))
                joined += s
                tokens.append(t)
            }
            text = CargoSheetParser.normalize(joined)
        }

        mutating func erase(_ r: NSRange) {
            text = (text as NSString).replacingCharacters(in: r, with: String(repeating: " ", count: r.length))
        }
        func touched(_ r: NSRange) -> [ScanToken] {
            zip(tokens, ranges).filter { NSIntersectionRange($0.1, r).length > 0 }.map(\.0)
        }
        /// 数字と単位が続けて書かれているか（離れていれば、表の別の欄）
        func close(_ r: NSRange) -> Bool {
            let boxes = touched(r).map(\.box)
            return zip(boxes, boxes.dropFirst()).allSatisfy { $1.minX - $0.maxX < 1.2 * max($0.height, $1.height) }
        }
        func span(_ r: NSRange) -> (CGFloat, CGFloat) {
            let boxes = touched(r).map(\.box)
            return (boxes.map(\.minX).min() ?? 0, boxes.map(\.maxX).max() ?? 0)
        }
        var box: CGRect { tokens.reduce(CGRect.null) { $0.union($1.box) } }
    }

    /// 文字1つがどの欄のものか。長い名前は隣の欄まではみ出すので、書き始めの位置も見る
    private static func column(of token: ScanToken, in header: Header) -> Column? {
        let box = token.box
        let found = column(at: (box.minX, box.maxX), in: header)
        if found?.kind == .name, !token.text.contains(where: \.isLetter), strays((box.minX, box.maxX), in: header) { return nil }
        // 品名の列より左に離れて書かれた「一般書コーナー」などは、場所や分類の欄
        if header.laned, let found, found.kind == .name, found.exact, box.maxX < found.minX - box.height {
            return Column(kind: .other, minX: box.minX, maxX: box.maxX)
        }
        // 品名からずっと右に離れた文字は、見出しを読めなかったメーカーなどの欄
        if header.laned, !header.inferred, let found, found.kind == .name, found.exact, box.minX > found.maxX + 6 * box.height {
            return Column(kind: .other, minX: box.minX, maxX: box.maxX)
        }
        // 「8パシッド」のように行番号とつながって読まれた短い品名
        if header.laned, let name = header.columns.first(where: { $0.kind == .name }), name.exact,
           let found, found.kind == .other, let index = indexColumn(header), found.minX == index.minX, box.maxX > name.minX + box.height,
           token.text.contains(where: \.isLetter) { return name }
        // 欄の場所が文字の並びから分かっている表では、ほかの欄に重なる文字や、品名より左の文字を品名にしない
        if header.laned, let found, found.kind != .name, let name = header.columns.first(where: { $0.kind == .name }), name.exact,
           (box.maxX > found.minX && box.minX < found.maxX) || box.midX < name.minX || box.minX > name.maxX + 3 * box.height { return found }
        guard found?.kind != .name, let name = header.columns.first(where: { $0.kind == .name }),
              token.text.contains(where: \.isLetter), !token.text.hasPrefix("正"),
              let next = header.columns.map(\.minX).filter({ $0 > name.maxX }).min(),
              box.minX < next - box.width * 0.4 else { return found }
        return name
    }

    /// 品名の左にある行番号の列
    private static func indexColumn(_ header: Header) -> Column? {
        guard header.laned, let name = header.columns.first(where: { $0.kind == .name }), name.exact else { return nil }
        return header.columns.last { $0.kind == .other && $0.numbers && ($0.minX + $0.maxX) / 2 < name.minX }
    }

    /// 長さ・幅・高さの見出しが欠けた表で、品名の見出しより右に離れた数字。欠けた欄の寸法かもしれないので、品名には入れない
    private static func strays(_ span: (CGFloat, CGFloat), in header: Header) -> Bool {
        guard let name = header.columns.first(where: { $0.kind == .name }),
              (1...2).contains(header.columns.filter({ [.length, .width, .height].contains($0.kind) }).count) else { return false }
        return span.0 > name.maxX
    }

    private static func column(at span: (CGFloat, CGFloat), in header: Header?) -> Column? {
        header?.columns.min { a, b in
            func distance(_ c: Column) -> (CGFloat, CGFloat) {
                (max(0, max(c.minX - span.1, span.0 - c.maxX)), abs((c.minX + c.maxX) / 2 - (span.0 + span.1) / 2))
            }
            return distance(a) < distance(b)
        }
    }

    /// 手書きの「φ585」は「9585」と読まれやすい。直径が高さの2倍を超える大きな数なら、先頭をφとみなす
    private static func withoutMisreadPhi(_ d: Double?, height: Double?) -> Double? {
        guard let d, let height, d >= 1000, d > height * 2, d == d.rounded() else { return d }
        let digits = String(Int(d))
        guard "4689".contains(digits.first!), let rest = Double(digits.dropFirst()), !digits.dropFirst().hasPrefix("0") else { return d }
        return rest
    }

    private static func setSize(_ rec: inout ScanRecord, _ values: [Double?], units: [InputUnit?]) {
        // 単位が混ざっているときは、最後に書かれた単位にそろえる
        let unit = units.compactMap { $0 }.last
        let same = zip(values, units).map { v, u -> Double? in
            guard let v, let u, let unit, u != unit else { return v }
            return unit.display(u.metric(v))
        }
        if let unit { rec.lengthUnit = unit }
        if same.count > 0, let v = same[0] { rec.length = v }
        if same.count > 1, let v = same[1] { rec.width = v }
        if same.count > 2, let v = same[2] { rec.height = v }
    }

    /// guessed には、見出しが欠けていたため数字の並びから決めた長さ・幅・高さの欄が入る
    private func read(_ source: Row, header: Header?, guessed: inout [Column]?) -> ScanRecord {
        var row = source
        var rec = ScanRecord()
        rec.box = row.box
        var totalWeight: Double?
        typealias P = CargoSheetParser

        for m in P.noise.all(row.text) { row.erase(m.range) }
        if let m = P.leadingNumber.first(row.text) { row.erase(m.range) }

        // 行番号と品名の間のけい線が「1」と読まれて「1戸籍システム端末」になったもの。ほかの行の書き始めより左にはみ出している
        var ruled = false
        if let header, let index = P.indexColumn(header), let name = header.columns.first(where: { $0.kind == .name }),
           let i = row.tokens.firstIndex(where: { P.column(of: $0, in: header)?.kind == .name }) {
            let text = (row.text as NSString).substring(with: row.ranges[i])
            let box = row.tokens[i].box
            // 行番号の列から書き始めていれば、行番号ごとつながっている
            let glued = box.minX < index.maxX - 0.15 * box.height
            if let m = glued ? P.gluedNumber.first(text) : name.minX - box.minX > box.height * 0.15 ? P.ruleAsOne.first(text) : nil {
                row.erase(NSRange(location: row.ranges[i].location, length: m.range.length))
                ruled = true
            }
        }

        let hasSizeColumn = header?.columns.contains { [.size, .length, .width, .height, .diameter].contains($0.kind) } ?? false
        // 備考や行先など、ほかの欄の文字を数字の単位として読まない（「750」の右の「個室1」など）
        if let header {
            for (token, range) in zip(row.tokens, row.ranges)
            where token.text.contains(where: \.isLetter) && P.column(of: token, in: header)?.kind == .other
                && !((header.inferred || !hasSizeColumn) && (P.writtenSize.hits((row.text as NSString).substring(with: range)) || P.sizePart.hits((row.text as NSString).substring(with: range)))) { row.erase(range) }
        }
        // 寸法の欄が分かれている表では、名前の中の「H180cm」「4人用」を寸法や個数として読まない
        var label: String?
        let sizeInName = (header?.inferred == true || header?.sizeGuessed == true) && zip(row.tokens, row.ranges).contains { token, range in
            guard P.column(of: token, in: header!)?.kind == .name else { return false }
            let text = (row.text as NSString).substring(with: range)
            return P.size3.hits(text) || Rx("\\(\\s*[LWDH]?\\d+(?:\\.\\d+)?\\s*×").hits(text)
        }
        if !sizeInName, let header, header.columns.contains(where: { $0.kind == .name }),
           header.columns.contains(where: { [.size, .length, .width, .height, .diameter].contains($0.kind) }) {
            label = name(from: row, header: header)
            for (token, range) in zip(row.tokens, row.ranges)
            where P.column(of: token, in: header)?.kind == .name { row.erase(range) }
        }

        // 寸法
        if let m = P.round.first(row.text) {
            rec.cylinder = true
            let front = m.number(1, in: row.text) != nil
            let d = front ? m.number(1, in: row.text) : m.number(3, in: row.text)
            P.setSize(&rec, [d, nil, m.number(5, in: row.text)],
                      units: [P.inputUnit(m.text(front ? 2 : 4, in: row.text)), nil, P.inputUnit(m.text(6, in: row.text))])
            row.erase(m.range)
        } else if let m = P.size3.first(row.text),
                  !P.takesQuantity(m, row, header) {
            let letters = (0..<3).map { (m.text($0 * 4 + 1, in: row.text) ?? m.text($0 * 4 + 4, in: row.text))?.uppercased() }
            var values = (0..<3).map { m.number($0 * 4 + 2, in: row.text) }
            // 「W90×D45×H180」の W が 7 と読まれて「790×D45×H180」になったもの
            if letters[0] == nil, letters[1] == "D", letters[2] == "H", let a = values[0], let b = values[1], let c = values[2],
               a > 3 * max(b, c), let digits = m.text(2, in: row.text), digits.hasPrefix("7"), !digits.dropFirst().hasPrefix("0"),
               let rest = Double(digits.dropFirst()) {
                values[0] = rest
                rec.check.insert(.size)
            }
            let units = (0..<3).map { P.inputUnit(m.text($0 * 4 + 3, in: row.text)) }
            // 高さだけは順番が大事（長さと幅は入れ替わっても同じ荷物）
            var up = letters.firstIndex(of: "H") ?? 2
            if letters.allSatisfy({ $0 == nil }), let c = P.column(at: row.span(m.range), in: header), c.kind == .size { up = c.heightIndex }
            let flat = (0..<3).filter { $0 != up }
            P.setSize(&rec, [values[flat[0]], values[flat[1]], values[up]], units: [units[flat[0]], units[flat[1]], units[up]])
            row.erase(m.range)
        } else if let m = P.lostRound.first(row.text)
                    ?? (P.labelLength.hits(row.text) || P.labelWidth.hits(row.text) ? nil : P.lostRoundLoose.first(row.text)) {
            rec.cylinder = true
            rec.check.insert(.size)
            let height = m.number(3, in: row.text)
            P.setSize(&rec, [P.withoutMisreadPhi(m.number(1, in: row.text), height: height), nil, height],
                      units: [P.inputUnit(m.text(2, in: row.text)), nil, P.inputUnit(m.text(4, in: row.text))])
            row.erase(m.range)
        } else {
            // 「幅400 奥行300」も紙の並び順にそろえる（消す前に位置と書き方を見ておく）
            let lengthAt = P.labelLength.first(row.text), widthAt = P.labelWidth.first(row.text)
            let swap = lengthAt.map { l in
                widthAt.map { $0.range.location < l.range.location } ?? false
                    && !P.lengthWord.hits((row.text as NSString).substring(with: l.range))
            } ?? false
            for (rx, slot) in [(P.labelLength, 0), (P.labelWidth, 1), (P.labelHeight, 2)] {
                guard let m = rx.first(row.text), let v = m.number(1, in: row.text) else { continue }
                var values: [Double?] = [nil, nil, nil], units: [InputUnit?] = [nil, nil, nil]
                values[slot] = v
                units[slot] = P.inputUnit(m.text(2, in: row.text))
                // 先に読んだ寸法と単位が違えば、後の単位にそろえる
                if let old = rec.lengthUnit, let new = units[slot], old != new {
                    rec.length = rec.length.map { new.display(old.metric($0)) }
                    rec.width = rec.width.map { new.display(old.metric($0)) }
                }
                P.setSize(&rec, values, units: units)
                row.erase(m.range)
            }
            if swap { (rec.length, rec.width) = (rec.width, rec.length) }
            // 「W180×H90」のように奥行がないときも、W は3つそろったときと同じ「長さ」に入れる
            if lengthAt == nil, widthAt != nil, rec.height != nil { (rec.length, rec.width) = (rec.width, nil) }
            if !rec.hasSize, let m = P.size2.first(row.text) {
                var a = m.number(2, in: row.text)
                let b = m.number(6, in: row.text)
                let ua = P.inputUnit(m.text(3, in: row.text)), ub = P.inputUnit(m.text(7, in: row.text))
                if P.roundWords.hits(row.text) {
                    rec.cylinder = true
                    rec.check.insert(.size)
                    a = P.withoutMisreadPhi(a, height: b)
                    P.setSize(&rec, [a, nil, b], units: [ua, nil, ub])
                } else {
                    P.setSize(&rec, [a, b, nil], units: [ua, ub, nil])
                }
                row.erase(m.range)
            }
        }

        // 重さ
        if let m = P.labelTotalWeight.first(row.text) {
            totalWeight = m.number(1, in: row.text)
            rec.weightUnit = P.inputUnit(m.text(2, in: row.text))
            row.erase(m.range)
        }
        var weights: [(Double, InputUnit?)] = []
        while let m = P.labelWeight.first(row.text) ?? P.unitWeight.all(row.text).first(where: { row.close($0.range) }) {
            let kind = P.column(at: row.span(m.range), in: header)?.kind
            if let v = m.number(1, in: row.text) {
                let unit = P.inputUnit(m.text(2, in: row.text))
                if kind == .totalWeight {
                    totalWeight = v
                    rec.weightUnit = rec.weightUnit ?? unit
                } else if kind != .other {
                    weights.append((v, unit))
                }
            }
            row.erase(m.range)
        }

        // 個数
        while let m = P.labelQuantity.first(row.text) ?? P.unitQuantity.all(row.text).first(where: { row.close($0.range) })
                ?? P.timesQuantity.first(row.text) {
            let kind = P.column(at: row.span(m.range(at: 1)), in: header)?.kind
            // 個数の欄がある表では、備考の「4本脚」などを個数にしない
            let elsewhere = header?.laned == true && kind != .quantity && header!.columns.contains { $0.kind == .quantity }
            if kind != .other, !elsewhere {
                if rec.quantity == nil {
                    rec.quantity = m.number(1, in: row.text)
                } else {
                    rec.check.insert(.quantity)
                }
            }
            row.erase(m.range)
        }
        if let first = weights.first {
            // 1個の重さと合計が並んでいれば、1個の重さを使う
            var use = first
            if weights.count > 1 {
                let other = weights[1]
                let a = (first.1 ?? .kg).metric(first.0), b = (other.1 ?? .kg).metric(other.0)
                if let q = rec.quantity, q > 1, abs(b * q - a) < 0.01 * a { use = other }
                else if !(rec.quantity.map { abs(a * $0 - b) < 0.01 * b } ?? false) { rec.check.insert(.weight) }
            }
            rec.weight = use.0
            rec.weightUnit = use.1
        }

        if header?.tally == true, rec.quantity == nil, let count = P.tally(row, header: header) {
            rec.quantity = count.value
            rec.check.insert(.quantity)
            row.erase(count.range)
        }

        if let m = P.leadingIndex.first(row.text), rec.hasNumbers || header != nil {
            // 表では、個数などの欄にある数字を行番号と間違えない
            let digits = (row.text as NSString).rangeOfCharacter(from: .decimalDigits, options: [], range: m.range)
            let kind = P.column(at: row.span(digits), in: header)?.kind
            if kind == nil || kind == .other || kind == .name { row.erase(m.range) }
        }

        // 単位も見出し語もない数字
        let rest = P.bare.all(row.text)
        if let header {
            placeByColumn(rest, header: header, row: &row, rec: &rec, totalWeight: &totalWeight, guessed: &guessed)
        } else {
            placeByOrder(rest, row: &row, rec: &rec)
        }
        if rec.weight == nil, let t = totalWeight {
            if let q = rec.quantity, q > 0 { rec.weight = t / q } else { rec.weight = t }
            rec.check.insert(.weight)
        }
        if rec.hasSize, rec.lengthUnit == nil { rec.lengthUnit = header?.lengthUnit }
        if rec.weight != nil, rec.weightUnit == nil { rec.weightUnit = header?.weightUnit }

        rec.name = label ?? name(from: row, header: header)
        if ruled { rec.check.insert(.name) }
        // No.の欄がある表では、名前の前に離れて付いた数字は行番号
        if let header, let c = header.columns.first(where: { $0.kind == .name }),
           header.columns.contains(where: { $0.kind == .other && $0.maxX < c.minX }), let m = P.leadingIndex.first(rec.name) {
            rec.name = (rec.name as NSString).substring(from: m.range.length)
        }
        // 「26インチ」だけなら画面の大きさなので、寸法にしない
        if header != nil, rec.lengthUnit == .inch, [rec.length, rec.width, rec.height].compactMap({ $0 }).count == 1 {
            (rec.length, rec.width, rec.height, rec.lengthUnit) = (nil, nil, nil, nil)
        }
        if header != nil, rec.hasSize, !rec.sized { rec.check.insert(.size) }
        for t in row.tokens where t.reread {
            guard let header else { rec.check.insert(t.text.contains(where: \.isLetter) ? .name : .size); continue }
            switch P.column(of: t, in: header)?.kind {
            case .other: break
            case .name: rec.check.insert(.name)
            case .quantity: rec.check.insert(.quantity)
            case .weight, .totalWeight: rec.check.insert(.weight)
            default: rec.check.insert(.size)
            }
        }
        return rec
    }

    private static let tallyText = Rx("^([正王玉E]*)([一ー二丅TㄒF下止]?)$")

    /// 個数の欄に「正」の字で書かれた数。書きかけは画数で数える
    private static func tally(_ row: Row, header: Header?) -> (value: Double, range: NSRange)? {
        let ns = row.text as NSString
        let marks = zip(row.tokens, row.ranges).filter { token, _ in
            column(at: (token.box.minX, token.box.maxX), in: header)?.kind == .quantity
        }.map(\.1)
        guard let first = marks.first, let last = marks.last else { return nil }
        let text = marks.map { ns.substring(with: $0) }.joined().replacingOccurrences(of: " ", with: "")
        guard !text.isEmpty, let m = tallyText.first(text) else { return nil }
        let rest: Double
        switch m.text(2, in: text) ?? "" {
        case "一", "ー": rest = 1
        case "二", "丅", "T", "ㄒ": rest = 2
        case "下", "F": rest = 3
        case "止": rest = 4
        default: rest = 0
        }
        return (Double(m.range(at: 1).length) * 5 + rest, NSUnionRange(first, last))
    }

    /// 表の行番号が名前にくっついて読まれたとき（「5ロッカー」「6書庫」）、続き番号になっていれば外す
    private static func removeRowNumbers(_ records: inout [ScanRecord]) {
        let pattern = Rx("^(\\d{1,2})(?!段(?!ボ)|人(?!形)|連|階(?!段))(?:[\\s/.、]*(?=[\\p{L}(])|[\\s/.、]+(?=\\d))")
        let numbers = records.map { r in pattern.first(r.name).flatMap { $0.number(1, in: r.name) }.map { Int($0) } }
        // 行番号の左が切れていても、下1けたは続いている
        func follows(_ a: Int, _ b: Int, by rows: Int) -> Bool { ((b - a) % 10 + 10) % 10 == rows % 10 }
        let found = numbers.enumerated().compactMap { i, n in n.map { (i, $0) } }
        let chained = zip(found, found.dropFirst()).filter { follows($0.1, $1.1, by: $1.0 - $0.0) }
        // 番号の後ろが空いていれば、2行続いているだけでも行番号とみなす
        let spaced = !found.isEmpty && found.allSatisfy { records[$0.0].name.range(of: "^\\d{1,2}[\\s/.、]", options: .regularExpression) != nil }
        guard chained.count >= (spaced ? 1 : 2), chained.count * 2 >= found.count - 1 else { return }
        let rows = Set(chained.flatMap { [$0.0.0, $0.1.0] })
        for i in rows {
            guard let m = pattern.first(records[i].name) else { continue }
            records[i].name = (records[i].name as NSString).substring(from: m.range.length)
        }
    }

    /// 見出しのない一覧で、左端に 3、4、5…と続く数字がある行。個数や重さと間違えないよう、先に行番号と分かるようにする
    private static func numbered(_ rows: [Row]) -> Set<Int> {
        let found = rows.enumerated().compactMap { i, row -> (row: Int, number: Int)? in
            guard row.tokens.count >= 2, let first = row.ranges.first, row.text.contains(where: \.isLetter) else { return nil }
            let text = (row.text as NSString).substring(with: first)
            return Rx("^\\d{1,3}$").hits(text) ? Int(text).map { (i, $0) } : nil
        }
        let chained = zip(found, found.dropFirst()).filter { $1.number - $0.number == $1.row - $0.row }
        guard chained.count >= 3, chained.count * 2 >= found.count - 1 else { return [] }
        return Set(chained.flatMap { [$0.0.row, $0.1.row] })
    }

    /// 表：見出しの位置に合わせて数字を割り当てる
    private func placeByColumn(_ rest: [NSTextCheckingResult], header: Header, row: inout Row,
                               rec: inout ScanRecord, totalWeight: inout Double?, guessed: inout [Column]?) {
        typealias P = CargoSheetParser
        struct Item { var value: Double; var unit: InputUnit?; var range: NSRange; var span: (CGFloat, CGFloat); var column: Column }
        var items = rest.compactMap { m -> Item? in
            // 位置は数字だけで決める（後ろの空白には、先に消した隣の欄の文字の場所が含まれる）
            let span = row.span(m.range(at: 1))
            guard var v = m.number(1, in: row.text), let c = P.column(at: span, in: header) else { return nil }
            // 「1,200」の区切りが「1.200」と読まれたもの
            if header.laned, [.length, .width, .height, .size, .diameter].contains(c.kind), m.text(2, in: row.text) == nil, header.lengthUnit != .m,
               Rx("^\\d{1,2}\\.\\d{3}$").hits(m.text(1, in: row.text) ?? "") { v = (v * 1000).rounded() }
            return Item(value: v, unit: P.inputUnit(m.text(2, in: row.text)), range: m.range, span: span, column: c)
        }
        // 同じ欄に重なったときは、数字の数と欄の数が合えば左から順に当てる
        let columns = header.columns.filter { $0.kind != .name }.sorted { $0.minX < $1.minX }
        items.removeAll { $0.column.kind == .name && !P.strays($0.span, in: header) }
        // No.の欄の真下にある数字は行番号
        if let name = header.columns.first(where: { $0.kind == .name }) {
            items.removeAll { $0.column.kind == .other && $0.column.maxX < name.minX && $0.span.0 < $0.column.maxX && $0.span.1 > $0.column.minX }
        }
        let doubled = Dictionary(grouping: items.filter { $0.column.kind != .size }, by: { $0.column.minX })
            .values.contains { $0.count > 1 }
        // 見出しの「幅」「奥」などを読み落としていれば、数字の並びから補う
        let spans = items.map(\.span)
        if let filled = P.columnsWithMissingSides(columns, middles: spans.map { ($0.0 + $0.1) / 2 }) {
            for i in items.indices { items[i].column = filled[i] }
            guessed = items.filter { [.length, .width, .height].contains($0.column.kind) }.map {
                var c = $0.column
                (c.minX, c.maxX) = $0.span
                return c
            }
            rec.check.formUnion(doubled ? [.size, .weight, .quantity] : [.size])
        } else if doubled {
            if items.count == columns.count, !columns.contains(where: { $0.kind == .size }) {
                for i in items.indices { items[i].column = columns[i] }
            }
            rec.check.formUnion([.size, .weight, .quantity])
        }
        // 右ぞろえの列で、数字のすぐ右の枠線が「1」と読まれて「2」が「21」になったもの。
        // 本物の「21」なら2文字分左から始まるが、枠線なら1文字分しか左にない
        for (i, item) in items.enumerated() where header.digit > 0 && item.column.exact && item.column.numbers && item.column.kind != .other {
            guard item.value >= 11, item.value == item.value.rounded(), Int(item.value) % 10 == 1 else { continue }
            let count = CGFloat(String(Int(item.value)).count)
            guard item.column.maxX - item.span.0 < (count - 0.75) * header.digit else { continue }
            items[i].value = (item.value / 10).rounded(.down)
            rec.check.formUnion(item.column.kind == .quantity ? [.quantity] : item.column.kind == .weight ? [.weight] : [.size])
        }
        var inSize: [Item] = []
        for (i, item) in items.enumerated() where header.laned && item.value >= 100 && item.value == item.value.rounded() {
            // 右のけい線が「1」と読まれて「50」が「501」になったもの。ほかの行が5や10の倍数ばかりなら読み違い
            guard item.column.even, Int(item.value) % 10 == 1, item.column.kind != .quantity, item.column.kind != .other else { continue }
            items[i].value = (item.value / 10).rounded(.down)
            rec.check.formUnion(item.column.kind == .weight ? [.weight] : [.size])
        }
        for item in items {
            switch item.column.kind {
            case .name: continue
            case .other: break
            case .size: inSize.append(item)
            case .length where rec.length == nil: P.setSize(&rec, [item.value], units: [item.unit])
            case .width where rec.width == nil: P.setSize(&rec, [nil, item.value], units: [nil, item.unit])
            case .height where rec.height == nil: P.setSize(&rec, [nil, nil, item.value], units: [nil, nil, item.unit])
            case .diameter where rec.length == nil:
                rec.cylinder = true
                P.setSize(&rec, [item.value], units: [item.unit])
            case .weight where rec.weight == nil: rec.weight = item.value
            case .totalWeight where totalWeight == nil: totalWeight = item.value
            case .quantity where rec.quantity == nil: rec.quantity = item.value
            default: continue
            }
            row.erase(item.range)
        }
        if !rec.hasSize, !inSize.isEmpty {
            P.setSize(&rec, inSize.prefix(3).map { Optional($0.value) }, units: inSize.prefix(3).map(\.unit))
            rec.check.insert(.size)
        }
    }

    /// 長さ・幅・高さの見出しのうち1つか2つが欠けているとき、並んだ3つの数字を寸法とみなして欄を決める。
    /// どの3つかは、読めている見出しとの近さで選ぶ
    private static func columnsWithMissingSides(_ columns: [Column], middles: [CGFloat]) -> [Column]? {
        let sides: [Kind] = [.length, .width, .height]
        let known = columns.filter { sides.contains($0.kind) }
        guard (1...2).contains(known.count), middles.count >= 3, middles == middles.sorted(),
              !columns.contains(where: { $0.kind == .size || $0.kind == .diameter }) else { return nil }
        let others = columns.filter { !sides.contains($0.kind) }
        func gap(_ x: CGFloat, _ c: Column) -> CGFloat { abs((c.minX + c.maxX) / 2 - x) }
        var best: (cost: CGFloat, columns: [Column])?
        for start in 0...(middles.count - 3) {
            // 寸法以外の数字は、それぞれ別の欄に入るはず
            var cost: CGFloat = 0
            var out: [Column] = []
            var used: Set<CGFloat> = []
            for (i, x) in middles.enumerated() {
                if (start..<start + 3).contains(i) { out.append(known[0]); continue }
                guard let c = others.min(by: { gap(x, $0) < gap(x, $1) }), used.insert(c.minX).inserted else { cost = .infinity; break }
                cost += gap(x, c)
                out.append(c)
            }
            guard cost.isFinite else { continue }
            let places = known.count == 1 ? [[0], [1], [2]] : [[0, 1], [0, 2], [1, 2]]
            for place in places {
                let total = cost + zip(place, known).reduce(0) { $0 + gap(middles[start + $1.0], $1.1) }
                guard total < best?.cost ?? .infinity else { continue }
                var rest = sides.filter { k in !known.contains { $0.kind == k } }
                var filled = out
                for n in 0..<3 {
                    if let k = place.firstIndex(of: n) { filled[start + n] = known[k] }
                    else { filled[start + n] = Column(kind: rest.removeFirst(), minX: middles[start + n], maxX: middles[start + n]) }
                }
                // 「長さ」と書かれていなければ、紙の並び順に長さ・幅・高さとする
                if !known.contains(where: \.saysLength), !known.contains(where: { $0.kind == .height }) || filled[start + 2].kind == .height {
                    for (n, k) in sides.enumerated() { filled[start + n].kind = k }
                }
                best = (total, filled)
            }
        }
        return best?.columns
    }

    /// 見出しも単位もないとき：寸法3つ、個数、重さの順とみなす
    private func placeByOrder(_ rest: [NSTextCheckingResult], row: inout Row, rec: inout ScanRecord) {
        typealias P = CargoSheetParser
        var left = rest
        func value(_ m: NSTextCheckingResult) -> Double { m.number(1, in: row.text) ?? 0 }
        if !rec.hasSize {
            let withUnit = left.filter { m in m.text(2, in: row.text) != nil }
            let round = P.roundWords.hits(row.text)
            let need = round ? 2 : 3
            let use = withUnit.count >= 2 ? Array(withUnit.prefix(3)) : left.count >= need ? Array(left.prefix(need)) : []
            if !use.isEmpty {
                let values = use.map { Optional(value($0)) }, units = use.map { P.inputUnit($0.text(2, in: row.text)) }
                if use.count == 2, round {
                    rec.cylinder = true
                    P.setSize(&rec, [values[0], nil, values[1]], units: [units[0], nil, units[1]])
                } else {
                    P.setSize(&rec, values, units: units)
                }
                rec.check.insert(.size)
                let used = use.map(\.range)
                left.removeAll { used.contains($0.range) }
                used.forEach { row.erase($0) }
            }
        }
        guard rec.hasSize else { return }
        left = left.filter { $0.text(2, in: row.text) == nil }
        func whole(_ v: Double) -> Bool { v == v.rounded() && v >= 1 }
        var values = left.map(value)
        if rec.quantity == nil, rec.weight == nil, values.count >= 2 {
            let swap = !whole(values[0]) && whole(values[1])
            rec.quantity = swap ? values[1] : values[0]
            rec.weight = swap ? values[0] : values[1]
            rec.check.formUnion([.quantity, .weight])
            values.removeFirst(2)
            left.prefix(2).forEach { row.erase($0.range) }
        } else if let v = values.first, rec.quantity == nil || rec.weight == nil {
            if rec.quantity == nil, whole(v) {
                rec.quantity = v
                rec.check.insert(.quantity)
                row.erase(left[0].range)
            } else if rec.weight == nil {
                rec.weight = v
                rec.check.insert(.weight)
                row.erase(left[0].range)
            }
        }
    }

    private func name(from row: Row, header: Header?) -> String {
        typealias P = CargoSheetParser
        var text = row.text
        if let header, header.columns.contains(where: { $0.kind == .name }) {
            // 備考など、ほかの欄の文字を名前に混ぜない
            let ns = text as NSString
            text = zip(row.tokens, row.ranges).filter { t, _ in
                P.column(of: t, in: header)?.kind == .name
            }.map { ns.substring(with: $0.1) }.joined(separator: " ")
        }
        for m in P.leftoverLabels.all(text).reversed() {
            text = (text as NSString).replacingCharacters(in: m.range, with: " ")
        }
        text = text.replacingOccurrences(of: "[(\\[]\\s*[)\\]]|[@¥]", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "(?<=\\s|^)[×x*、,/:;=.・･·•\\-~|_]+(?=\\s|$)", with: " ", options: .regularExpression)
        // けい線が「かっこ」に読まれたもの
        text = text.replacingOccurrences(of: "(?<=\\s|^)[「【](?=[^」】]*$)", with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        // 「テーブルX2」は「テーブル×2」
        text = text.replacingOccurrences(of: "(?<=[\\p{Han}\\p{Hiragana}\\p{Katakana}ー)])(\\s*)[xX✕✖×](\\s*)(?=\\d+\\s*$)", with: "$1×$2", options: .regularExpression)
        return text.trimmingCharacters(in: CharacterSet(charactersIn: " 、,・:;/=-~|_"))
    }

    // MARK: 見出し

    private func header(from row: Row) -> Header? {
        typealias P = CargoSheetParser
        // 「奥(D)」が「奥(0)」と読まれることがあるので、かっこの中の1文字は数えない
        let plain = row.text.replacingOccurrences(of: "m3|\\(\\d\\)|(?:令和|平成|昭和|[RH])?\\s*\\d{1,4}\\s*年度?", with: "", options: .regularExpression)
        let words = row.ranges.map { (row.text as NSString).substring(with: $0) }
        // 「W・D・H」の D が「0」と読まれることもある。数字の混ざった見出しが1つだけなら、ほかの見出しがそろっているときに限って認める
        let misread = Rx("\\d").hits(plain)
        if misread { guard words.filter({ Rx("\\d").hits($0) }).count == 1, !words.contains(where: { Rx("^[\\d.,]+$").hits($0) }) else { return nil } }
        var h = Header()
        func kind(_ s: String) -> Kind? { P.kinds.first { $0.1.hits(s) }?.0 }
        func addUnit(_ s: String, to k: Kind) {
            guard let m = P.headerUnit.first(s), let u = P.inputUnit(m.text(1, in: s)) else { return }
            switch k {
            case .size, .length, .width, .height, .diameter: if [.mm, .cm, .m, .inch, .ft].contains(u) { h.lengthUnit = u }
            case .weight, .totalWeight: if [.kg, .t, .g, .lb, .oz].contains(u) { h.weightUnit = u }
            default: break
            }
        }
        var i = 0
        while i < words.count {
            let box = row.tokens[i].box
            if let last = h.columns.last, P.unitOnly.hits(words[i]) {
                addUnit(words[i], to: last.kind)
            } else if let k = kind(words[i]) {
                var c = Column(kind: k, minX: box.minX, maxX: box.maxX)
                c.saysLength = k == .length && P.lengthWord.hits(words[i])
                c.weakName = k == .name && !P.strongName.hits(words[i])
                c.index = k == .other && Rx("^no\\.?$|番号|連番|項番").hits(words[i])
                if k == .size, let up = Rx("H|高").first(words[i])?.range.location {
                    let others = Rx("[LWD]|縦|長|幅|横|奥").all(words[i]).filter { $0.range.location < up }.count
                    c.heightIndex = min(others, 2)
                }
                h.columns.append(c)
                addUnit(words[i], to: k)
            } else if i + 2 < words.count, words[i...(i + 2)].allSatisfy({ $0.count == 1 }), let k = kind(words[i...(i + 2)].joined()) {
                h.columns.append(Column(kind: k, minX: box.minX, maxX: row.tokens[i + 2].box.maxX))
                i += 2
            } else if i + 1 < words.count, kind(words[i + 1]) ?? .other == .other, let k = kind(words[i] + words[i + 1]) {
                // 「重 量」のように離れて書かれた見出し
                var c = Column(kind: k, minX: box.minX, maxX: row.tokens[i + 1].box.maxX)
                c.saysLength = k == .length && P.lengthWord.hits(words[i] + words[i + 1])
                h.columns.append(c)
                addUnit(words[i + 1], to: k)
                i += 1
            }
            i += 1
        }
        if h.columns.contains(where: { $0.kind == .name && !$0.weakName }) {
            for i in h.columns.indices where h.columns[i].weakName { h.columns[i].kind = .other }
        }
        if misread, !(h.columns.contains { $0.kind == .name } && h.columns.contains { $0.kind == .quantity } && h.columns.count >= 3) { return nil }
        return h.columns.isEmpty ? nil : h
    }

    private static func merge(_ upper: Header, _ lower: Header) -> Header {
        var out = upper
        // 「寸法」の下に「長さ・幅・高さ」が分かれている表
        if lower.columns.contains(where: { [.length, .width, .height, .diameter].contains($0.kind) }) {
            out.columns.removeAll { $0.kind == .size }
        }
        if lower.columns.contains(where: { $0.kind == .name && !$0.weakName }) {
            for i in out.columns.indices where out.columns[i].weakName { out.columns[i].kind = .other }
        }
        for c in lower.columns where !out.columns.contains(where: { $0.kind == c.kind }) { out.columns.append(c) }
        out.lengthUnit = lower.lengthUnit ?? upper.lengthUnit
        out.weightUnit = lower.weightUnit ?? upper.weightUnit
        return out
    }

    /// 見出しの「品名」だけを読めなかったとき、No.と最初の数字の欄の間に並んだ文字を品名の欄とみなす
    private static func named(_ header: Header, below y: CGFloat, in lines: [ScanLine]) -> Header {
        guard !header.columns.contains(where: { $0.kind == .name }),
              let right = header.columns.filter({ $0.kind != .other }).map(\.minX).min() else { return header }
        let left = header.columns.filter { $0.kind == .other && $0.maxX < right }.map(\.maxX).max() ?? -.infinity
        let words = lines.flatMap(\.tokens).filter {
            $0.box.midY > y && $0.box.midX > left && $0.box.midX < right && $0.box.minX < right
                && $0.text.contains(where: \.isLetter) && !sectionTitle.hits($0.text)
        }
        guard words.count >= 2 else { return header }
        var h = header
        h.columns.append(Column(kind: .name, minX: max(left, words.map(\.box.minX).min()!), maxX: min(right - 1, words.map(\.box.maxX).max()!)))
        return h
    }

    // MARK: 欄の並び

    /// 表の中で縦に並んだ文字の列。写真のゆがみで少しずつ横へずれていくので、上から順にたどって集める
    private struct Lane {
        var number: Bool
        var cells: [(box: CGRect, text: String)]
        /// 中央ぞろえなどで書き始めがそろっていない列
        var ragged = false
        /// 「3」「3」「3」…と、1ではない同じ数字ばかりが並ぶ列。個数ではなく、移設先の階などのことが多い
        var floors: Bool {
            guard number, cells.count >= 5 else { return false }
            let counts = Dictionary(grouping: cells, by: \.text).mapValues(\.count)
            guard let most = counts.max(by: { $0.value < $1.value }) else { return false }
            return most.key != "1" && most.value * 5 >= cells.count * 4
        }

        /// 品名らしさ。中身の種類の多さと、言葉の長さ（数字や英字は少なめに数える）から決める
        var variety: Double {
            let texts = cells.map(\.text)
            let lengths = texts.map { t in
                Double(Rx("[\\p{Han}\\p{Hiragana}\\p{Katakana}ー]").all(t).count) + 0.3 * Double(Rx("[a-z]").all(t).count)
            }.sorted()
            return Double(Set(texts).count) * min(lengths[lengths.count / 2], 8)
        }

        /// その高さでの左右の端
        func span(at y: CGFloat) -> (CGFloat, CGFloat) {
            if ragged {
                let lefts = cells.map(\.box.minX).sorted(), rights = cells.map(\.box.maxX).sorted()
                return (lefts[lefts.count / 10], rights[rights.count * 9 / 10])
            }
            func value(_ x: (CGRect) -> CGFloat) -> CGFloat {
                var points = cells.map { (y: $0.box.midY, x: x($0.box)) }
                let middle = points.map(\.x).sorted()[points.count / 2]
                guard points.count >= 5 else { return middle }
                var out = middle
                for _ in 0..<2 {
                    let n = CGFloat(points.count)
                    let my = points.reduce(0) { $0 + $1.y } / n, mx = points.reduce(0) { $0 + $1.x } / n
                    let d = points.reduce(0) { $0 + ($1.y - my) * ($1.y - my) }
                    let slope = d > 0 ? points.reduce(0) { $0 + ($1.y - my) * ($1.x - mx) } / d : 0
                    out = mx + slope * (y - my)
                    let near = points.filter { abs($0.x - mx - slope * ($0.y - my)) < cells[0].box.height }
                    if near.count < 5 || near.count == points.count { break }
                    points = near
                }
                return out
            }
            let left = value(\.minX)
            return number ? (left, max(value(\.maxX), left + 1)) : (left, left + cells.map(\.box.width).sorted()[cells.count / 2])
        }
        func share(_ rx: Rx) -> Double { Double(cells.filter { rx.hits($0.text) }.count) / Double(cells.count) }
    }

    /// 見出しと文字の列を組み合わせたもの
    private struct Grid {
        var base: Header
        var columns: [(column: Column, lane: Lane?)]
        /// 数字1文字の幅。枠線の混ざりにくい、3桁以上の数字から求める
        let digit: CGFloat

        init(base: Header, columns: [(column: Column, lane: Lane?)]) {
            self.base = base
            self.columns = columns
            let widths = columns.compactMap(\.lane).filter(\.number).flatMap(\.cells)
                .filter { $0.text.count >= 3 && $0.text.allSatisfy(\.isNumber) }
                .map { $0.box.width / CGFloat($0.text.count) }.sorted()
            digit = widths.count >= 4 ? widths[widths.count / 2] : 0
        }

        /// その高さの行で使う見出し
        func header(at y: CGFloat) -> Header {
            var h = base
            h.laned = true
            h.digit = digit
            h.columns = columns.map { c, lane in
                var c = c
                if let lane {
                    (c.minX, c.maxX) = lane.span(at: y)
                    c.exact = true
                    c.numbers = lane.number
                }
                return c
            }
            // 個数の数字がほとんど読めず、見出しの場所しか分からないとき。右ぞろえの数字は見出しから離れているので、隣の欄までを個数の欄とする
            if let i = h.columns.firstIndex(where: { $0.kind == .quantity && !$0.exact }) {
                let middle = (h.columns[i].minX + h.columns[i].maxX) / 2
                let others = h.columns.indices.filter { $0 != i && h.columns[$0].exact }.map { h.columns[$0] }
                if let left = others.filter({ ($0.minX + $0.maxX) / 2 < middle }).map(\.maxX).max(), left < h.columns[i].minX { h.columns[i].minX = left + 1 }
                if let right = others.filter({ ($0.minX + $0.maxX) / 2 > middle }).map(\.minX).min(), right > h.columns[i].maxX { h.columns[i].maxX = right - 1 }
            }
            return h
        }
    }

    /// 「1部長室」のように、隣の欄の数字がくっついて読まれた文字を分ける。同じ言葉が何行にも出てくるときだけ
    private static func separated(_ rows: [[ScanToken]]) -> [[ScanToken]] {
        var counts: [String: Int] = [:]
        var alone: Set<String> = []
        let unit = Rx("^(?:" + lengthUnit + "|" + weightUnit + "|" + quantityUnit + ")$")
        for t in rows.flatMap({ $0 }) {
            let whole = clean(t.text), s = String(whole.drop { $0.isNumber })
            guard s.count >= 2, s.allSatisfy(\.isLetter), !unit.hits(s) else { continue }
            counts[s, default: 0] += 1
            if s == whole { alone.insert(s) }
        }
        // 「2階事務室」の「階事務室」のように、数字なしでは一度も出てこない言葉は分けない
        let words = counts.filter { $0.value >= 3 && alone.contains($0.key) }.keys.sorted { $0.count > $1.count }
        guard !words.isEmpty else { return rows }
        let starts = rows.flatMap { $0 }.map(\.box.minX)
        /// 「企画第一課執務いす」のように、隣の欄の文字とくっついて読まれたもの。分かれ目に、ほかの行の書き始めがそろっていれば分ける
        func divided(_ t: ScanToken) -> [ScanToken] {
            let s = clean(t.text)
            let front = String(s.prefix { $0.isNumber })
            let body = String(s.dropFirst(front.count))
            guard front.count <= 3, let word = words.first(where: { body.hasPrefix($0) && body.count >= $0.count + 2 }) else { return [t] }
            let total = CGFloat(front.count + (s.count - front.count) * 2)
            let cut = t.box.minX + t.box.width * CGFloat(front.count + word.count * 2) / total
            guard starts.filter({ abs($0 - cut) < t.box.height * 1.2 }).count >= 3 else { return [t] }
            var a = t, b = t
            a.text = front + word
            a.box.size.width = cut - t.box.minX
            b.text = String(body.dropFirst(word.count))
            b.box = CGRect(x: cut, y: t.box.minY, width: t.box.maxX - cut, height: t.box.height)
            return [a, b]
        }
        return rows.map { row in
            row.flatMap(divided).enumerated().flatMap { i, t -> [ScanToken] in
                let s = clean(t.text)
                guard i > 0, counts[s] == nil || counts[s]! < 3, let word = words.first(where: { s.hasSuffix($0) }) else { return [t] }
                let front = String(s.dropLast(word.count))
                let digits = front.trimmingCharacters(in: CharacterSet(charactersIn: ".-・ "))
                var number: String?
                if Rx("^\\d{1,4}$").hits(digits) { number = digits }
                else if ["L", "I", "l", "|"].contains(digits) { number = "1" }
                else if digits.contains(where: \.isLetter) || digits.contains(where: \.isNumber) { return [t] }
                // 漢字は数字の約2倍の幅
                let cut = t.box.width * CGFloat(front.count) / CGFloat(front.count + word.count * 2)
                var a = t, b = t
                b.text = word
                b.box = CGRect(x: t.box.minX + cut, y: t.box.minY, width: t.box.width - cut, height: t.box.height)
                guard let number else { return [b] }
                a.text = number
                a.box = CGRect(x: t.box.minX, y: t.box.minY, width: cut, height: t.box.height)
                if number != digits { a.reread = true }
                return [a, b]
            }
        }
    }

    /// 「17本棚」「1250館内保管」のように、右ぞろえの数字の列と、その右の文字の列がつながって読まれたものを分ける。
    /// 分かれ目に、ほかの行の数字の終わりと文字の書き始めがそろっているときだけ
    private static func parted(_ rows: [[ScanToken]]) -> [[ScanToken]] {
        let all = rows.flatMap { $0 }
        guard all.count >= 12 else { return rows }
        let height = all.map(\.box.height).sorted()[all.count / 2]
        let starts = all.filter { ($0.text.first?.isLetter ?? false) || "(（".contains($0.text.first ?? " ") }.map(\.box)
        let ends = all.filter { Rx("^\\d{1,4}$").hits(clean($0.text)) }.map(\.box)
        func split(_ t: ScanToken) -> [ScanToken] {
            let chars = Array(t.text)
            guard chars.count >= 2, t.box.width > height * 0.9, chars.contains(where: \.isLetter) else { return [t] }
            var best: (count: Int, x: CGFloat)?
            // 斜めの写真では列が少しずつ横へずれるので、近くの行から見ていく
            for reach in [8, 25] as [CGFloat] where best == nil {
                func near(_ b: CGRect) -> Bool { abs(b.midY - t.box.midY) < height * reach }
                let texts = starts.filter { near($0) && $0.minX > t.box.minX + height * 0.3 && $0.minX < t.box.maxX - height * 0.4 }.map(\.minX)
                let numbers = ends.filter(near).map(\.maxX)
                for x in texts {
                    let same = texts.filter { abs($0 - x) < height * 0.3 }.sorted()
                    let left = numbers.filter { $0 > x - height * 0.7 && $0 < x + height * 0.25 }.count
                    if same.count >= 2, left >= 2, same.count > best?.count ?? 0 { best = (same.count, same[same.count / 2]) }
                }
            }
            guard let x = best?.x else { return [t] }
            // 漢字やかなは、数字の約2倍の幅
            let widths = chars.map { $0.isASCII ? CGFloat(1) : 2 }
            let unit = t.box.width / widths.reduce(0, +)
            func place(_ k: Int) -> CGFloat { t.box.minX + widths.prefix(k).reduce(0, +) * unit }
            let digits = chars.prefix { $0.isNumber || $0 == "," }.count
            var cut: Int?
            if digits >= 1, digits < chars.count, abs(place(digits) - x) < height * 0.9 { cut = digits }
            else if x - t.box.minX > height * 1.3, !Rx("^\\d").hits(t.text),
                    starts.filter({ abs($0.minX - t.box.minX) < height * 0.5 && abs($0.midY - t.box.midY) < height * 25 }).count * 2 < best!.count {
                // 「追加飾り台」のように、番号の代わりに言葉が入ったもの。同じ言葉で始まる行がほかにもあれば、そこで分ける
                let places = (1...min(4, chars.count - 1)).sorted { abs(place($0) - x) < abs(place($1) - x) }
                cut = places.first { k in k == 2 && abs(place(k) - x) < height && all.filter { $0.text.hasPrefix(String(chars[..<k])) }.count >= 2 }
            }
            guard let cut else { return [t] }
            let tail = String(chars[cut...].drop { "|｜／/.．・、, 　".contains($0) })
                .replacingOccurrences(of: "^[Il](?=[\\p{Han}\\p{Hiragana}\\p{Katakana}])", with: "", options: .regularExpression)
            guard tail.contains(where: \.isLetter) else { return [t] }
            var a = t, b = t
            a.text = String(chars[..<cut])
            a.box.size.width = max(x - height * 0.05 - t.box.minX, 1)
            b.text = tail
            b.box = CGRect(x: x, y: t.box.minY, width: t.box.maxX - x, height: t.box.height)
            return [a, b]
        }
        return rows.map { $0.flatMap(split) }
    }

    /// 「11コピー機」「7|戸籍システム」のように行番号とつながって読まれた品名を分ける。上下の行の番号と続いているときだけ
    private static func unglued(_ rows: [[ScanToken]]) -> [[ScanToken]] {
        let alone = Rx("^\\d{1,3}$")
        var found: [(row: Int, number: Int, digits: Int, glued: Bool)] = []
        for (i, row) in rows.enumerated() where row.count >= 2 {
            let text = clean(row[0].text)
            let digits = text.prefix { $0.isNumber }.count
            guard (1...3).contains(digits), let n = Int(text.prefix(digits)) else { continue }
            if alone.hits(text) { found.append((i, n, digits, false)) } else if let m = gluedNumber.first(text) { found.append((i, n, m.range.length, true)) }
        }
        let single = found.filter { !$0.glued }
        guard single.count >= 3 else { return rows }
        var out = rows
        for f in found where f.glued {
            // 近くの、番号だけで読めた行と続いているか
            let near = single.sorted { abs($0.row - f.row) < abs($1.row - f.row) }.prefix(4)
            guard near.filter({ f.number - $0.number == f.row - $0.row }).count >= 2 else { continue }
            let t = rows[f.row][0], text = clean(t.text)
            let starts = near.map { rows[$0.row][1].box.minX }.sorted()
            let start = starts[starts.count / 2]
            let inside = start > t.box.minX + t.box.height * 0.2 && start < t.box.maxX - t.box.height * 0.5
            let cut = inside ? start : t.box.minX + t.box.width * CGFloat(f.digits) / CGFloat(2 * text.count - f.digits)
            var a = t, b = t
            a.text = String(f.number)
            a.box.size.width = max(cut - t.box.minX - t.box.height * 0.1, 1)
            b.text = String(text.dropFirst(f.digits))
            b.box = CGRect(x: cut, y: t.box.minY, width: t.box.maxX - cut, height: t.box.height)
            out[f.row].replaceSubrange(0...0, with: [a, b])
        }
        return out
    }

    /// 「215.5」の小数点を読み落とし、「215」と「5」に分かれたもの。小数のある紙で、数字がくっついているときだけつなげる
    private static func decimals(_ rows: [[ScanToken]]) -> [[ScanToken]] {
        let number = Rx("^\\d{2,3}$"), digit = Rx("^\\d$")
        guard rows.joined().filter({ Rx("^\\d{1,3}\\.\\d$").hits($0.text) }).count >= 3 else { return rows }
        return rows.map { row in
            row.reduce(into: [ScanToken]()) { out, t in
                if let last = out.last, number.hits(last.text), digit.hits(t.text), t.box.minX - last.box.maxX < t.box.height * 0.15 {
                    out[out.count - 1].text = last.text + "." + t.text
                    out[out.count - 1].box = last.box.union(t.box)
                    out[out.count - 1].reread = true
                } else { out.append(t) }
            }
        }
    }

    /// 「700（1,280）」のように、かっこの中に扉などを開いたときの寸法が書かれたもの。かっこの前の数字だけを使う
    private static func closed(_ rows: [[ScanToken]]) -> [[ScanToken]] {
        let whole = Rx("^(\\d{2,5})\\s*\\([\\d.,]*(\\)?)$"), inside = Rx("^\\(\\d[\\d.,]*(\\)?)$"), tail = Rx("^[\\d.,]+\\)$")
        // かっこの前の数字が「bOU」のような英字に読まれたもの。かっこの中を寸法にしないよう、外しておく
        let lost = Rx("^(?![LWDH]\\d)(?=\\d*[a-z])([a-z\\d]{2,5})\\s*\\([\\d.,]{3,}\\)?$")
        let usual = rows.joined().filter { whole.hits(clean($0.text)) || inside.hits(clean($0.text)) }.count >= 2
        return rows.map { row in
            var open = false
            return row.reduce(into: [ScanToken]()) { out, t in
                let text = clean(t.text)
                let close = out.last.map { t.box.minX - $0.box.maxX < t.box.height * 0.8 } ?? false
                if open, close, tail.hits(text) {
                    out[out.count - 1].box = out[out.count - 1].box.union(t.box)
                    open = false
                } else if let m = whole.first(text) {
                    var t = t
                    t.text = m.text(1, in: text) ?? text
                    open = m.text(2, in: text) == nil
                    out.append(t)
                } else if usual, let m = lost.first(text) {
                    var t = t
                    t.text = m.text(1, in: text) ?? text
                    open = false
                    out.append(t)
                } else if close, let m = inside.first(text), let last = out.last, Rx("^\\d{2,5}$").hits(clean(last.text)) {
                    out[out.count - 1].box = last.box.union(t.box)
                    open = m.text(1, in: text) == nil
                } else {
                    open = false
                    out.append(t)
                }
            }
        }
    }

    private static func findLanes(_ rows: [Row]) -> [Lane] {
        let heights = rows.flatMap(\.tokens).map(\.box.height).sorted()
        guard !heights.isEmpty else { return [] }
        let height = heights[heights.count / 2]
        var lanes: [Lane] = []
        var used = 0
        for row in rows {
            var cells: [(box: CGRect, text: String, number: Bool)] = []
            for (t, range) in zip(row.tokens, row.ranges) {
                let text = (row.text as NSString).substring(with: range)
                guard text.contains(where: { $0.isLetter || $0.isNumber }) else { continue }
                let number = Rx("^\\d+(?:\\.\\d+)?$").hits(text)
                if !number, let last = cells.last, !last.number, t.box.minX - last.box.maxX < height * 0.5 {
                    cells[cells.count - 1] = (last.box.union(t.box), last.text + " " + text, false)
                } else {
                    cells.append((t.box, text, number))
                }
            }
            guard cells.count >= 2 else { continue }
            used += 1
            var taken: Set<Int> = []
            for c in cells {
                func distance(_ i: Int) -> CGFloat {
                    let last = lanes[i].cells.last!.box
                    let middle = abs(last.midX - c.box.midX)
                    if c.number { return min(middle, abs(last.maxX - c.box.maxX)) }
                    return min(abs(last.minX - c.box.minX), max(last.width, c.box.width) < height * 4 ? middle : .infinity)
                }
                let near = lanes.indices.filter { lanes[$0].number == c.number && !taken.contains($0) }.min { distance($0) < distance($1) }
                if let i = near, distance(i) < height {
                    lanes[i].cells.append((c.box, c.text))
                    taken.insert(i)
                } else {
                    taken.insert(lanes.count)
                    lanes.append(Lane(number: c.number, cells: [(c.box, c.text)]))
                }
            }
        }
        guard used >= 3 else { return [] }
        // 中央ぞろえの列は、長い言葉と短い言葉が別の列に分かれるので、重なっていて同じ行に出てこないものをまとめる
        var i = 0
        while i < lanes.count {
            var j = i + 1
            while j < lanes.count {
                let a = lanes[i], b = lanes[j]
                let p = a.span(at: b.cells[0].box.midY), q = b.span(at: b.cells[0].box.midY)
                let together = b.cells.contains { c in a.cells.contains { abs($0.box.midY - c.box.midY) < height * 0.5 } }
                if a.number == b.number, !together, min(p.1, q.1) - max(p.0, q.0) > 0.6 * min(p.1 - p.0, q.1 - q.0) {
                    lanes[i].cells = (a.cells + b.cells).sorted { $0.box.midY < $1.box.midY }
                    lanes[i].ragged = !a.number
                    lanes.remove(at: j)
                } else { j += 1 }
            }
            i += 1
        }
        let need = max(2, Int((Double(used) * 0.25).rounded(.up)))
        return lanes.filter { $0.cells.count >= need }
    }

    /// 縦の並びと見出しを突き合わせて、それぞれの列が何の欄かを決める。
    /// 見出しをいくつか読み落としていても、列の順番から補える
    private static func grid(_ header: Header, bottom y: CGFloat, rows: [Row]) -> Grid? {
        let lanes = findLanes(rows).map { (lane: $0, span: $0.span(at: y)) }.sorted { $0.span.0 + $0.span.1 < $1.span.0 + $1.span.1 }
        let heads = header.columns.sorted { $0.minX + $0.maxX < $1.minX + $1.maxX }
        guard lanes.contains(where: { $0.lane.number }), lanes.count >= 2, heads.count >= 2 else { return nil }
        let middles = heads.map { ($0.minX + $0.maxX) / 2 }
        let gaps = zip(middles, middles.dropFirst()).map { $1 - $0 }.sorted()
        let scale = max(gaps[gaps.count / 2], 1)
        // 数字の欄は幅がせまいので、数字の列どうしの間隔を物差しにする
        let places = lanes.filter(\.lane.number).map { ($0.span.0 + $0.span.1) / 2 }
        let steps = zip(places, places.dropFirst()).map { $1 - $0 }.sorted()
        let fine = steps.isEmpty ? scale : max(min(scale, steps[steps.count / 2]), 1)
        /// 数字の欄らしい見出しがあれば、数字の列をNo.や備考より優先してそちらに当てる
        let nameX = heads.first { $0.kind == .name }?.minX ?? -.infinity
        // 「1800×600×720」と書かれた列は、寸法の見出しにだけ当てる
        let written = Set(lanes.indices.filter { !lanes[$0].lane.number && lanes[$0].lane.share(size3) > 0.5 })
        func cost(_ i: Int, _ j: Int) -> CGFloat {
            let (lane, span) = lanes[i], c = heads[j]
            let away = max(0, max(c.minX - span.1, span.0 - c.maxX)) + 0.3 * abs(middles[j] - (span.0 + span.1) / 2)
            var odd: CGFloat = 0
            switch c.kind {
            case .name: odd = lane.number ? 1.5 : 0
            case .other: odd = lane.number && c.minX > nameX ? 0.5 : 0
            case .size: odd = lane.number ? 0.3 : written.isEmpty || written.contains(i) ? 0 : 2
            default: odd = written.contains(i) ? 2 : lane.number || lane.share(Rx("\\d")) > 0.5 ? 0 : 1.5
            }
            return away / (lane.number ? fine : scale) + odd
        }
        // 左右の順番を守った組み合わせのうち、いちばん近いもの
        let n = lanes.count, m = heads.count
        var best = Array(repeating: Array(repeating: CGFloat.infinity, count: m + 1), count: n + 1)
        var from = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
        best[0][0] = 0
        for i in 0...n {
            for j in 0...m {
                func offer(_ v: CGFloat, _ way: Int) { if v < best[i][j] { best[i][j] = v; from[i][j] = way } }
                if i > 0 { offer(best[i - 1][j] + 0.9, 1) }
                if j > 0 { offer(best[i][j - 1] + 0.4, 2) }
                if i > 0, j > 0 { offer(best[i - 1][j - 1] + cost(i - 1, j - 1), 3) }
            }
        }
        var match: [Int?] = Array(repeating: nil, count: n)
        var (i, j) = (n, m)
        while i > 0 || j > 0 {
            switch from[i][j] {
            case 1: i -= 1
            case 2: j -= 1
            default: i -= 1; j -= 1; match[i] = j
            }
        }
        var base = header
        var out: [Column?] = match.map { $0.map { heads[$0] } }
        func column(_ k: Kind) -> Column { Column(kind: k, minX: 0, maxX: 0) }

        func variety(_ i: Int) -> Double { lanes[i].lane.variety }
        // 品名の欄。見出しがなければ、いちばん中身の違う文字の列
        if !out.contains(where: { $0?.kind == .name }) {
            let words = lanes.indices.filter { !lanes[$0].lane.number && (out[$0] == nil || out[$0]?.kind == .other) }
            let free = words.filter { out[$0] == nil }.max { variety($0) < variety($1) }
            let rich = words.max { variety($0) < variety($1) }
            // 隣の「移設先」などの見出しが品名の列に当たってしまったときは、中身のずっと多い列を品名とする
            if let i = free.flatMap({ f in rich.map { variety($0) > 3 * variety(f) ? $0 : f } }) ?? rich {
                out[i] = column(.name)
            }
        }
        /// 品名の見出しからの遠さ。見出しのすぐ近くの列をさしおいて、遠くの「機器名」などの列を品名にしない
        func away(_ i: Int) -> CGFloat {
            guard let head = heads.first(where: { $0.kind == .name }) else { return 0 }
            let (span, c) = (lanes[i].span, (head.minX + head.maxX) / 2)
            return max(0, max(span.0 - c, c - span.1))
        }
        // 品名とした列の中身が「1F」のような短い決まり文句ばかりで、ほかに中身のある列があれば、そちらを品名とする
        if let i = out.firstIndex(where: { $0?.kind == .name }) {
            if let better = lanes.indices.filter({ !lanes[$0].lane.number && (out[$0] == nil || out[$0]?.kind == .other) }).max(by: { variety($0) < variety($1) }),
               variety(better) > 3 * variety(i), away(better) < 2 * away(i) + scale / 2 {
                out[better] = out[i]
                out[i] = column(.other)
            }
        }
        // 見出しからは寸法の欄が分からなくても、「90×45×120」が並んでいる列は寸法の欄
        if !heads.contains(where: { [.size, .length, .width, .height, .diameter].contains($0.kind) }),
           let i = lanes.indices.first(where: { !lanes[$0].lane.number && out[$0]?.kind != .name && lanes[$0].lane.share(size3) > 0.5 }) {
            out[i] = column(.size)
            base.sizeGuessed = true
        }
        let nameAt = out.firstIndex { $0?.kind == .name }
        // 品名より左の数字は行番号
        if let nameAt { for i in 0..<nameAt where lanes[i].lane.number && out[i] == nil { out[i] = column(.other) } }

        // 「台数｜幅｜奥行｜高さ」の台数を読めず、幅の列を台数に当てたもの。すぐ右に寸法が2つ並び、数字の大きさも寸法と同じくらいなら寸法とみなす
        func typical(_ i: Int) -> Double {
            let values = lanes[i].lane.cells.compactMap { Double($0.text) }.sorted()
            return values.isEmpty ? 0 : values[values.count / 2]
        }
        var lost: Column?
        if let i = out.firstIndex(where: { $0?.kind == .quantity }), i + 2 < out.count, lanes[i].lane.number,
           [i + 1, i + 2].allSatisfy({ k in lanes[k].lane.number && (out[k].map { [.length, .width, .height, .size].contains($0.kind) } ?? true) }),
           typical(i) >= 50, typical(i + 1) >= 50, typical(i) * 8 > typical(i + 2) {
            lost = out[i]
            out[i] = nil
        }
        // 長さ・幅・高さの見出しが欠けていれば、並んだ3つの数字の列で補う
        let sides: [Kind] = [.length, .width, .height]
        let known = out.indices.filter { out[$0].map { sides.contains($0.kind) } ?? false }
        let sizeAt = out.firstIndex { $0?.kind == .size }
        let numbers = lanes.indices.filter { lanes[$0].lane.number }
        var wanted = known.isEmpty ? (sizeAt.map { lanes[$0].lane.number ? [$0] : [] } ?? []) : known
        // 寸法の見出しを読めなかったとき。品名の右に大きな数字の列がちょうど3つ並んでいれば寸法とみなす
        if wanted.isEmpty, !out.contains(where: { $0?.kind == .size }) {
            let large = numbers.filter { $0 > nameAt ?? -1 && out[$0] == nil && typical($0) >= 50 }
            if large.count == 3, large[2] - large[0] == 2 { wanted = large }
        }
        if known.count < 3, !wanted.isEmpty, numbers.count >= 3 {
            var choice: (cost: CGFloat, window: [Int])?
            for start in 0...(numbers.count - 3) {
                let window = Array(numbers[start..<start + 3])
                guard wanted.allSatisfy(window.contains), window.allSatisfy({ out[$0] == nil || wanted.contains($0) }) else { continue }
                var v: CGFloat = 0
                for (place, i) in window.enumerated() {
                    guard let c = out[i], let k = sides.firstIndex(of: c.kind) else {
                        if out[i]?.kind == .size, place != 1 { v += 1 }
                        continue
                    }
                    // 「幅」だけが読めているときは、先頭の欄のことが多い
                    let expected = c.kind == .width && !out.contains { $0?.kind == .length } ? 0 : k
                    v += abs(CGFloat(place - expected))
                }
                if v < choice?.cost ?? .infinity { choice = (v, window) }
            }
            if let window = choice?.window {
                if window.contains(where: { out[$0]?.saysLength == true }) {
                    var rest = sides.filter { k in !window.contains { out[$0]?.kind == k } }
                    for i in window where out[i] == nil || out[i]?.kind == .size { out[i] = column(rest.removeFirst()) }
                } else {
                    for (k, i) in zip(sides, window) { out[i] = column(k) }
                }
            }
        }
        // 残った数字の列が1つだけで、個数の見出しがなければ個数とみなす
        let left = numbers.filter { out[$0] == nil }
        if left.count == 1, !lanes[left[0]].lane.floors, !heads.contains(where: { $0.kind == .quantity }), lanes[left[0]].lane.share(Rx("\\.")) == 0 {
            out[left[0]] = column(.quantity)
        }
        var columns: [(column: Column, lane: Lane?)] = lanes.indices.map {
            var c = out[$0] ?? column(.other)
            c.even = lanes[$0].lane.number && lanes[$0].lane.share(Rx("[05]$")) >= 0.75
            return (column: c, lane: lanes[$0].lane)
        }
        // 中身が見つからなかった見出しは、もとの場所のまま残す
        for (j, c) in heads.enumerated() where !match.contains(j) && !columns.contains(where: { $0.column.kind == c.kind && c.kind != .other }) {
            if c.kind == .size, columns.contains(where: { sides.contains($0.column.kind) }) { continue }
            columns.append((c, nil))
        }
        if let lost, !columns.contains(where: { $0.column.kind == .quantity }) { columns.append((lost, nil)) }
        return Grid(base: base, columns: columns)
    }

    /// 見出しのない表。品名・個数のほかに、部屋名のような言葉の列があるものだけを表とみなす
    private static func plainGrid(_ rows: [Row]) -> Grid? {
        let lanes = findLanes(rows).sorted { $0.cells[0].box.minX < $1.cells[0].box.minX }
        guard rows.count >= 3, var nameAt = lanes.firstIndex(where: { !$0.number }) else { return nil }
        // 品名の左に「書庫」「会議室」のような部屋名の列があるとき。同じ言葉のくり返しが多いので、ずっと中身の多い列を品名とする
        if let better = lanes.indices.filter({ !lanes[$0].number && lanes[$0].share(writtenSize) < 0.3 }).max(by: { lanes[$0].variety < lanes[$1].variety }),
           better > nameAt, lanes[better].variety > 3 * lanes[nameAt].variety { nameAt = better }
        // 寸法がきちんと並んだ列があれば、型番の「L20」などを寸法の列と間違えない
        let sized = lanes.contains { $0.share(size3) > 0.5 } ? size3 : writtenSize
        var columns: [(column: Column, lane: Lane?)] = []
        var words = 0, numbers = 0, sizes = 0, models = 0, floors = 0
        for (i, lane) in lanes.enumerated() {
            var kind = Kind.other
            if i == nameAt { kind = .name }
            else if i < nameAt { kind = .other }
            else if lane.floors { floors += 1 }
            else if lane.number { kind = .quantity; numbers += 1 }
            else if lane.cells.filter({ sized.hits($0.text) }).count >= 2 { kind = .size; sizes += 1 }
            else if lane.share(Rx("\\d")) < 0.2 { words += 1 }
            else {
                // 「富士通 XL-9460」のようなメーカーと型番の列。寸法より左にあれば、品名に続けて入れる
                models += 1
                if sizes == 0 { kind = .name }
            }
            columns.append((Column(kind: kind, minX: 0, maxX: 0), lane))
        }
        // 「1200｜700｜720」と3つの列に分かれた寸法。階の列があるときだけ、順番どおりに長さ・幅・高さとみなす
        let counts = columns.indices.filter { columns[$0].column.kind == .quantity }
        let split = floors > 0 && sizes == 0 && counts.count == 3 && counts[2] - counts[0] == 2
        if split { for (i, k) in zip(counts, [Kind.length, .width, .height]) { columns[i].column.kind = k } }
        // 「数量｜階」と並び、階がすべて1の表
        if sizes == 1, counts.count == 2, counts[1] - counts[0] == 1, columns[counts[1]].lane?.share(Rx("^1$")) ?? 0 >= 0.8 {
            columns[counts[1]].column.kind = .other
            numbers = 1
        }
        // 「600｜70｜900｜2｜1」のように、寸法3つのすぐ右に個数が並ぶ表。その右は、階のように同じ数字が続く列だけを認める
        func middle(_ i: Int) -> Double { columns[i].lane?.cells.compactMap { Double($0.text) }.sorted().dropFirst((columns[i].lane?.cells.count ?? 0) / 2).first ?? 0 }
        func same(_ i: Int) -> Bool { columns[i].lane?.share(Rx("^1$")) ?? 0 >= 0.8 }
        let counted = !split && sizes == 0 && words >= 1 && (3...5).contains(counts.count) && counts[2] - counts[0] == 2 && counts[0..<3].allSatisfy { middle($0) >= 20 }
            && (counts.count == 3 || (counts[3] - counts[2] == 1 && middle(counts[3]) < 20)) && (counts.count < 5 || same(counts[4]))
        if counted {
            for (i, k) in zip(counts, [Kind.length, .width, .height]) { columns[i].column.kind = k }
            if counts.count == 5 { columns[counts[4]].column.kind = .other }
            // 個数の列がまるごと読めず、その右の列だけが見つかったとき。個数があるはずの場所をあとで読み直す
            func center(_ i: Int) -> CGFloat { lanes[i].cells.map(\.box.midX).sorted()[lanes[i].cells.count / 2] }
            let at = counts.map(center)
            let step = at[2] - at[1]
            let next = counts[2] + 1 < lanes.count ? center(counts[2] + 1) : .infinity
            if counts.count == 3 ? next - at[2] > 1.6 * step : counts.count == 4 && same(counts[3]) && at[3] - at[2] > 1.6 * step {
                if counts.count == 4 { columns[counts[3]].column.kind = .other }
                columns.append((Column(kind: .quantity, minX: at[2] + step * 0.85, maxX: at[2] + step * 1.15), nil))
            }
        }
        guard models == 0 || (sizes == 1 && words >= 1) || counted else { return nil }
        if models > 0, let end = columns.firstIndex(where: { $0.column.kind == .size }) {
            for i in nameAt..<max(nameAt, end) where columns[i].column.kind == .other { columns[i].column.kind = .name }
        }
        guard words >= 1 || sizes == 1, numbers == 1 || split || counted || (sizes == 1 && numbers == 0 && floors > 0), lanes[nameAt].cells.count * 2 >= rows.filter({ $0.tokens.count >= 2 }).count else { return nil }
        var h = Header()
        h.inferred = true
        return Grid(base: h, columns: columns)
    }

    // MARK: 左右に並んだ表

    /// 1行に2種類以上の荷物が並んだ表（「名称｜幅｜奥行｜高さ｜名称｜幅｜奥行｜高さ」）の分け方
    struct Split {
        /// 表と表の境目。写真のゆがみに合わせて少し斜めになる
        struct Cut {
            var x: CGFloat
            var y: CGFloat
            var slope: CGFloat
            func at(_ other: CGFloat) -> CGFloat { x + slope * (other - y) }
        }
        var skew: Skew
        /// 見出しの上の端と、次の表の見出しの上の端
        var top: CGFloat
        var bottom: CGFloat
        var cuts: [Cut]
    }

    /// 同じ見出しの組が左右にくり返されているところを探す
    func findSplits(in source: [ScanLine]) -> [Split] {
        typealias P = CargoSheetParser
        let sides: Set<Kind> = [.length, .width, .height]
        let lines = source.filter { !$0.stacked }
        guard lines.count >= 8 else { return [] }
        let skew = P.skew(of: lines)
        let rows = P.rows(lines, skew: skew).map { Row($0) }.filter { !$0.tokens.isEmpty }
        let headers = rows.map { header(from: $0)?.columns ?? [] }
        func strong(_ i: Int) -> Int { headers[i].filter { $0.kind != .other }.count }
        func edge(_ i: Int) -> CGFloat {
            rows[i].tokens.map { skew.level($0.box) - $0.box.height * 0.6 }.min()!
        }
        var out: [Split] = []
        var i = 0
        while i < rows.count {
            defer { i += 1 }
            guard strong(i) >= 2 else { continue }
            // 「寸法」の下に「幅・奥行・高さ」が分かれた、2段の見出し
            var columns = headers[i], last = i
            if i + 1 < rows.count, strong(i + 1) >= 2 { columns += headers[i + 1]; last = i + 1 }
            columns.sort { $0.minX + $0.maxX < $1.minX + $1.maxX }
            let end = (last + 1..<rows.count).first { strong($0) >= 3 } ?? rows.count
            guard end - last >= 3 else { continue }
            let body = rows[(last + 1)..<end].filter { !P.note.hits($0.text) && !P.total.hits($0.text) }
            let cells = body.flatMap(\.tokens)

            /// 新しい表が始まる見出しの番号と、その表の左端
            var starts: [(index: Int, left: CGFloat)] = []
            var first = 0
            for (j, c) in columns.enumerated() where j > first {
                let now = columns[first..<j]
                let known = Set(now.map(\.kind)).intersection(sides)
                if c.kind == .name, now.contains(where: { $0.kind == .name }) || known.count >= 2 {
                    // 品名の左にNo.などがある表では、そこから次の表が始まる
                    let lead = columns.prefix { $0.kind != .name }.map(\.kind)
                    var from = lead.count < j - first && Array(columns[(j - lead.count)..<j].map(\.kind)) == lead ? j - lead.count : j
                    while from - 1 > first, columns[from - 1].index { from -= 1 }
                    starts.append((from, columns[from].minX))
                    first = j
                } else if sides.contains(c.kind), known.count >= 2, known.contains(c.kind), columns[j - 1].kind != .other, columns[j - 1].kind != .name {
                    // 2つ目の品名の見出しを読めなかったもの。間に言葉が並んでいるときだけ
                    let words = cells.filter { $0.box.midX > columns[j - 1].maxX && $0.box.midX < c.minX && $0.text.contains(where: \.isLetter) }
                    guard words.count * 2 >= body.count else { continue }
                    starts.append((j, words.map(\.box.minX).sorted()[words.count / 10]))
                    first = j
                }
            }
            guard !starts.isEmpty else { continue }
            // どの表にも同じ種類の欄があるか
            let edges = [0] + starts.map(\.index) + [columns.count]
            let blocks = zip(edges, edges.dropFirst()).map { Set(columns[$0..<$1].map(\.kind)) }
            guard blocks.dropFirst().allSatisfy({ b in
                let same = blocks[0].intersection(b)
                return same.contains(.size) || same.contains(.quantity) || same.intersection(sides).count >= 2
            }) else { continue }

            let heights = cells.map(\.box.height).sorted()
            guard !heights.isEmpty else { continue }
            let height = heights[heights.count / 2], y = rows[last].box.midY
            func cut(from: CGFloat, to: CGFloat) -> Split.Cut? {
                guard to > from else { return nil }
                // 見出しの間を通り、文字をいちばん横切らない線
                var best: (score: CGFloat, cut: Split.Cut)?
                for a in 0...12 {
                    for b in -16...16 {
                        let cut = Split.Cut(x: from + (to - from) * CGFloat(a) / 12, y: y, slope: CGFloat(b) * 0.01)
                        var crossed: CGFloat = 0, room = height * 3
                        for box in cells.map(\.box) {
                            let x = cut.at(box.midY)
                            if x > box.minX, x < box.maxX { crossed += min(x - box.minX, box.maxX - x) / height + 0.5 }
                            else { room = min(room, max(box.minX - x, x - box.maxX)) }
                        }
                        let score = crossed * 4 - room / height + abs(CGFloat(b)) * 0.02
                        if score < best?.score ?? .infinity { best = (score, cut) }
                    }
                }
                return best?.cut
            }
            let cuts = starts.compactMap { start -> Split.Cut? in
                let from = columns[start.index - 1].maxX
                guard let found = cut(from: from, to: start.left) else { return nil }
                // 右の表の「No.」の見出しを読めなかったとき。境目のすぐ左に 14、15、16…と続く数字が並んでいれば、右の表の行番号
                let edge = body.enumerated().compactMap { k, row -> (row: Int, number: Int, left: CGFloat)? in
                    guard let t = row.tokens.filter({ $0.box.midX < found.at($0.box.midY) && $0.box.minX > from }).max(by: { $0.box.maxX < $1.box.maxX }),
                          let n = Int(P.clean(t.text)), n < 1000 else { return nil }
                    return (k, n, t.box.minX)
                }
                let chained = zip(edge, edge.dropFirst()).filter { $1.number - $0.number == $1.row - $0.row }.count
                guard chained >= 3, chained * 2 >= edge.count, let left = edge.map(\.left).min() else { return found }
                return cut(from: from, to: left) ?? found
            }
            guard cuts.count == starts.count else { continue }
            out.append(Split(skew: skew, top: edge(i), bottom: end < rows.count ? edge(end) : .infinity, cuts: cuts))
            i = end - 1
        }
        return out
    }

    /// 文字を表ごとに分ける。左の表、右の表、その下の表…の順
    private static func divide(_ lines: [ScanLine], by splits: [Split]) -> [[ScanLine]] {
        let joined = Rx("^(\\d{2}[\\d.,]*)(?![段人連階])(\\p{L}.*)$")
        var parts: [Int: [ScanLine]] = [:]
        for line in lines {
            let level = { (t: ScanToken) in splits[0].skew.level(t.box) }
            let whole = note.hits(Row(line.tokens).text)
            var pieces: [Int: [ScanToken]] = [:]
            for t in line.tokens {
                guard let n = splits.lastIndex(where: { level(t) >= $0.top }) else {
                    pieces[0, default: []].append(t)
                    continue
                }
                let base = n * 100
                guard level(t) < splits[n].bottom else { pieces[base + 99, default: []].append(t); continue }
                guard !whole else { pieces[base, default: []].append(t); continue }
                let xs = splits[n].cuts.map { $0.at(t.box.midY) }
                // 左の表の最後の数字と、右の表の品名がつながって読まれたもの
                let text = clean(t.text)
                if let x = xs.first(where: { $0 - t.box.minX > t.box.height * 0.6 && t.box.maxX - $0 > t.box.height * 0.6 }), let m = joined.first(text) {
                    var a = t, b = t
                    a.text = m.text(1, in: text)!
                    a.box.size.width = x - t.box.minX
                    b.text = m.text(2, in: text)!
                    b.box = CGRect(x: x, y: t.box.minY, width: t.box.maxX - x, height: t.box.height)
                    let k = xs.firstIndex(of: x)!
                    pieces[base + k, default: []].append(a)
                    pieces[base + k + 1, default: []].append(b)
                    continue
                }
                pieces[base + xs.filter { $0 < t.box.midX }.count, default: []].append(t)
            }
            for (k, tokens) in pieces { parts[k, default: []].append(ScanLine(tokens: tokens, angle: line.angle)) }
        }
        return parts.keys.sorted().map { parts[$0]! }
    }

    /// 「2段キャビネット・22台」のように品名の後ろに書かれた個数を取り出す。同じ書き方が2つ以上あるときだけ
    private static func takeCounts(_ records: inout [ScanRecord]) {
        let end = "\\s*([\\dlI]{1,4})\\s*" + quantityUnit + "\\s*(?=$|\\()"
        let strict = Rx("\\s*[・･·•.．、,:]" + end), loose = Rx("[\\s・･·•.、,:\\-]*(?<![\\dlI])" + end)
        // 「テーブル×2」の個数の欄が読めなかったとき
        for i in records.indices where records[i].inTable && records[i].quantity == nil && records[i].inherited == nil {
            guard let m = Rx("\\p{L}[)]?\\s*×\\s*(\\d{1,3})$").first(records[i].name), let n = m.number(1, in: records[i].name), n > 0 else { continue }
            records[i].quantity = n
            records[i].check.insert(.quantity)
        }
        let open = records.indices.filter { records[$0].inTable && records[$0].quantity == nil }
        guard open.filter({ strict.hits(records[$0].name) }).count >= 2 else { return }
        // 「・14台」が「・14日」などと読まれたもの
        let misread = Rx("\\s*[・･·•]\\s*([\\dlI]{1,4})\\s*[\\p{Han}](?=$|\\()")
        for i in open {
            let name = records[i].name
            guard let m = strict.first(name) ?? loose.first(name) ?? misread.first(name), m.range.location > 0, let digits = m.text(1, in: name) else { continue }
            let plain = digits.replacingOccurrences(of: "[lI]", with: "1", options: .regularExpression)
            guard let n = Double(plain), n > 0 else { continue }
            let left = (name as NSString).replacingCharacters(in: m.range, with: " ").trimmingCharacters(in: .whitespaces)
            guard left.contains(where: \.isLetter) else { continue }
            records[i].name = left
            records[i].quantity = n
            if plain != digits || !strict.hits(name) { records[i].check.insert(.quantity) }
        }
    }

    // MARK: ページ全体

    func parse(_ source: [ScanLine]) -> ScanPage {
        typealias P = CargoSheetParser
        let found = splits ?? findSplits(in: source)
        var page = ScanPage()
        if found.isEmpty {
            page = parseTable(source, skew: nil, unit: nil)
        } else {
            let lines = source.filter { !$0.stacked }
            let skew = P.skew(of: lines)
            // 「単位：mm」は片側にしか書かれないので、先に探して全部の表で使う
            let unit = lines.lazy.compactMap { line -> InputUnit? in
                let text = Row(line.tokens).text
                return P.pageUnit.first(text).flatMap { P.inputUnit($0.text(1, in: text)) }
            }.first
            for (i, part) in P.divide(lines, by: found).enumerated() {
                var one = parseTable(part, skew: skew, unit: unit)
                for k in one.records.indices { one.records[k].block = i }
                page.records += one.records
                page.skipped += one.skipped
                page.holes += one.holes
                page.countHoles += one.countHoles
                page.digitHoles += one.digitHoles
                page.nameHoles += one.nameHoles
                if page.heading.isNull { (page.heading, page.named) = (one.heading, one.named) }
            }
        }
        P.takeCounts(&page.records)
        return page
    }

    private func parseTable(_ source: [ScanLine], skew known: Skew?, unit: InputUnit?) -> ScanPage {
        typealias P = CargoSheetParser
        let lines = source.filter { !$0.stacked }
        let skew = known ?? P.skew(of: lines)
        var page = ScanPage()
        var baseTable: Header?
        /// 見出しが欠けた表で、前の行から推測した寸法の欄
        var candidate: [Column]?
        var previousWasHeader = false
        /// 見出しのあと、まだ荷物の行が出てきていない
        var headerOpen = false
        /// 「寸法」だけが上の段に離れている見出し
        var upperHeader: Header?
        var upperBox: CGRect = .null
        /// いちばん最近の見出しの下の端
        var headerBottom: CGFloat = 0
        var pageUnit = unit
        var current: ScanRecord?

        func flush() {
            defer { current = nil }
            guard let r = current else { return }
            if r.hasNumbers || (r.inTable && r.name.contains(where: \.isLetter)) { page.records.append(r) } else { page.skipped.append(r.box) }
        }

        let usesTally = lines.contains { $0.tokens.contains { $0.text.hasPrefix("正") && Rx("^正[正王玉E]*[一ー二丅TㄒF下止]?$").hits($0.text) } }

        let rows = P.separated(P.unglued(P.parted(P.decimals(P.closed(P.rows(lines, skew: skew)))))).map { Row($0) }
        /// 次の見出しまでの行
        func body(from start: Int) -> [Row] {
            var out: [Row] = []
            for row in rows[start...] {
                if let h = header(from: row), h.columns.filter({ $0.kind != .other }).count >= 2 { break }
                if !P.total.hits(row.text) { out.append(row) }
            }
            return out
        }
        let numbered = P.numbered(rows)
        var grid: Grid?
        var gridTried = false

        for (index, source) in rows.enumerated() {
            var row = source
            guard !row.tokens.isEmpty else { continue }
            if let m = P.pageUnit.first(row.text) {
                pageUnit = P.inputUnit(m.text(1, in: row.text)) ?? pageUnit
                row.erase(m.range)
                if row.text.trimmingCharacters(in: CharacterSet(charactersIn: " ():")).isEmpty { continue }
            }
            if let h = header(from: row) {
                headerBottom = row.box.maxY
                candidate = nil
                grid = nil
                gridTried = false
                let kinds = h.columns.filter { $0.kind != .other }
                if previousWasHeader || (headerOpen && kinds.count >= 2), let upper = baseTable {
                    previousWasHeader = true
                    baseTable = P.ordered(P.merge(upper, h))
                    if row.box.minY - page.heading.maxY < 2 * row.box.height { page.heading = page.heading.union(row.box); page.named = page.named || h.columns.contains { $0.kind == .name } }
                    baseTable?.tally = usesTally
                    continue
                }
                if kinds.count >= 2 || (kinds.count == 1 && h.columns.count >= 3) {
                    if current?.hasNumbers == false { current?.inTable = false }
                    flush()
                    baseTable = P.ordered(upperHeader.map { P.merge($0, h) } ?? h)
                    if page.heading.isNull { page.heading = upperHeader == nil ? row.box : row.box.union(upperBox) }
                    baseTable?.tally = usesTally
                    page.named = page.named || h.columns.contains { $0.kind == .name }
                    upperHeader = nil
                    previousWasHeader = true
                    headerOpen = true
                    continue
                }
                if kinds.first?.kind == .size, row.tokens.count <= 4 {
                    if current?.hasNumbers == false { current?.inTable = false }
                    flush()
                    upperHeader = h
                    upperBox = row.box
                    page.skipped.append(row.box)
                    continue
                }
            }
            upperHeader = nil
            previousWasHeader = false
            if P.total.hits(row.text) {
                flush()
                page.skipped.append(row.box)
                continue
            }
            if !gridTried, !usesTally {
                gridTried = true
                let rest = body(from: index)
                if let baseTable { grid = P.grid(baseTable, bottom: headerBottom, rows: rest) } else { grid = P.plainGrid(rest) }
            }
            if P.note.hits(row.text), baseTable != nil || grid != nil {
                flush()
                page.skipped.append(row.box)
                continue
            }
            var table = grid?.header(at: row.box.midY) ?? baseTable.map { P.named($0, below: headerBottom, in: lines) }
            defer { if grid == nil { baseTable = table } }
            if table == nil, numbered.contains(index) { row.erase(row.ranges[0]) }
            var guessed: [Column]?
            var r = read(row, header: table, guessed: &guessed)
            if let guessed {
                // 2行続けて同じ場所なら確かなので、空欄のある行でも位置で決められるように見出しに加える
                if let last = candidate, last.count == guessed.count, zip(last, guessed).allSatisfy({
                    $0.kind == $1.kind && min(abs($0.maxX - $1.maxX), abs($0.minX - $1.minX)) < row.tokens[0].box.height
                }) { table?.adopt(guessed) }
                candidate = guessed
            }
            if r.hasNumbers { headerOpen = false }
            // 0の寸法や個数は、書き忘れか読み違い。空欄にして確かめてもらう
            if r.length == 0 { r.length = nil; r.check.insert(.size) }
            if r.width == 0 { r.width = nil; r.check.insert(.size) }
            if r.height == 0 { r.height = nil; r.check.insert(.size) }
            // 「1.1」のような個数は、けい線や隣の文字の読み違い
            if table != nil, let q = r.quantity, q != q.rounded() { r.quantity = nil; r.check.insert(.quantity) }
            if r.quantity == 0 { r.quantity = nil; r.check.insert(.quantity) }
            // 「【1階】事務室」のような部屋や区分の見出しは、荷物にしない
            let title = !r.hasNumbers && P.sectionTitle.hits(row.text)
            r.inTable = table != nil && !headerOpen && !title
            r.level = row.tokens.reduce(0) { $0 + skew.level($1.box) } / CGFloat(row.tokens.count)
            if let table, let hole = P.hole(in: r, row: row, header: table, skew: skew) {
                if r.length != nil, r.width != nil, r.height != nil { page.countHoles.append(hole) } else { page.holes.append(hole) }
            }
            if let table, table.laned, !headerOpen, r.quantity == nil, r.hasSize || !r.name.isEmpty, let end = row.tokens.first?.box,
               let count = table.columns.first(where: { $0.kind == .quantity }) {
                let height = row.tokens.map(\.box.height).sorted()[row.tokens.count / 2], middle = (count.minX + count.maxX) / 2
                let others = table.columns.filter { $0.minX != count.minX || $0.maxX != count.maxX }
                let left = max(others.map(\.maxX).filter { $0 < middle }.max() ?? count.minX - height, count.minX - height * 2) + height * 0.2
                let right = min(others.map(\.minX).filter { $0 > middle }.min() ?? count.maxX + height, count.maxX + height * 2) - height * 0.05
                if right - left > height * 0.3 {
                    let y = skew.follow(end.midX, end.midY, to: right)
                    page.digitHoles.append(CGRect(x: left, y: y - height * 0.6, width: right - left, height: height * 1.2))
                }
            }
            if P.ditto.hits(r.name) { r.name = current?.name ?? page.records.last?.name ?? "" }
            var cell: CGRect?
            if let table, table.laned, !headerOpen, r.hasNumbers, r.name.isEmpty,
               let name = table.columns.first(where: { $0.kind == .name }), name.exact, let end = row.tokens.first?.box {
                let height = row.tokens.map(\.box.height).sorted()[row.tokens.count / 2]
                let right = table.columns.map(\.minX).filter { $0 > name.minX + height }.min() ?? name.maxX
                let middle = skew.follow(end.midX, end.midY, to: name.minX)
                cell = CGRect(x: name.minX - height * 0.05, y: middle - height * 0.6, width: max(right - name.minX - height * 0.3, height), height: height * 1.2)
                page.nameHoles.append(cell!)
            }
            // 品名のますが上の行と結合されていれば、同じ品名の続き
            if let table, !headerOpen, r.hasNumbers, r.name.isEmpty, table.columns.contains(where: { $0.kind == .name }),
               let above = current?.name ?? page.records.last?.name, !above.isEmpty {
                // 同じ行の寸法が、少しずれた位置でもう一度読まれたもの
                if let c = current, c.sameSize(r), r.quantity == nil || r.quantity == c.quantity,
                   abs(r.box.midY - c.box.midY) < 0.6 * max(c.box.height, r.box.height) { continue }
                // 品名が数字より少し上に書かれていて、別の行に分かれたとき
                if let c = current, c.inTable, !c.hasNumbers, r.box.midY - c.box.midY < 2 * max(c.box.height, r.box.height) {
                    current = P.join(c, r)
                    continue
                }
                r.name = above
                r.inherited = cell
                r.check.insert(.name)
            }
            // 行番号だけが印刷された空の行
            if table != nil, !r.hasNumbers, Rx("^\\d{0,3}$").hits(r.name) { continue }
            // 読みきれなかった見出しの行
            if table != nil, Rx("^no\\.?$").hits(r.name) { continue }
            guard r.hasNumbers || !r.name.isEmpty else {
                if row.text.contains(where: \.isLetter) || row.text.contains(where: \.isNumber) { page.skipped.append(row.box) }
                continue
            }
            // 1つの荷物が何行かに分けて書かれていれば、つなげる
            if let c = current, table == nil, P.canJoin(c, r) {
                current = P.join(c, r)
            } else {
                flush()
                current = r
            }
        }
        flush()

        if let pageUnit {
            for i in page.records.indices where page.records[i].lengthUnit == nil && page.records[i].hasSize {
                page.records[i].lengthUnit = pageUnit
            }
        }
        if grid != nil { P.gatherNames(&page.records) }
        P.removeRowNumbers(&page.records)
        // 20mを超える荷物はないので、「m」は「cm」などの読み違い。単位は数字の大きさから推測し直す
        for i in page.records.indices where page.records[i].lengthUnit == .m {
            let r = page.records[i]
            if [r.length, r.width, r.height].contains(where: { ($0 ?? 0) > 20 }) { page.records[i].lengthUnit = nil }
        }
        // 円柱は直径と高さだけを使う
        for i in page.records.indices where page.records[i].cylinder { page.records[i].width = nil }
        return page
    }

    /// 表の行で寸法が欠けていれば、寸法と個数の欄がある場所を返す
    private static func hole(in r: ScanRecord, row: Row, header: Header, skew: Skew) -> CGRect? {
        let sides = header.columns.filter { [.length, .width, .height].contains($0.kind) }
        guard r.hasNumbers || r.name.contains(where: \.isLetter), let last = row.tokens.first?.box else { return nil }
        let quantity = header.columns.first { $0.kind == .quantity }
        if header.inferred || (header.laned && !header.tally && sides.count < 2), let quantity, r.quantity == nil {
            let height = row.tokens.map(\.box.height).sorted()[row.tokens.count / 2]
            let middle = skew.follow(last.midX, last.midY, to: (quantity.minX + quantity.maxX) / 2)
            return CGRect(x: quantity.minX - height * 3, y: middle - height * 0.75, width: quantity.maxX - quantity.minX + height * 6, height: height * 1.5)
        }
        guard sides.count >= 2 else { return nil }
        let noCount = r.quantity == nil && quantity != nil
        guard r.length == nil || r.width == nil || r.height == nil || noCount else { return nil }
        let columns = sides + (noCount ? [quantity!] : [])
        let height = row.tokens.map(\.box.height).sorted()[row.tokens.count / 2]
        // 数字は右寄せのことが多く見出しより外へはみ出すので、欄の幅の半分ほど広めに取る
        let centers = sides.map { ($0.minX + $0.maxX) / 2 }.sorted()
        let margin = max(height, (centers.last! - centers.first!) / CGFloat(centers.count - 1) * 0.6)
        let from = columns.map(\.minX).min()! - margin, to = columns.map(\.maxX).max()! + margin
        let middle = skew.follow(last.midX, last.midY, to: (from + to) / 2)
        return CGRect(x: from, y: middle - height * 0.75, width: to - from, height: height * 1.5)
    }

    /// 品名がますの中で2段に書かれていると、数字のない行に分かれる。行の間隔の半分より近ければ、その荷物の品名に足す
    private static func gatherNames(_ records: inout [ScanRecord]) {
        let levels = records.filter(\.hasNumbers).map(\.level).sorted()
        let gaps = zip(levels, levels.dropFirst()).map { $1 - $0 }.sorted()
        guard gaps.count >= 3 else { return }
        let pitch = gaps[gaps.count / 2]
        for i in records.indices.reversed() where !records[i].hasNumbers && records[i].inTable {
            let part = records[i]
            guard let j = records.indices.filter({ records[$0].hasNumbers }).min(by: { abs(records[$0].level - part.level) < abs(records[$1].level - part.level) }),
                  abs(records[j].level - part.level) < 0.45 * pitch else { continue }
            if records[j].name != part.name {
                records[j].name = (part.level < records[j].level ? [part.name, records[j].name] : [records[j].name, part.name])
                    .filter { !$0.isEmpty }.joined(separator: " ")
            }
            records[j].box = records[j].box.union(part.box)
            records.remove(at: i)
        }
    }

    private static func canJoin(_ a: ScanRecord, _ b: ScanRecord) -> Bool {
        if !b.hasNumbers { return false }                       // 名前だけの行は次の荷物の始まり
        if !b.name.isEmpty { return a.name.isEmpty && !a.hasNumbers }
        return !(a.length != nil && b.length != nil) && !(a.width != nil && b.width != nil)
            && !(a.height != nil && b.height != nil)
            && !(a.weight != nil && b.weight != nil) && !(a.quantity != nil && b.quantity != nil)
    }

    private static func join(_ a: ScanRecord, _ b: ScanRecord) -> ScanRecord {
        var r = a
        if r.name.isEmpty { r.name = b.name }
        r.cylinder = a.cylinder || b.cylinder
        r.length = a.length ?? b.length
        r.width = a.width ?? b.width
        r.height = a.height ?? b.height
        r.weight = a.weight ?? b.weight
        r.quantity = a.quantity ?? b.quantity
        r.lengthUnit = a.lengthUnit ?? b.lengthUnit
        r.weightUnit = a.weightUnit ?? b.weightUnit
        r.check.formUnion(b.check)
        r.box = a.box.union(b.box)
        return r
    }

    /// 単位が書かれていない寸法の単位を、数字の大きさから推測する
    static func guessUnit(_ records: [ScanRecord], imperial: Bool) -> InputUnit {
        if imperial { return .inch }
        let sizes = records.filter { $0.lengthUnit == nil }
            .compactMap { [$0.length, $0.width, $0.height].compactMap { $0 }.max() }.sorted()
        guard !sizes.isEmpty else { return .mm }
        let middle = sizes[sizes.count / 2]
        return middle < 10 ? .m : middle < 200 ? .cm : .mm
    }
}
