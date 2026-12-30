import Foundation
import CoreGraphics
import ImageIO
import CoreImage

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
                    let t = ScanToken(text: w, box: CGRect(x: x, y: y, width: CGFloat(w.count) * 20, height: 30))
                    x += CGFloat(w.count + 1) * 20
                    return t
                })
            }
        }
        var x: CGFloat = 20
        let tokens = s.split(whereSeparator: \.isWhitespace).map(String.init).map { w -> ScanToken in
            let t = ScanToken(text: w, box: CGRect(x: x, y: y, width: CGFloat(w.count) * 20, height: 30))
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
check("読み違いの補正", ["ドラム缶 中585X880mm 200kg 6本", "樽 $ 585 x 880 mm 200 kg 6 pes", "箱 1100x 800x 750mm 12. 5kg 3 pcs", "棚 90×45×180cm 48,5 kg 2台"],
      ["ドラム缶|円|585x-x880mm|200kg|6", "樽|円|585x-x880mm|200kg|6", "箱|箱|1100x800x750mm|12.5kg|3", "棚|箱|90x45x180cm|48.5kg|2"])
check("小数の行番号と間違えない", ["12. 箱 400×300×300mm 10kg 2個"], ["箱|箱|400x300x300mm|10kg|2"])
check("調査表", ["¦¦寸 法 (単位cm)¦¦¦", "物 品 名¦数量¦¦¦¦備 考", "¦¦幅(W)¦奥(D)¦高(H)¦", "1スチール両袖机¦¦140¦70¦70¦", "2ロッカー (4人用)¦¦90¦45¦180¦", "3書庫 (H90cm)¦¦90¦45¦90¦", "4ラック (W180*H180cm)¦¦180¦50¦180¦", "5パソコン¦正正T¦50¦50¦45¦", "6モニター¦正¦50¦30¦100¦", "7金庫¦¦¦¦¦", "8¦¦¦¦¦"],
      ["スチール両袖机|箱|140x70x70cm|-?|-", "ロッカー (4人用)|箱|90x45x180cm|-?|-", "書庫 (H90cm)|箱|90x45x90cm|-?|-", "ラック (W180×H180cm)|箱|180x50x180cm|-?|-", "パソコン|箱|50x50x45cm|-?|12", "モニター|箱|50x30x100cm|-?|5", "金庫|箱|-x-x-?|-?|-"])
check("幅しか見出しを読めない調査表", ["物品名¦数量¦幅(W)¦¦¦備考", "机¦¦140¦70¦75¦", "棚¦3¦90¦45¦180¦"], ["机|箱|140x70x75?|-?|-", "棚|箱|90x45x180?|-?|3"])
check("離れて書かれた単位", ["¦寸 法 (単位 c m)¦¦", "品名¦幅¦奥行¦高さ", "机¦140¦70¦75"], ["机|箱|140x70x75cm|-?|-"])
check("名前の頭の数字は残す", ["品名¦幅¦奥行¦高さ¦数量", "2段ベッド¦100¦200¦160¦1", "4人用机¦120¦80¦70¦2"], ["2段ベッド|箱|100x200x160?|-?|1", "4人用机|箱|120x80x70?|-?|2"])
check("見出しの幅を読み落とした表", ["品名¦長さ¦¦高さ¦重さ(kg)¦数量", "ポンプ¦620¦480¦550¦48.5¦3"], ["ポンプ|箱|620x480x550?|48.5kg|3"])
check("見出しの長さを読み落とした表", ["品名¦¦幅¦高さ¦重さ(kg)¦数量", "ポンプ¦620¦480¦550¦48.5¦3"], ["ポンプ|箱|620x480x550?|48.5kg|3"])
check("見出しの高さを読み落とした表", ["品名¦長さ¦幅¦¦数量", "ポンプ¦620¦480¦550¦3"], ["ポンプ|箱|620x480x550?|-?|3"])
check("幅と奥行はどの書き方でも紙の順", ["箱A 880×380×1790mm 5台", "箱B 幅880 奥行380 高さ1790 5台", "箱C W880×D380×H1790 5台", "箱D 幅880 長さ380 高さ1790 5台"],
      ["箱A|箱|880x380x1790mm|-?|5", "箱B|箱|880x380x1790?|-?|5", "箱C|箱|880x380x1790?|-?|5", "箱D|箱|380x880x1790?|-?|5"])
check("長さと書いてある表", ["品名¦幅¦長さ¦高さ¦数量", "机¦700¦1200¦720¦1"], ["机|箱|1200x700x720?|-?|1"])
check("部屋ごとの表", ["【 A棟/1F 】ホール", "NO.¦品目¦数量¦幅¦奥行¦高さ", "1¦机¦1¦1980¦1000¦700", "2¦椅子¦6", "【 A棟/1F 】倉庫", "NO.¦品目¦数量¦幅¦奥行¦高さ", "3¦棚¦3¦880¦300¦1800"],
      ["机|箱|1980x1000x700?|-?|1", "椅子|箱|-x-x-?|-?|6", "棚|箱|880x300x1800?|-?|3"])
check("行先が個室の表", ["NO.¦品目¦数量¦幅¦奥行¦高さ¦備考¦行先NO", "40¦ソファ(3人掛け)¦1¦1800¦800¦750¦¦個室1", "46¦TEL台¦2¦450¦350¦700¦天板:木¦個室1"],
      ["ソファ(3人掛け)|箱|1800x800x750?|-?|1", "TEL台|箱|450x350x700?|-?|2"])
check("個室A", ["品目¦数量¦幅¦奥行¦高さ", "ソファ¦1¦1800¦800¦750"], ["ソファ|箱|1800x800x750?|-?|1"])
check("個室B", ["NO.¦品目¦数量¦幅¦奥行¦高さ", "40¦ソファ¦1¦1800¦800¦750"], ["ソファ|箱|1800x800x750?|-?|1"])
check("個室C", ["品目¦数量¦幅¦奥行¦高さ¦備考", "ソファ¦1¦1800¦800¦750¦赤"], ["ソファ|箱|1800x800x750?|-?|1"])
check("個室D", ["品目¦数量¦幅¦奥行¦高さ¦¦行先NO", "ソファ¦1¦1800¦800¦750¦¦個室1"], ["ソファ|箱|1800x800x750?|-?|1"])
check("個室E", ["NO.¦品目¦数量¦幅¦奥行¦高さ¦備考¦行先NO", "40¦ソファ¦1¦1800¦800¦750¦¦個室1"], ["ソファ|箱|1800x800x750?|-?|1"])
check("個室F", ["品目¦数量¦幅¦奥行¦高さ¦備考", "ソファ¦1¦1800¦800¦750¦", "机¦1¦1800¦800¦750¦赤"], ["ソファ|箱|1800x800x750?|-?|1", "机|箱|1800x800x750?|-?|1"])
check("個室G", ["NO.¦品目¦数量¦幅¦奥行¦高さ¦備考", "40¦ソファ¦1¦1800¦800¦750¦赤"], ["ソファ|箱|1800x800x750?|-?|1"])
check("個室H", ["NO.¦品目¦数量¦幅¦奥行¦高さ¦¦行先NO", "40¦ソファ¦1¦1800¦800¦750¦¦個室1"], ["ソファ|箱|1800x800x750?|-?|1"])
check("見出しがHだけ読めた表", ["No.¦項目¦¦¦H¦数量¦備考", "1¦机¦37¦25¦3¦40¦室", "2¦棚¦9¦34¦33¦4¦室", "5¦モニタ¦100¦71¦¦1¦室"], ["机|箱|37x25x3?|-?|40", "棚|箱|9x34x33?|-?|4", "モニタ|箱|100x71x-?|-?|1"])
check("見出しのない表", ["両袖机¦1¦部長室¦W160×D85×H72", "ロッカー¦2部長室¦¦W60×D45×H180", "椅子¦12¦部長室¦部長椅子1・折り畳み椅子3", "ホワイトボード¦1¦部長室¦W180×H90", "テレビ台(W70×D50×H50)¦1¦部長室¦", "書棚(790×D45×H180)¦3¦部長室¦施工含む", "時計¦1¦部長室¦"],
      ["両袖机|箱|160x85x72?|-?|1", "ロッカー|箱|60x45x180?|-?|2", "椅子|箱|-x-x-?|-?|12", "ホワイトボード|箱|180x-x90?|-?|1", "テレビ台|箱|70x50x50?|-?|1", "書棚|箱|90x45x180?|-?|3", "時計|箱|-x-x-?|-?|1"])
check("数量と高さと重量の見出しを読み落とした表", ["番号¦品名¦敷丑¦搬入先¦W¦D¦¦亜丑¦備考", "1¦清浄機¦1¦AND CROSS¦30¦30¦70¦30", "2¦複写機¦1¦本部庁舎¦60¦60¦120¦80", "3¦机、12×7¦4¦本部庁舎¦60¦60¦80¦5", "4¦収納家具¦1¦本部庁舎¦90¦0¦110¦15"],
      ["清浄機|箱|30x30x70?|-?|1", "複写機|箱|60x60x120?|-?|1", "机、12×7|箱|60x60x80?|-?|4", "収納家具|箱|90x-x110?|-?|1"])
check("配置場所のある表", ["No.¦物品配置場所¦記号¦品名¦梱包の有無¦¦奥行¦高さ¦", "1¦¦A¦ホワイトボード¦¦90¦67¦2¦1", "2¦¦B¦受付机¦段¦60¦40¦160¦2", "3¦2階¦C¦椅子¦ボ¦45¦50¦90¦14", "4¦執務室¦D¦PC¦ー¦¦¦¦1", "※段ボール箱 120サイズは目安"],
      ["ホワイトボード|箱|90x67x2?|-?|1", "受付机|箱|60x40x160?|-?|2", "椅子|箱|45x50x90?|-?|14", "PC|箱|-x-x-?|-?|1"])
check("品名の見出しを読み落とした表", ["NO.¦¦数量¦幅¦奥行¦高さ¦備考", "1¦机¦2¦1800¦800¦700¦木製", "2¦棚¦3¦900¦450¦1800¦白"], ["机|箱|1800x800x700?|-?|2", "棚|箱|900x450x1800?|-?|3"])
check("品名が結合された表", ["¦¦外寸(cm)", "No.¦項目¦¦¦¦数量¦備考¦行先NO", "¦¦W¦D¦H", "3¦PCディスプレイ¦40¦18¦40¦10¦¦電算室", "4¦¦38¦16¦34¦3¦¦電算室", "5¦65インチモニタ¦100¦71¦¦1¦¦控室"],
      ["PCディスプレイ|箱|40x18x40cm|-?|10", "PCディスプレイ|箱|38x16x34cm|-?|3", "65インチモニタ|箱|100x71x-cm|-?|1"])
print("失敗 \(failed) 件\n")


func dump(_ image: CGImage) throws {
    for l in try ScanReader.lines(in: image, japanese: true, correction: false).sorted(by: { $0.tokens[0].box.midY < $1.tokens[0].box.midY }) {
        print("   " + (l.stacked ? "縦 " : "") + l.tokens.map { "[\($0.text)]\(Int($0.box.minX))-\(Int($0.box.maxX)),\(Int($0.box.midY))" }.joined(separator: " "))
    }
}
for path in CommandLine.arguments.dropFirst() where !path.hasPrefix("--") {
    guard let src = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { continue }
    print("== \((path as NSString).lastPathComponent)")
    let photo = path.contains("/p")
    let began = Date()
    let read = try photo ? ScanReader.readPhoto(image) : (image, ScanReader.read(image))
    let page = read.1
    if path.contains("office") || path.contains("osaka") { try dump(read.0) }
    print("  時間 \(Int(Date().timeIntervalSince(began) * 1000))ms")
    if photo {
        print("  補正後 \(read.0.width)x\(read.0.height) 元 \(image.width)x\(image.height) 傾き \(try ScanReader.read(image).angle)")
        let raw = try ScanReader.read(image)
        for r in try ScanReader.read(image).records { print("  補正なし: \(line(r))") }
    }
    for r in page.records { print(" → \(line(r))  要確認:\(r.check.map { "\($0)" }.sorted())") }
    print("   除外 \(page.skipped.count)行  推測単位 \(CargoSheetParser.guessUnit(page.records, imperial: false).rawValue)")
}
