import Foundation
import SwiftUI

// MARK: - 言語

/// 表示言語（自動＝iPhone の言語設定に合わせる）
enum Lang {
    static var setting: String { UserDefaults.standard.string(forKey: "lang") ?? "auto" }
    static var isJa: Bool {
        switch setting {
        case "ja": return true
        case "en": return false
        default: return (Locale.preferredLanguages.first ?? "en").hasPrefix("ja")
        }
    }
}

/// 日本語と英語を並べて書き、表示言語に合わせて片方を返す
func tr(_ ja: String, _ en: String) -> String { Lang.isJa ? ja : en }

// MARK: - 入れ物

enum ContainerCategory: String, Codable, CaseIterable, Identifiable {
    case pallet, truck, seaContainer, jrContainer, overseasTrailer, custom
    var id: String { rawValue }
    var label: String {
        switch self {
        case .pallet: return tr("パレット", "Pallets")
        case .truck: return tr("トラック（日本）", "Trucks (Japan)")
        case .seaContainer: return tr("海上コンテナ", "Shipping containers")
        case .jrContainer: return tr("JRコンテナ", "JR rail containers")
        case .overseasTrailer: return tr("海外トレーラー", "Overseas trailers")
        case .custom: return tr("フリー（自分で設定）", "Custom")
        }
    }
    var icon: String {
        switch self {
        case .pallet: return "square.grid.3x3.bottomhalf.filled"
        case .truck: return "truck.box"
        case .seaContainer: return "shippingbox"
        case .jrContainer: return "tram"
        case .overseasTrailer: return "box.truck"
        case .custom: return "slider.horizontal.3"
        }
    }
}

/// ホーム画面で選ぶ大きな分類
enum TransportGroup: String, CaseIterable, Identifiable {
    case truck, container, pallet, free
    var id: String { rawValue }
    var label: String {
        switch self {
        case .truck: return tr("トラック", "Truck")
        case .container: return tr("コンテナ", "Container")
        case .pallet: return tr("パレット", "Pallet")
        case .free: return tr("フリー", "Custom")
        }
    }
    var icon: String {
        switch self {
        case .truck: return "box.truck.fill"
        case .container: return "shippingbox.and.arrow.backward.fill"
        case .pallet: return "square.grid.3x3.bottomhalf.filled"
        case .free: return "cube.transparent"
        }
    }
    var categories: [ContainerCategory] {
        switch self {
        case .truck: return [.truck, .overseasTrailer]
        case .container: return [.seaContainer, .jrContainer]
        case .pallet: return [.pallet]
        case .free: return [.custom]
        }
    }
    static func of(_ c: ContainerCategory) -> TransportGroup {
        allCases.first { $0.categories.contains(c) } ?? .truck
    }
}

/// 寸法の確かさ
enum Accuracy: String, Codable {
    case standard  // 規格値
    case typical   // 代表値（メーカー・個体で差がある）
    case average   // 一般的な平均値（目安）
    case user      // 自分で設定

    var label: String {
        switch self {
        case .standard: return tr("規格値", "Standard")
        case .typical: return tr("代表値", "Typical")
        case .average: return tr("平均値（目安）", "Average (estimate)")
        case .user: return tr("自分で設定", "Custom")
        }
    }
    var color: Color {
        switch self {
        case .standard: return .green
        case .typical: return .blue
        case .average: return .orange
        case .user: return .gray
        }
    }
}

/// 入れ物 1 種類。寸法はすべて内寸（mm）、重さは kg
struct ContainerSpec: Codable, Equatable, Identifiable {
    var id: String
    var category: ContainerCategory
    var nameJa: String
    var nameEn: String
    /// 奥行き（長さ）・幅・高さ。パレットは平面寸法と積み付け高さの上限
    var lengthMM: Double
    var widthMM: Double
    var heightMM: Double
    var maxLoadKg: Double
    var accuracy: Accuracy
    /// パレットの厚み（表示用）。0 ならパレットではない
    var deckMM: Double = 0
    /// 屋根・壁のない荷台（平ボディ・パレット）
    var openTop = false
    var noteJa = ""
    var noteEn = ""
    /// プリセットの数値を自分で変えた
    var edited = false

    /// 規定値（カタログの値）と寸法・積載重量が違うか
    func differs(from c: ContainerSpec) -> Bool {
        abs(lengthMM - c.lengthMM) > 0.5 || abs(widthMM - c.widthMM) > 0.5
            || abs(heightMM - c.heightMM) > 0.5 || abs(maxLoadKg - c.maxLoadKg) > 0.5
    }

