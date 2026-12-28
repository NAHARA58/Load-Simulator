import Foundation
import CoreGraphics
import ImageIO

func tr(_ ja: String, _ en: String) -> String { ja }

func show(_ v: Double?) -> String { v.map { $0 == $0.rounded() ? String(Int($0)) : String($0) } ?? "-" }
func line(_ r: ScanRecord) -> String {
    "\(r.name)|\(r.cylinder ? "円" : "箱")|\(show(r.length))x\(show(r.width))x\(show(r.height))\(r.lengthUnit?.rawValue ?? "?")|\(show(r.weight))\(r.weightUnit?.rawValue ?? "?")|\(show(r.quantity))"
}

// 文字だけの試験。| で区切ると表のように位置をそろえる
var failed = 0
func check(_ title: String, _ text: [String], _ expected: [String], skipped: Int? = nil) {
    let lines: [ScanLine] = text.enumerated().flatMap { i, s -> [ScanLine] in
        let y = CGFloat(i) * 60 + 20
        if s.contains("¦") {
            return s.components(separatedBy: "¦").enumerated().compactMap { c, cell in
                let words = cell.split(separator: " ").map(String.init)
                guard !words.isEmpty else { return nil }
                var x = CGFloat(c) * 300 + 20
                return ScanLine(tokens: words.map { w in
                    let t = ScanToken(text: w, box: CGRect(x: x, y: y, width: CGFloat(w.count) * 20, height: 30), confidence: 1)
                    x += CGFloat(w.count + 1) * 20
                    return t
                })
            }
        }
        var x: CGFloat = 20
        let tokens = s.split(whereSeparator: \.isWhitespace).map(String.init).map { w -> ScanToken in
            let t = ScanToken(text: w, box: CGRect(x: x, y: y, width: CGFloat(w.count) * 20, height: 30), confidence: 1)
            x += CGFloat(w.count + 1) * 20
            return t
        }
        return tokens.isEmpty ? [] : [ScanLine(tokens: tokens)]
    }
    let page = CargoSheetParser().parse(lines)
    let got = page.records.map(line)
    let ok = got == expected && (skipped == nil || skipped == page.skipped.count)
    if !ok { failed += 1 }
    print("\(ok ? "OK  " : "NG  ")\(title)")
    if !ok { print("   got: \(got) skipped \(page.skipped.count)\n   exp: \(expected)") }
}

check("単位つきの行", ["出荷リスト 12/28", "段ボールA 400×300×300mm 10kg 20個", "木箱 1,100x800x750 mm 85.5kg 4箱"],
      ["段ボールA|箱|400x300x300mm|10kg|20", "木箱|箱|1100x800x750mm|85.5kg|4"], skipped: 1)
check("全角", ["箱Ｂ　４００＊３００＊２５０　１２ｋｇ　×１０"], ["箱B|箱|400x300x250?|12kg|10"])
check("円柱", ["ドラム缶 200L φ585×880 200kg 6本", "パイプ 直径100 長さ4000 30kg 12本", "ドラム 460×670 100kg 2本"],
      ["ドラム缶 200L|円|585x-x880?|200kg|6", "パイプ|円|100x-x4000?|30kg|12", "ドラム|円|460x-x670?|100kg|2"])
check("見出し語つきの寸法", ["A箱 長さ400 幅300 高さ200 重さ10kg 数量5", "B箱 L40 W30 H20cm 8kg 3個", "C箱 W400×D300×H200mm 8kg 3個", "D H200×W400×L300 8kg 3個"],
      ["A箱|箱|400x300x200?|10kg|5", "B箱|箱|40x30x20cm|8kg|3", "C箱|箱|400x300x200mm|8kg|3", "D|箱|400x300x200?|8kg|3"])
check("縦に並べた書き方", ["品名：発電機", "寸法：1200×700×900 mm", "重量：320kg", "数量：2台", "品名：コンプレッサー", "寸法：900×600×800 mm", "重量：150kg", "数量：1台"],
      ["発電機|箱|1200x700x900mm|320kg|2", "コンプレッサー|箱|900x600x800mm|150kg|1"])
check("単位も見出しもない", ["ボルト箱 350 250 200 50 18.5", "パネル 1800 900 120 32.5 12"],
      ["ボルト箱|箱|350x250x200?|18.5?|50", "パネル|箱|1800x900x120?|32.5?|12"])
check("行番号", ["1. 机 120×70×72cm 35kg 4台", "② 椅子 55×55×85cm 6kg 16脚", "3 書庫 90×45×180cm 60kg 2台"],
      ["机|箱|120x70x72cm|35kg|4", "椅子|箱|55x55x85cm|6kg|16", "書庫|箱|90x45x180cm|60kg|2"])
check("名前の数字", ["段ボール 60サイズ 250×200×150mm 2kg 10個", "M12ボルト 300×200×150mm 25kg 10箱", "フレコンバッグ 1t用 φ1000×1000mm 1t 3袋"],
      ["段ボール 60サイズ|箱|250x200x150mm|2kg|10", "M12ボルト|箱|300x200x150mm|25kg|10", "フレコンバッグ 1t用|円|1000x-x1000mm|1t|3"])