    var name: String { tr(nameJa, nameEn) }
    var note: String {
        if category == .pallet, DisplayUnits.imperial,
           let preset = Catalog.containers.first(where: { $0.id == id }) {
            let height = Fmt.length(preset.heightMM)
            let load = Fmt.kg(preset.maxLoadKg)
            return tr("平面寸法は規格値です。積み付け高さ（初期値\(height)）と積載重量（初期値\(load)）は目安です。使用する設備に合わせて変更してください。",
                      "Footprint is standard. Adjust the default stack height (\(height)) and load (\(load)) to your equipment.")
        }
        return tr(noteJa, noteEn)
    }
    var volumeM3: Double { lengthMM * widthMM * heightMM / 1e9 }
    var sizeText: String {
        "\(Fmt.mm(lengthMM)) × \(Fmt.mm(widthMM)) × \(Fmt.mm(heightMM)) \(DisplayUnits.Quantity.length.symbol)"
    }
}

// MARK: - 荷物

/// 荷物の中身の形の1かたまり（荷物の左奥下の角からの位置、mm）
struct CargoPart: Codable, Equatable {
    var x, y, z, dx, dy, dz: Double
    var hue: Double
    var pattern: CargoPattern? = nil
    /// パレットの板（木の色で描く）
    var deck = false
    /// 以前の保存データでは未指定（箱）
    var cylinder: Bool? = nil
    var bulkBag: Bool? = nil
    var drum: Bool? = nil
    // 新しいパレットセットでは荷姿と回転前の寸法も保存する。
    var modelLabel: String? = nil
    var modelSize: SIMD3<Double>? = nil
    var quarterTurns: Int? = nil
    // 積付図に内訳を出すための、登録時の名前と1個の重さ（以前のデータでは未指定）
    var itemName: String? = nil
    var itemNameEdited: Bool? = nil
    var itemWeight: Double? = nil
    // バラしたときに元の荷物と同じ条件へ戻すための設定（以前のデータでは未指定）
    var itemTipping: Bool? = nil
    var itemStackable: Bool? = nil
}

enum CargoShape: String, Codable, CaseIterable, Identifiable {
    case box, cylinder
    var id: String { rawValue }
    var label: String { self == .box ? tr("四角柱", "Box") : tr("円柱", "Cylinder") }
}

/// 荷物 1 種類（同じものを quantity 個）
struct CargoType: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var shape: CargoShape = .box
    /// 四角柱：長さ・幅・高さ／円柱：直径（lengthMM を使う）・高さ
    var lengthMM: Double
    var widthMM: Double
    var heightMM: Double
    var weightKg: Double
    var quantity: Int = 1
    /// 横倒し（高さ方向を変える向き）を許可
    var allowTipping = false
    /// 上に他の荷物を積んでよい
    var stackable = true
    var hue: Double = Double.random(in: 0...1)
    var pattern: CargoPattern? = nil
    /// 「四角柱（フリー）」「円柱（フリー）」から作った荷物。形（四角柱／円柱）を変えられるのはこれだけ
    /// （以前のデータにはないので Optional）
    var custom: Bool? = nil
    /// パレットごと登録した荷物の中身の形（パレットの板と、上に積んだ荷物1個ずつ）。
    /// 表示だけに使い、積む計算は外形の箱で行う
    var parts: [CargoPart]? = nil

    // nil は旧データまたは既定名。利用者が編集した名前は言語を変えても保持する。
    var nameEdited: Bool? = nil
    var bulkBag: Bool? = nil
    var drum: Bool? = nil
    var isBulkBag: Bool {
        if let bulkBag { return bulkBag }
        // 旧版の標準フレコン。既存の積付位置と底面寸法が変わらない場合のみ。
        return parts == nil && custom != true && nameEdited != true &&
            lengthMM == widthMM && CargoLabel.byName[name] == .bulk
    }
    var packingShape: CargoShape { isBulkBag ? .cylinder : shape }

    /// 紙から取り込んだときに空欄だった項目（以前のデータにはないので Optional）。
    /// 重さは 0kg、個数は 1 個として扱う。サイズが空欄の荷物は、入力するまで積込みの計算に入れない
    enum Blank: String, Codable { case length, width, height, weight, quantity }
    var blanks: Set<Blank>? = nil
    func isBlank(_ b: Blank) -> Bool { blanks?.contains(b) ?? false }
    mutating func fill(_ filled: Blank...) {
        guard var left = blanks else { return }
        left.subtract(filled)
        blanks = left.isEmpty ? nil : left
    }
    var sizeBlank: Bool {
        isBlank(.length) || isBlank(.height) || (packingShape == .box && isBlank(.width))
    }
    /// 積込みの計算に入れる個数
    var loadableQuantity: Int { sizeBlank ? 0 : quantity }
    /// 「未入力：高さ・重さ」
    var blankText: String? {
        var names: [String] = []
        if isBlank(.length) { names.append(packingShape == .box ? tr("長さ", "length") : tr("直径", "diameter")) }
        if isBlank(.width), packingShape == .box { names.append(tr("幅", "width")) }
        if isBlank(.height) { names.append(tr("高さ", "height")) }
        if isBlank(.weight) { names.append(tr("重さ", "weight")) }
        if isBlank(.quantity) { names.append(tr("個数", "quantity")) }
        return names.isEmpty ? nil : tr("未入力：", "Blank: ") + names.joined(separator: tr("・", ", "))
    }

    // 名前を編集・複製しても元の荷姿を表示する。
    var iconLabel: String? = nil
    var isDrum: Bool { cargoLabel == .drum100 || cargoLabel == .drum200 }
    var cargoLabel: CargoLabel? {
        if let iconLabel { return CargoLabel.byName[iconLabel] }
        return nameEdited == true || custom == true || parts != nil ? nil : CargoLabel.byName[name]
    }

    var displayName: String {
        get {
            guard nameEdited != true, parts == nil else { return name }
            return CargoLabel.byName[name]?.localized ?? name
        }
        set {
            guard newValue != displayName else { return }
            if isBulkBag { bulkBag = true }
            iconLabel = cargoLabel?.names.en
            name = newValue
            nameEdited = true
        }
    }

    var diameterMM: Double { lengthMM }
    var color: Color { Color(hue: hue, saturation: 0.5, brightness: 0.9) }
    var uiColor: UIColor { UIColor(hue: hue, saturation: 0.5, brightness: 0.9, alpha: 1) }

    var sizeText: String {
        packingShape == .box
            ? "\(sizePart(lengthMM, .length)) × \(sizePart(widthMM, .width)) × \(sizePart(heightMM, .height)) \(DisplayUnits.Quantity.length.symbol)"
            : "φ\(sizePart(diameterMM, .length)) × \(sizePart(heightMM, .height)) \(DisplayUnits.Quantity.length.symbol)"
    }

    private func sizePart(_ v: Double, _ b: Blank) -> String { isBlank(b) ? "—" : Fmt.mm(v) }

    /// 1 個の体積（m³）。円柱は実際の体積
    var unitVolumeM3: Double {
        packingShape == .box
            ? lengthMM * widthMM * heightMM / 1e9
            : Double.pi * pow(diameterMM / 2, 2) * heightMM / 1e9
    }

    /// 置ける向き（x・y・z 方向の大きさ）
    var orientations: [SIMD3<Double>] {
        var out: [SIMD3<Double>] = []
        func add(_ v: SIMD3<Double>) { if !out.contains(v) { out.append(v) } }
        if packingShape == .cylinder {
            let d = diameterMM, h = heightMM
            add([d, d, h])
            if allowTipping { add([h, d, d]); add([d, h, d]) }
        } else {
            let l = lengthMM, w = widthMM, h = heightMM
            add([l, w, h]); add([w, l, h])
            if allowTipping {
                add([l, h, w]); add([h, l, w]); add([w, h, l]); add([h, w, l])
            }
        }
        return out
    }
}

/// 積んだ荷物 1 個（入れ物の内側の奥・左・床の角が原点、mm）
struct Placed: Codable, Identifiable, Equatable {
    var id = UUID()
    var typeID: UUID
    var x: Double
    var y: Double
    var z: Double
    var dx: Double
    var dy: Double
    var dz: Double
    /// 輸送機器の外に出してある（積付には数えない）
    var outside = false
    /// 外に出す前に積んであった位置（x, y, z, dx, dy, dz）。「戻す」で使う
    var home: [Double]? = nil
    // 自動配置後の手動回転。寸法から判別できない正方形や180°の向きも保存する。
    var quarterTurns: Int? = nil
    var homeTurns: Int? = nil
    var homeUnit: UUID? = nil

    mutating func turnRight() {
        swap(&dx, &dy)
        let count = ((quarterTurns ?? 0) + 1) % 4
        quarterTurns = count == 0 ? nil : count
    }

    var maxX: Double { x + dx }
    var maxY: Double { y + dy }
    var maxZ: Double { z + dz }

    /// 外に出した荷物を重力どおりに落とす（下に何もなければ床、あればその上に載る）
    static func dropOutside(_ items: [Placed]) -> [Placed] {
        var out = items
        let order = out.indices.filter { out[$0].outside }.sorted { out[$0].z < out[$1].z }
        var done: [Placed] = []
        for i in order {
            var c = out[i]
            var z = 0.0
            for p in done {
                let ox = min(c.maxX, p.maxX) - max(c.x, p.x)
                let oy = min(c.maxY, p.maxY) - max(c.y, p.y)
                if ox > 0.5 && oy > 0.5 { z = max(z, p.maxZ) }
            }
            c.z = z
            out[i] = c
            done.append(c)
        }
        return out
    }

    func overlaps(_ o: Placed, eps: Double = 0.5) -> Bool {
        x < o.maxX - eps && o.x < maxX - eps &&
        y < o.maxY - eps && o.y < maxY - eps &&
        z < o.maxZ - eps && o.z < maxZ - eps
    }
}