check("表", ["品名¦長さ(cm)¦幅¦高さ¦重さ(kg)¦数量¦備考", "机¦120¦70¦72¦35¦4¦3F", "椅子¦55¦55¦85¦6¦16¦", "棚¦90¦45¦¦60¦2¦", "合計¦¦¦¦¦22¦"],
      ["机|箱|120x70x72cm|35kg|4", "椅子|箱|55x55x85cm|6kg|16", "棚|箱|90x45x-cm|60kg|2"], skipped: 1)
check("寸法欄が1つの表と総重量", ["No¦品名¦寸法(mm)¦数量¦総重量(kg)", "1¦制御盤¦1200×600×1800¦2¦420", "2¦カバー¦900 900 450¦10¦80"],
      ["制御盤|箱|1200x600x1800mm|210kg|2", "カバー|箱|900x900x450mm|8kg|10"])
check("2段の見出し", ["品名¦寸法(mm)¦¦¦重量¦数量", "¦長さ¦幅¦高さ¦¦", "机¦1200¦700¦720¦35¦4"],
      ["机|箱|1200x700x720mm|35?|4"])
check("高さが先の寸法欄", ["品名¦高さ×幅×奥行¦重量¦数量", "棚¦1800×900×450¦60kg¦2"], ["棚|箱|900x450x1800?|60kg|2"])
check("単価の合計", ["箱 400×300×300mm @10kg 20個 200kg"], ["箱|箱|400x300x300mm|10kg|20"])
check("単位の但し書き", ["単位：cm", "箱 40×30×30 10kg 2個"], ["箱|箱|40x30x30cm|10kg|2"])
check("読めない所がある", ["箱A 400×300 10kg 2個", "箱B 400×300×200mm 5個"], ["箱A|箱|400x300x-?|10kg|2", "箱B|箱|400x300x200mm|-?|5"])
check("ヤードポンド", ["Crate 48 x 40 x 36 in 120 lbs 4 pcs", "Item 2 12x10x8in 5lb x20"],
      ["Crate|箱|48x40x36in|120lb|4", "Item 2|箱|12x10x8in|5lb|20"])
check("メートル", ["パレット品 1.2m×1.0m×1.1m 500kg 2個"], ["パレット品|箱|1.2x1x1.1m|500kg|2"])
check("関係ない行", ["札幌倉庫 御中", "TEL 011-123-4567", "2026年12月28日", "4tトラック 積込", "箱 400×300×300mm 10kg 20個"],
      ["箱|箱|400x300x300mm|10kg|20"])
check("同上", ["木箱 400×300×300mm 10kg 2個", "〃 500×300×300mm 12kg 1個"], ["木箱|箱|400x300x300mm|10kg|2", "木箱|箱|500x300x300mm|12kg|1"])
print("失敗 \(failed) 件\n")


import Vision
func variant(_ image: CGImage, _ langs: [String], _ fix: Bool, _ scale: CGFloat) -> [ScanLine] {
    var img = image
    if scale != 1 {
        let w = Int(CGFloat(image.width) * scale), h = Int(CGFloat(image.height) * scale)
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.interpolationQuality = .high
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h)); img = c.makeImage()!
    }
    let r = VNRecognizeTextRequest(); r.recognitionLanguages = langs; r.usesLanguageCorrection = fix
    try! VNImageRequestHandler(cgImage: img).perform([r])
    return (r.results ?? []).map { o in
        let b = o.boundingBox
        let t = o.topCandidates(1)[0]
        return ScanLine(tokens: t.string.split(separator: " ").map { ScanToken(text: String($0), box: CGRect(x: b.minX * CGFloat(img.width), y: (1 - b.maxY) * CGFloat(img.height), width: b.width * CGFloat(img.width), height: b.height * CGFloat(img.height)), confidence: t.confidence) })
    }
}
for path in CommandLine.arguments.dropFirst() {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { continue }
    print("== \((path as NSString).lastPathComponent)")
    let page = CargoSheetParser().parse(try ScanReader.lines(in: image))
    for r in page.records { print(" → \(line(r))  要確認:\(r.check.map { "\($0)" }.sorted())") }
    print("   除外 \(page.skipped.count)行")
    for (n, l, f, sc) in [("ja+en fix", ["ja-JP","en-US"], true, 1.0), ("en+ja", ["en-US","ja-JP"], false, 1.0), ("en", ["en-US"], false, 1.0), ("ja x0.6", ["ja-JP","en-US"], false, 0.6), ("ja x1.5", ["ja-JP","en-US"], false, 1.5)] as [(String,[String],Bool,CGFloat)] {
        let t = Date(); let v = variant(image, l, f, sc)
        print("  [\(n)] \(Int(Date().timeIntervalSince(t)*1000))ms " + v.map { $0.tokens.map(\.text).joined(separator: "␣") }.joined(separator: " / "))
    }
    if path.contains("c_nounit") {
        let r = VNRecognizeTextRequest(); r.recognitionLanguages = ["ja-JP","en-US"]; r.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: image).perform([r])
        for o in r.results ?? [] { let c = o.topCandidates(1)[0]; let s = c.string
            print("  char: " + s.indices.map { i in let b = try? c.boundingBox(for: i..<s.index(after: i))?.boundingBox; return "\(s[i])\(Int((b?.minX ?? 0) * CGFloat(image.width)))-\(Int((b?.maxX ?? 0) * CGFloat(image.width)))" }.joined(separator: " "))
            print("  alt: " + o.topCandidates(4).map(\.string).joined(separator: " // "))
        }
    }
}