extension Placed {
    private enum Keys: String, CodingKey { case id, typeID, x, y, z, dx, dy, dz, outside, home, quarterTurns, homeTurns, homeUnit }
    // 以前に保存したデータ（outside がない）も読めるようにする
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(UUID.self, forKey: .id)
        typeID = try c.decode(UUID.self, forKey: .typeID)
        x = try c.decode(Double.self, forKey: .x)
        y = try c.decode(Double.self, forKey: .y)
        z = try c.decode(Double.self, forKey: .z)
        dx = try c.decode(Double.self, forKey: .dx)
        dy = try c.decode(Double.self, forKey: .dy)
        dz = try c.decode(Double.self, forKey: .dz)
        outside = try c.decodeIfPresent(Bool.self, forKey: .outside) ?? false
        home = try c.decodeIfPresent([Double].self, forKey: .home)
        quarterTurns = try c.decodeIfPresent(Int.self, forKey: .quarterTurns)
        homeTurns = try c.decodeIfPresent(Int.self, forKey: .homeTurns)
        homeUnit = try c.decodeIfPresent(UUID.self, forKey: .homeUnit)
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(id, forKey: .id); try c.encode(typeID, forKey: .typeID)
        try c.encode(x, forKey: .x); try c.encode(y, forKey: .y); try c.encode(z, forKey: .z)
        try c.encode(dx, forKey: .dx); try c.encode(dy, forKey: .dy); try c.encode(dz, forKey: .dz)
        try c.encode(outside, forKey: .outside)
        try c.encodeIfPresent(home, forKey: .home)
        try c.encodeIfPresent(quarterTurns, forKey: .quarterTurns)
        try c.encodeIfPresent(homeTurns, forKey: .homeTurns)
        try c.encodeIfPresent(homeUnit, forKey: .homeUnit)
    }
}

enum Fmt {
    static func mm(_ v: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = DisplayUnits.imperial ? 2 : 0
        let number = DisplayUnits.Quantity.length.display(v)
        return f.string(from: NSNumber(value: number)) ?? String(number)
    }
    static func length(_ v: Double) -> String {
        mm(v) + " " + DisplayUnits.Quantity.length.symbol
    }
    static func kg(_ v: Double) -> String {
        let unit = DisplayUnits.Quantity.weight
        let number = unit.display(v)
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = DisplayUnits.imperial ? 2 : (v < 100 ? 1 : 0)
        return (f.string(from: NSNumber(value: number)) ?? String(number)) + " " + unit.symbol
    }
    static func volume(_ v: Double) -> String {
        let unit = DisplayUnits.Quantity.volume
        return String(format: "%.2f", unit.display(v)) + " " + unit.symbol
    }
    /// 荷物1種類の容積。「容積 0.036 m³・計 4.32 m³」
    static func itemVolume(_ each: Double, quantity: Int?) -> String {
        let one = tr("容積 ", "Vol. ") + cargoVolume(each)
        guard let quantity else { return one }
        return one + tr("・計 ", " · total ") + cargoVolume(each * Double(quantity))
    }
    /// 荷物の容積。小さい荷物でも0にならないよう、小さいほど細かい位まで出す
    static func cargoVolume(_ v: Double) -> String {
        let unit = DisplayUnits.Quantity.volume
        let n = unit.display(v)
        let style = FloatingPointFormatStyle<Double>.number.rounded(rule: .toNearestOrAwayFromZero)
        let text = n < 0.01 ? n.formatted(style.precision(.significantDigits(1...2)))
                            : n.formatted(style.precision(.fractionLength(0...(n < 10 ? 3 : n < 100 ? 2 : 1))))
        return text + " " + unit.symbol
    }
    static func pct(_ v: Double) -> String { String(format: "%.1f%%", v * 100) }
}

// MARK: - 追加積込み（積みきれない荷物を入れた2台目以降）

struct LoadUnit: Codable, Identifiable, Equatable {
    var id = UUID()
    var container: ContainerSpec
    var placed: [Placed]
}

// MARK: - 積付計画（保存する単位）

@MainActor
final class PlanStore: ObservableObject {
    @Published var container: ContainerSpec {
        didSet { if container != oldValue { clearIfNeeded(old: oldValue); extras = []; save() } }
    }
    @Published var cargo: [CargoType] {
        didSet {
            // 荷物の数や大きさが変わったら、追加積込みはやり直し
            if cargo.map({ [$0.id.uuidString, "\($0.quantity)", "\($0.lengthMM)", "\($0.widthMM)", "\($0.heightMM)", "\($0.weightKg)"] })
                != oldValue.map({ [$0.id.uuidString, "\($0.quantity)", "\($0.lengthMM)", "\($0.widthMM)", "\($0.heightMM)", "\($0.weightKg)"] }) {
                extras = []
            }
            save()
        }
    }
    /// 追加積込み：積みきれない荷物を入れた2台目以降（3D画面で横に並べる）
    @Published var extras: [LoadUnit] = [] { didSet { save() } }
    @Published var placed: [Placed] { didSet { save() } }
    @Published var customContainer: ContainerSpec { didSet { save() } }

    private struct SaveData: Codable {
        var container: ContainerSpec
        var cargo: [CargoType]
        var placed: [Placed]
        var customContainer: ContainerSpec
        var extras: [LoadUnit]?
    }

    private static var url: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("plan.json")
    }

    init() {
        if let d = try? Data(contentsOf: Self.url), let s = try? JSONDecoder().decode(SaveData.self, from: d) {
            container = s.container
            cargo = s.cargo
            placed = s.placed
            customContainer = s.customContainer
            extras = s.extras ?? []
            customContainer.openTop = false
            if container.id == Catalog.customDefault.id { container.openTop = false }
            // 以前の不具合でマイナスや小さすぎる寸法になっていたら初期値に戻す
            func fixed(_ c: ContainerSpec) -> ContainerSpec {
                var c = c
                let d = Catalog.customDefault
                if !(c.lengthMM >= 100) { c.lengthMM = d.lengthMM }
                if !(c.widthMM >= 100) { c.widthMM = d.widthMM }
                if !(c.heightMM >= 100) { c.heightMM = d.heightMM }
                return c
            }
            container = fixed(container)
            // 以前の不具合で外に浮いたままの荷物を床（または下の荷物の上）に下ろす
            placed = Placed.dropOutside(placed)
            customContainer = fixed(customContainer)
            reuseEmptyUnits()
        } else {
            container = Catalog.containers.first { $0.id == "truck-4t-wing" } ?? Catalog.containers[0]
            cargo = [
                CargoType(name: CargoLabel.carton100.localized, lengthMM: 400, widthMM: 300, heightMM: 300,
                          weightKg: 10, quantity: 120, hue: 0.08),
                CargoType(name: CargoLabel.drum200.localized, shape: .cylinder, lengthMM: 585, widthMM: 585,
                          heightMM: 880, weightKg: 200, quantity: 4, stackable: false, hue: 0.6),
            ]
            placed = []
            customContainer = Catalog.customDefault
        }
    }

    /// 入れ物を別のものに替えたら積付をやり直す。同じ入れ物の寸法変更なら、はみ出した荷物だけ外す
    private func clearIfNeeded(old: ContainerSpec) {
        if container.id != old.id {
            placed = []
        } else {
            let c = container
            let kept = placed.filter { $0.outside || $0.x >= -0.5 && $0.y >= -0.5 && $0.maxX <= c.lengthMM + 0.5
                && $0.maxY <= c.widthMM + 0.5 && $0.maxZ <= c.heightMM + 0.5 }
            if kept.count != placed.count { placed = kept }
        }
    }

    private func save() {
        let s = SaveData(container: container, cargo: cargo, placed: placed, customContainer: customContainer, extras: extras)
        if let d = try? JSONEncoder().encode(s) { try? d.write(to: Self.url, options: .atomic) }
    }

    func type(_ id: UUID) -> CargoType? { cargo.first { $0.id == id } }

    // 集計
    /// 積込みの対象になる個数（サイズが空欄の荷物は除く）
    var totalCount: Int { cargo.reduce(0) { $0 + $1.loadableQuantity } }
    /// 一覧にある個数
    var listedCount: Int { cargo.reduce(0) { $0 + $1.quantity } }
    var sizeBlankNote: String? {
        let n = cargo.filter(\.sizeBlank).count
        return n == 0 ? nil : tr("サイズが未入力の荷物が\(n)種類あります。入力するまで、積込みの計算と3D表示に入りません。",
                                 "Items with blank sizes: \(n). They are left out of loading and 3D until you enter the size.")
    }
    /// 輸送機器の中に積んである荷物（外に出したものは除く）
    var inside: [Placed] { placed.filter { !$0.outside } }
    var outsideItems: [Placed] { placed.filter { $0.outside } }
    var placedWeight: Double { inside.reduce(0) { $0 + (type($1.typeID)?.weightKg ?? 0) } }
    var placedVolume: Double { inside.reduce(0) { $0 + (type($1.typeID)?.unitVolumeM3 ?? 0) } }

    // MARK: 戻す・進む

    struct Snapshot: Equatable {
        let container: ContainerSpec
        let cargo: [CargoType]
        let placed: [Placed]
        let extras: [LoadUnit]
        // パレットセットへ積み替えた場合だけ、積み替え後の荷物と一致すれば荷物一覧も戻す。
        var replacement: [CargoType]? = nil
    }
    var snapshot: Snapshot {
        Snapshot(container: container, cargo: cargo, placed: placed, extras: extras)
    }
    @Published private(set) var undoStack: [Snapshot] = []
    @Published private(set) var redoStack: [Snapshot] = []

    /// 変更の直前に呼ぶ（その時点の状態を「戻す」で戻れるように残す）
    func record(replacingCargoWith replacement: [CargoType]? = nil) {
        var previous = snapshot
        previous.replacement = replacement
        undoStack.append(previous)
        if undoStack.count > 50 { undoStack.removeFirst() }
        redoStack.removeAll()
    }
    func undo() {
        guard let s = undoStack.popLast() else { return }
        redoStack.append(inverse(of: s))
        apply(s)
    }
    func redo() {
        guard let s = redoStack.popLast() else { return }
        undoStack.append(inverse(of: s))
        apply(s)
    }
    /// 保存した積付状態を開く（元に戻す履歴は消す）
    func open(_ p: SavedPlan) {
        cargo = p.cargo
        if p.container.category == .custom { customContainer = p.container }
        container = p.container
        placed = p.placed
        extras = p.extras ?? []
        syncPlacedWithCargo()
        reuseEmptyUnits()
        undoStack.removeAll()
        redoStack.removeAll()
    }

    private func inverse(of s: Snapshot) -> Snapshot {
        var current = snapshot
        if s.replacement == cargo { current.replacement = s.cargo }
        return current
    }

    private func apply(_ s: Snapshot) {
        if s.replacement == cargo { cargo = s.cargo }
        container = s.container
        placed = s.placed
        // 切り替え前の追加車両も復元する。荷物の編集後は古い割当を使わない。
        extras = cargo == s.cargo ? s.extras : []
        syncPlacedWithCargo()
        // 手動で空にした荷台も含め、履歴と同じ台数・配置を復元する。
    }

    // MARK: 外に出す

    /// 外に出した荷物を置く場所（輸送機器の横の地面）。輸送機器の幅＋この隙間だけ離す
    static let outsideGap: Double = 600

    /// 空の輸送機器でも、許可されたどの向きでも載らない未積載品。
    var incompatibleCargo: [CargoType] {
        let c = container
        return cargo.filter { t in
            let fits = t.weightKg <= c.maxLoadKg + 0.001 && t.orientations.contains { d in
                d.x <= c.lengthMM + 0.5 && d.y <= c.widthMM + 0.5 && d.z <= c.heightMM + 0.5
            }
            return !fits && notLoaded(of: t) > 0
        }
    }

    /// 追加積込み後に限り、未積載かつまだ外にも並べていない分を表示する。
    func stageRemainder(recordChange: Bool = false) {
        let gap = 60.0
        var x = 0.0
        var y = max(stagingOffsetY, (outsideItems.map(\.maxY).max() ?? 0) + gap)
        var rowWidth = 0.0
        var items: [Placed] = []
        for t in cargo {
            let count = notLoaded(of: t) - outsideCount(of: t.id)
            guard count > 0, let d = t.orientations.first else { continue }
            for _ in 0..<count {
                if x > 0 && x + d.x > container.lengthMM {
                    x = 0
                    y += rowWidth + gap
                    rowWidth = 0
                }
                var p = Placed(typeID: t.id, x: x, y: y, z: 0, dx: d.x, dy: d.y, dz: d.z)
                p.outside = true
                items.append(p)
                x = p.maxX + gap
                rowWidth = max(rowWidth, d.y)
            }
        }
        guard !items.isEmpty else { return }
        if recordChange { record() }
        placed.append(contentsOf: items)
    }

    /// 外に置く場所を表す仮の入れ物（輸送機器の横に広い地面）
    private var stagingArea: ContainerSpec {
        var s = Catalog.customDefault
        s.lengthMM = max(container.lengthMM, 2000)
        s.widthMM = 50_000
        s.heightMM = 2_400
        s.maxLoadKg = .greatestFiniteMagnitude
        return s
    }
    private var stagingOffsetY: Double { container.widthMM + Self.outsideGap }
    private var typeMap: [UUID: CargoType] { Dictionary(uniqueKeysWithValues: cargo.map { ($0.id, $0) }) }

    // nil は1台目と共通の仮置き場。追加分は同じ規格でも LoadUnit.id で区別する。
    func items(in unit: UUID?) -> [Placed] {
        guard let unit else { return placed }
        return extras.first { $0.id == unit }?.placed ?? []
    }

    func unitID(of item: UUID) -> UUID? {
        extras.first { unit in unit.placed.contains { $0.id == item } }?.id
    }

    /// 移動元・移動先を一度の操作として記録。座標はそれぞれの荷台が基準。
    func move(_ items: [Placed], from source: UUID?, to target: UUID?) {
        guard !items.isEmpty else { return }
        let originals = self.items(in: source)
        let changes = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let old = originals.filter { changes[$0.id] != nil }
        guard old.count == items.count, source != target || old.contains(where: { changes[$0.id] != $0 }),
              target == nil || extras.contains(where: { $0.id == target }) else { return }
        var updated = changes
        for p in old {
            guard var q = changes[p.id] else { continue }
            if q.outside && !p.outside {
                q.home = [p.x, p.y, p.z, p.dx, p.dy, p.dz]
                q.homeTurns = p.quarterTurns
                q.homeUnit = source
            } else if !q.outside {
                q.home = nil
                q.homeTurns = nil
                q.homeUnit = nil
            }
            updated[p.id] = q
        }
        let remaining = originals.compactMap { p -> Placed? in
            guard let q = updated[p.id] else { return p }
            return source == target ? q : nil
        }
        var units = extras
        var main = placed
        if let i = units.firstIndex(where: { $0.id == source }) { units[i].placed = remaining }
        else { main = remaining }
        if source != target {
            let moved = items.compactMap { updated[$0.id] }
            if let i = units.firstIndex(where: { $0.id == target }) { units[i].placed += moved }
            else { main += moved }
        }
        record()
        if source == nil || target == nil { placed = main }
        if source != nil || target != nil { extras = units }
    }

    /// 上に別の荷物が載っている（抜き取りになる）荷物があれば true。
    /// ids の中どうしで載っているものは一緒に動くので数えない
    func hasLoadOnTop(_ ids: Set<UUID>, in unit: UUID? = nil) -> Bool {
        let placed = items(in: unit)
        let sel = placed.filter { ids.contains($0.id) }
        for p in sel {
            for q in placed where !ids.contains(q.id) && q.outside == p.outside {
                if abs(q.z - p.maxZ) < 1,
                   q.x < p.maxX - 0.5, p.x < q.maxX - 0.5,
                   q.y < p.maxY - 0.5, p.y < q.maxY - 0.5 { return true }
            }
        }
        return false
    }

    static let loadOnTopMessage = tr("上に荷物が載っているため動かせません（上の荷物から動かしてください）",
                                     "There's a package on top. Move the upper packages first.")

    /// 選んだ荷物を外に出す（まとめて「戻す」で戻せる）。出せた個数を返す
    @discardableResult
    func takeOut(_ ids: [UUID], from unit: UUID? = nil) -> Int {
        let selected = Set(ids)
        var others = outsideItems.map { var q = $0; q.y -= stagingOffsetY; return q }
        let packer = Packer(container: stagingArea, types: typeMap)
        var moved: [Placed] = []
        for p in items(in: unit).filter({ selected.contains($0.id) && !$0.outside }).sorted(by: { $0.z > $1.z }) {
            guard var one = type(p.typeID) else { continue }
            one.allowTipping = false
            guard var spot = packer.placeOne(one, placed: others) else { return 0 }
            spot.id = p.id
            others.append(spot)
            spot.y += stagingOffsetY
            spot.outside = true
            moved.append(spot)
        }
        move(moved, from: unit, to: nil)
        return moved.count
    }

    /// 外に出した荷物を輸送機器に戻す。元の場所が空いていればそこへ、なければ空いている場所へ。
    /// 戻せた個数を返す
    @discardableResult
    func putBack(_ ids: [UUID]) -> Int {
        var work = placed
        var moved = 0
        var units = extras
        let types = typeMap
        let selected = Set(ids)
        guard !hasLoadOnTop(selected) else { return 0 }
        let ordered = work.filter { selected.contains($0.id) && $0.outside }.sorted {
            ($0.home?.dropFirst(2).first ?? 0) < ($1.home?.dropFirst(2).first ?? 0)
        }
        for item in ordered {
            let id = item.id
            guard let i = work.firstIndex(where: { $0.id == id }), work[i].outside,
                  let t = type(work[i].typeID) else { continue }
            let index = units.firstIndex { $0.id == item.homeUnit }
            let destination = index.map { units[$0].container } ?? container
            let inside = index.map { units[$0].placed } ?? work.filter { !$0.outside }
            let weight = inside.reduce(0.0) { $0 + (types[$1.typeID]?.weightKg ?? 0) }
            guard weight + t.weightKg <= destination.maxLoadKg + 0.001 else { continue }
            let packer = Packer(container: destination, types: types)
            var spot: Placed?
            if let h = work[i].home, h.count == 6 {
                var c = work[i]
                c.quarterTurns = c.homeTurns
                c.x = h[0]; c.y = h[1]; c.z = h[2]; c.dx = h[3]; c.dy = h[4]; c.dz = h[5]
                c.outside = false
                c.z = packer.restingZ(for: c, placed: inside, ignoring: id)
                if packer.fits(c, placed: inside, ignoring: id) { spot = c }
            }
            if spot == nil, var s = packer.placeOne(t, placed: inside) {
                s.id = id
                spot = s
            }
            guard var s = spot else { continue }
            s.outside = false
            s.homeTurns = nil
            s.home = nil
            s.homeUnit = nil
            if let index {
                units[index].placed.append(s)
                work.remove(at: i)
            } else {
                work[i] = s
            }
            moved += 1
        }
        if moved > 0 {
            record()
            placed = Placed.dropOutside(work)
            if units != extras { extras = units }
        }
        return moved
    }

    /// 全車両を一度に空にする。追加した機器は自動積込で再利用する。
    func takeAllOut() {
        guard !inside.isEmpty || extrasTotal > 0 else { return }
        record()
        let all = placed + extras.flatMap(\.placed)
        var remaining = Dictionary(grouping: all, by: \.typeID).mapValues(\.count)
        let list: [CargoType] = cargo.compactMap { t in
            guard let n = remaining[t.id] else { return nil }
            var c = t
            c.quantity = n
            c.allowTipping = false
            return c
        }
        let result = Packer(container: stagingArea, types: typeMap).pack(list)
        var outside = result.placed.map { p in
            remaining[p.typeID, default: 0] -= 1
            var q = p
            q.y += stagingOffsetY
            q.outside = true
            return q
        }
        // 大型の追加車両の荷物など、仮置き場に収まらない分も外の地面に並べる。
        var nextY = (outside.map(\.maxY).max() ?? stagingOffsetY) + Self.outsideGap
        for var q in all where remaining[q.typeID, default: 0] > 0 {
            remaining[q.typeID, default: 0] -= 1
            q.x = 0
            q.y = nextY
            q.z = 0
            q.homeTurns = nil
            q.homeUnit = nil
            q.home = nil
            q.outside = true
            outside.append(q)
            nextY = q.maxY
        }
        extras = extras.map { unit in
            var empty = unit
            empty.placed = []
            return empty
        }
        placed = outside
    }

    /// 先頭が空なら同一規格の積載済みの機器を先頭に移し、余った空の機器を除く。
    /// 「全部出す」で全て空にした状態や、異なる規格への積み替えは維持する。
    private func reuseEmptyUnits() {
        guard let first = extras.firstIndex(where: {
                  $0.container == container && !$0.placed.isEmpty
              }) else { return }
        var remaining = extras
        if inside.isEmpty {
            let loaded = remaining.remove(at: first)
            placed.append(contentsOf: loaded.placed)
        }
        let reserved = Set(outsideItems.compactMap(\.homeUnit))
        remaining.removeAll { $0.container == container && $0.placed.isEmpty && !reserved.contains($0.id) }
        if remaining.count != extras.count { extras = remaining }
    }

    /// 追加車両に移した分を外から除き、残りを床に並べる。まとめて一度で元に戻せるようにする。
    func finishAdditionalLoad(_ units: [LoadUnit]) {
        guard !units.isEmpty else {
            stageRemainder(recordChange: true)
            return
        }
        record()
        var moved = Dictionary(grouping: units.flatMap(\.placed), by: \.typeID).mapValues(\.count)
        let rest = placed.filter { p in
            guard p.outside, moved[p.typeID, default: 0] > 0 else { return true }
            moved[p.typeID, default: 0] -= 1
            return false
        }
        if rest.count != placed.count { placed = Placed.dropOutside(rest) }
        // 空いている同じ規格の機器があれば、新しく足さずにそこへ積む
        let reserved = Set(outsideItems.compactMap(\.homeUnit))
        var all = extras
        for unit in units {
            if let i = all.firstIndex(where: {
                $0.container == unit.container && $0.placed.isEmpty && !reserved.contains($0.id)
            }) {
                all[i].placed = unit.placed
            } else {
                all.append(unit)
            }
        }
        extras = all
        reuseEmptyUnits()
        stageRemainder()
    }

    func placedCount(of id: UUID) -> Int { placed.filter { $0.typeID == id }.count }
    func remaining(of t: CargoType) -> Int { max(0, t.quantity - placedCount(of: t.id)) }
    /// 外に出している個数
    func outsideCount(of id: UUID) -> Int { placed.filter { $0.typeID == id && $0.outside }.count }
    /// 輸送機器に積めていない個数（外に出しているものも含む）
    func notLoaded(of t: CargoType) -> Int {
        max(0, t.loadableQuantity - placed.filter { $0.typeID == t.id && !$0.outside }.count - extrasCount(of: t.id))
    }

    /// 追加積込みに入れた個数
    func extrasCount(of id: UUID) -> Int {
        extras.reduce(0) { $0 + $1.placed.filter { $0.typeID == id }.count }
    }
    var extrasTotal: Int { extras.reduce(0) { $0 + $1.placed.count } }

    /// 個数を減らした・種類を消したときに、積んだ荷物のほうも合わせる
    func syncPlacedWithCargo() {
        var counts: [UUID: Int] = [:]
        placed = placed.filter { p in
            guard let t = type(p.typeID) else { return false }
            counts[p.typeID, default: 0] += 1
            return counts[p.typeID]! <= t.quantity
        }
    }
}
