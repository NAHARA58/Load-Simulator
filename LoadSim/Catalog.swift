import Foundation

/// 入れ物と荷物のプリセット
/// 寸法は内寸（mm）。海上コンテナ・トレーラーは製造元によって数十 mm 程度の差があるため「代表値」、
/// 日本のトラックは架装によって大きく違うため公開されている車両例から出した「平均値（目安）」として扱う。
enum Catalog {
    static func pallet(_ id: String, _ ja: String, _ en: String, _ l: Double, _ w: Double,
                       load: Double = 1000, deck: Double = 144, noteJa: String = "", noteEn: String = "") -> ContainerSpec {
        ContainerSpec(id: id, category: .pallet, nameJa: ja, nameEn: en, lengthMM: l, widthMM: w, heightMM: 1500,
                      maxLoadKg: load, accuracy: .standard, deckMM: deck, openTop: true,
                      noteJa: "平面寸法は規格値。積み付け高さ（初期値1,500mm）と積載重量（初期値\(Int(load))kg）は目安なので、使うパレット・荷役設備に合わせて変更してください。" + noteJa,
                      noteEn: "Footprint is the standard size. Stack height (default 1,500 mm) and load (default \(Int(load)) kg) are estimates; adjust them to your pallet and equipment." + noteEn)
    }

    static let containers: [ContainerSpec] = [
        // ── パレット（JIS Z 0601 / ISO 6780 ほか）
        pallet("pallet-t11", "T11パレット 1100×1100（JIS・日本標準）", "T11 pallet 1100×1100 (JIS, Japan std.)", 1100, 1100),
        pallet("pallet-t12", "T12パレット 1200×1000（JIS／ISO）", "T12 pallet 1200×1000 (JIS / ISO)", 1200, 1000),
        pallet("pallet-1200x800", "1200×800（JIS／ISO）", "1200×800 (JIS / ISO)", 1200, 800),
        pallet("pallet-eur", "ユーロパレット EUR1 1200×800", "Euro pallet EUR1 1200×800", 1200, 800, load: 1500),
        pallet("pallet-eur6", "ユーロ ハーフ EUR6 800×600", "Euro half pallet EUR6 800×600", 800, 600, load: 500),
        pallet("pallet-gma", "北米 GMA 48×40インチ（1219×1016）", "North America GMA 48×40 in (1219×1016)", 1219, 1016, deck: 140),
        pallet("pallet-1165", "オーストラリア 1165×1165（ISO）", "Australia 1165×1165 (ISO)", 1165, 1165, deck: 150),
        pallet("pallet-1067", "1067×1067（42インチ・ISO）", "1067×1067 (42 in, ISO)", 1067, 1067, deck: 140),
        pallet("pallet-1100x1300", "1100×1300", "1100×1300", 1300, 1100),
        pallet("pallet-1100x1400", "1100×1400", "1100×1400", 1400, 1100),

        // ── 日本のトラック（公開されている車両例からの平均値）
        ContainerSpec(id: "truck-kei", category: .truck, nameJa: "軽トラック（平ボディ）", nameEn: "Kei truck (flatbed)",
                      lengthMM: 1940, widthMM: 1410, heightMM: 1000, maxLoadKg: 350, accuracy: .average, openTop: true,
                      noteJa: "荷台の長さ・幅は一般的な値。積み付け高さは仮の値です。", noteEn: "Typical bed size. Stack height is a placeholder."),
        ContainerSpec(id: "truck-2t-flat", category: .truck, nameJa: "2t 平ボディ（標準）", nameEn: "2 t flatbed (standard)",
                      lengthMM: 3120, widthMM: 1620, heightMM: 1800, maxLoadKg: 2000, accuracy: .average, openTop: true,
                      noteJa: "荷台の長さ・幅はメーカー諸元の標準ボディ。積み付け高さは仮の値です。", noteEn: "Bed size from maker specs (standard body). Stack height is a placeholder."),
        ContainerSpec(id: "truck-2t-flat-long", category: .truck, nameJa: "2t 平ボディ（ロング）", nameEn: "2 t flatbed (long)",
                      lengthMM: 4340, widthMM: 1790, heightMM: 1800, maxLoadKg: 2000, accuracy: .average, openTop: true,
                      noteJa: "積み付け高さは仮の値です。", noteEn: "Stack height is a placeholder."),
        ContainerSpec(id: "truck-2t-van", category: .truck, nameJa: "2t バン・ウイング（標準）", nameEn: "2 t van / wing (standard)",
                      lengthMM: 3150, widthMM: 1800, heightMM: 2100, maxLoadKg: 2000, accuracy: .average),
        ContainerSpec(id: "truck-2t-van-wl", category: .truck, nameJa: "2t バン・ウイング（ワイドロング）", nameEn: "2 t van / wing (wide long)",
                      lengthMM: 4400, widthMM: 2100, heightMM: 2200, maxLoadKg: 2000, accuracy: .average),
        ContainerSpec(id: "truck-4t-flat", category: .truck, nameJa: "4t 平ボディ（標準幅）", nameEn: "4 t flatbed (standard width)",
                      lengthMM: 6200, widthMM: 2130, heightMM: 2200, maxLoadKg: 3000, accuracy: .average, openTop: true,
                      noteJa: "最大積載量は架装により2〜4tと幅があります。積み付け高さは仮の値です。", noteEn: "Max load ranges about 2–4 t depending on body. Stack height is a placeholder."),
        ContainerSpec(id: "truck-4t-wing", category: .truck, nameJa: "4t ウイング（ワイド）", nameEn: "4 t wing body (wide)",
                      lengthMM: 6200, widthMM: 2350, heightMM: 2350, maxLoadKg: 3000, accuracy: .average,
                      noteJa: "最大積載量は架装により2.8〜4t程度と幅があります。", noteEn: "Max load varies about 2.8–4 t by body."),
        ContainerSpec(id: "truck-10t-flat", category: .truck, nameJa: "10t（大型）平ボディ", nameEn: "10 t (large) flatbed",
                      lengthMM: 9600, widthMM: 2350, heightMM: 2500, maxLoadKg: 13000, accuracy: .average, openTop: true,
                      noteJa: "積み付け高さは仮の値です。", noteEn: "Stack height is a placeholder."),
        ContainerSpec(id: "truck-10t-wing", category: .truck, nameJa: "10t（大型）ウイング", nameEn: "10 t (large) wing body",
                      lengthMM: 9600, widthMM: 2400, heightMM: 2600, maxLoadKg: 13000, accuracy: .average,
                      noteJa: "最大積載量は車両により11〜14t程度と幅があります。", noteEn: "Max load varies about 11–14 t by vehicle."),
        ContainerSpec(id: "truck-10t-reefer", category: .truck, nameJa: "10t（大型）冷凍車", nameEn: "10 t (large) refrigerated",
                      lengthMM: 9600, widthMM: 2350, heightMM: 2550, maxLoadKg: 11000, accuracy: .average),
        ContainerSpec(id: "truck-trailer-wing", category: .truck, nameJa: "ウイングトレーラー（セミトレーラー）", nameEn: "Wing semi-trailer (Japan)",
                      lengthMM: 12000, widthMM: 2400, heightMM: 2500, maxLoadKg: 20000, accuracy: .average,
                      noteJa: "車種による差が特に大きい目安の値です。実車の車検証・諸元表で確認してください。", noteEn: "Rough estimate; varies widely. Check the actual vehicle's specs."),

        // ── 海上コンテナ（ISO）
        ContainerSpec(id: "iso-20gp", category: .seaContainer, nameJa: "20ft ドライ", nameEn: "20 ft dry",
                      lengthMM: 5898, widthMM: 2352, heightMM: 2393, maxLoadKg: 28230, accuracy: .typical),
        ContainerSpec(id: "iso-40gp", category: .seaContainer, nameJa: "40ft ドライ", nameEn: "40 ft dry",
                      lengthMM: 12032, widthMM: 2352, heightMM: 2393, maxLoadKg: 26500, accuracy: .typical),
        ContainerSpec(id: "iso-40hc", category: .seaContainer, nameJa: "40ft ハイキューブ", nameEn: "40 ft high cube",
                      lengthMM: 12032, widthMM: 2352, heightMM: 2698, maxLoadKg: 26330, accuracy: .typical),
        ContainerSpec(id: "iso-45hc", category: .seaContainer, nameJa: "45ft ハイキューブ", nameEn: "45 ft high cube",
                      lengthMM: 13556, widthMM: 2352, heightMM: 2698, maxLoadKg: 26200, accuracy: .typical),
        ContainerSpec(id: "iso-20rf", category: .seaContainer, nameJa: "20ft リーファー（冷凍）", nameEn: "20 ft reefer",
                      lengthMM: 5450, widthMM: 2290, heightMM: 2263, maxLoadKg: 27000, accuracy: .typical,
                      noteJa: "冷凍機の大きさにより内寸が変わります。", noteEn: "Inner size depends on the refrigeration unit."),
        ContainerSpec(id: "iso-40rh", category: .seaContainer, nameJa: "40ft リーファー ハイキューブ", nameEn: "40 ft reefer high cube",
                      lengthMM: 11583, widthMM: 2294, heightMM: 2554, maxLoadKg: 29000, accuracy: .typical,
                      noteJa: "冷凍機の大きさにより内寸が変わります。", noteEn: "Inner size depends on the refrigeration unit."),

        // ── JR コンテナ
        ContainerSpec(id: "jr-19d", category: .jrContainer, nameJa: "12ft 19D形（両側開き）", nameEn: "12 ft type 19D (both sides open)",
                      lengthMM: 3647, widthMM: 2275, heightMM: 2254, maxLoadKg: 5000, accuracy: .standard),
        ContainerSpec(id: "jr-19g", category: .jrContainer, nameJa: "12ft 19G形（側面・妻面開き）", nameEn: "12 ft type 19G (side + end open)",
                      lengthMM: 3587, widthMM: 2323, heightMM: 2232, maxLoadKg: 5000, accuracy: .standard),
        ContainerSpec(id: "jr-20d", category: .jrContainer, nameJa: "12ft 20D形（背高・両側開き）", nameEn: "12 ft type 20D (tall, both sides open)",
                      lengthMM: 3647, widthMM: 2275, heightMM: 2354, maxLoadKg: 5000, accuracy: .standard),
        // JR貨物 https://www.jrfreight.co.jp/service/container#20-ft-container
        ContainerSpec(id: "jr-20ft", category: .jrContainer, nameJa: "20ft 30C・30D形（側面・妻面開き）", nameEn: "20 ft type 30C / 30D (side + end open)",
                      lengthMM: 6007, widthMM: 2328, heightMM: 2178, maxLoadKg: 8800, accuracy: .standard,
                      noteJa: "一部区間での限定運用です。", noteEn: "Available on selected routes only."),
        ContainerSpec(id: "jr-31ft", category: .jrContainer, nameJa: "31ft 48A・49A形（ウイング）", nameEn: "31 ft type 48A / 49A (wing)",
                      lengthMM: 9240, widthMM: 2350, heightMM: 2210, maxLoadKg: 13800, accuracy: .standard),

        // ── 海外トレーラー
        ContainerSpec(id: "eu-curtain", category: .overseasTrailer, nameJa: "欧州 13.6m カーテンサイダー", nameEn: "EU 13.6 m curtainsider",
                      lengthMM: 13620, widthMM: 2480, heightMM: 2700, maxLoadKg: 24000, accuracy: .typical,
                      noteJa: "積載重量は国の重量規制により異なります（総重量40〜44t）。", noteEn: "Payload depends on national limits (GCW 40–44 t)."),
        ContainerSpec(id: "eu-mega", category: .overseasTrailer, nameJa: "欧州 メガトレーラー", nameEn: "EU mega trailer",
                      lengthMM: 13600, widthMM: 2450, heightMM: 3000, maxLoadKg: 24000, accuracy: .typical),
        ContainerSpec(id: "us-53", category: .overseasTrailer, nameJa: "米国 53ft ドライバン", nameEn: "US 53 ft dry van",
                      lengthMM: 16000, widthMM: 2489, heightMM: 2743, maxLoadKg: 20400, accuracy: .typical,
                      noteJa: "内寸の例：長さ52ft6in・幅98〜101in・高さ108〜110in。最大積載量は約45,000lb。", noteEn: "Example inner size: 52'6\" × 98–101\" × 108–110\". Max payload about 45,000 lb."),
        ContainerSpec(id: "us-48", category: .overseasTrailer, nameJa: "米国 48ft ドライバン", nameEn: "US 48 ft dry van",
                      lengthMM: 14478, widthMM: 2489, heightMM: 2743, maxLoadKg: 20400, accuracy: .typical),
    ]

    static let customDefault = ContainerSpec(
        id: "custom", category: .custom, nameJa: "フリー", nameEn: "Custom",
        lengthMM: 3000, widthMM: 2000, heightMM: 2000, maxLoadKg: 2000, accuracy: .user)

    /// 荷物のプリセット
    struct CargoPreset: Identifiable {
        let id = UUID()
        let group: String
        let cargo: CargoType
    }

    static func box(_ label: CargoLabel, _ l: Double, _ w: Double, _ h: Double, _ kg: Double,
                    tip: Bool = false, stack: Bool = true) -> CargoType {
        CargoType(name: label.localized, lengthMM: l, widthMM: w, heightMM: h, weightKg: kg, quantity: 10,
                  allowTipping: tip, stackable: stack)
    }
    static func cyl(_ label: CargoLabel, _ d: Double, _ h: Double, _ kg: Double, stack: Bool = false) -> CargoType {
        CargoType(name: label.localized, shape: .cylinder, lengthMM: d, widthMM: d, heightMM: h, weightKg: kg, quantity: 4,
                  stackable: stack)
    }

    static var cargoPresets: [CargoPreset] {
        let carton = tr("段ボール（宅配サイズの例）", "Cartons (courier size examples)")
        let bag = tr("袋もの", "Bags")
        let drum = tr("缶・ドラム", "Cans & drums")
        let other = tr("その他", "Other")
        return [
            CargoPreset(group: carton, cargo: box(.carton60, 250, 200, 150, 2)),
            CargoPreset(group: carton, cargo: box(.carton80, 350, 250, 200, 5)),
            CargoPreset(group: carton, cargo: box(.carton100, 400, 300, 300, 10)),
            CargoPreset(group: carton, cargo: box(.carton120, 450, 350, 400, 15)),
            CargoPreset(group: carton, cargo: box(.carton140, 550, 450, 400, 20)),
            CargoPreset(group: carton, cargo: box(.carton160, 600, 500, 500, 25)),
            CargoPreset(group: carton, cargo: box(.fruit, 450, 300, 250, 10)),
            CargoPreset(group: bag, cargo: box(.powder, 700, 450, 130, 25, tip: false)),
            CargoPreset(group: bag, cargo: box(.rice, 800, 450, 150, 30)),
            CargoPreset(group: bag, cargo: CargoType(name: CargoLabel.bulk.localized, shape: .cylinder,
                lengthMM: 1000, widthMM: 1000, heightMM: 1000, weightKg: 1000, quantity: 10, stackable: false, bulkBag: true)),
            CargoPreset(group: drum, cargo: cyl(.drum200, 585, 880, 200)),
            CargoPreset(group: drum, cargo: cyl(.drum100, 460, 670, 100)),
            CargoPreset(group: drum, cargo: box(.squareCan, 238, 238, 349, 18)),
            CargoPreset(group: drum, cargo: cyl(.pail, 300, 370, 20, stack: true)),
            CargoPreset(group: other, cargo: box(.beer, 470, 330, 290, 22)),
            CargoPreset(group: other, cargo: box(.crate, 530, 366, 310, 8)),
            CargoPreset(group: other, cargo: box(.tote, 1200, 1000, 1160, 1050, stack: false)),
        ]
    }
}

/// 旧バージョンでは追加したときの表示名だけが保存されている。
enum CargoLabel: CaseIterable {
    case carton60, carton80, carton100, carton120, carton140, carton160, fruit, powder, rice, bulk, drum200, drum100, squareCan, pail, beer, crate, tote, box, cylinder

    var names: (ja: String, en: String) {
        switch self {
        case .carton60: return ("段ボール 60サイズ", "Carton 60 size")
        case .carton80: return ("段ボール 80サイズ", "Carton 80 size")
        case .carton100: return ("段ボール 100サイズ", "Carton 100 size")
        case .carton120: return ("段ボール 120サイズ", "Carton 120 size")
        case .carton140: return ("段ボール 140サイズ", "Carton 140 size")
        case .carton160: return ("段ボール 160サイズ", "Carton 160 size")
        case .fruit: return ("みかん箱（約）", "Fruit box (approx.)")
        case .powder: return ("紙袋 25kg（粉体）", "Paper sack 25 kg (powder)")
        case .rice: return ("紙袋 30kg", "Paper sack 30 kg")
        case .bulk: return ("フレコンバッグ 1t", "Bulk bag (FIBC) 1 t")
        case .drum200: return ("ドラム缶 200L", "Steel drum 200 L")
        case .drum100: return ("ドラム缶 100L", "Steel drum 100 L")
        case .squareCan: return ("一斗缶 18L", "18 L square can")
        case .pail: return ("ペール缶 20L", "Pail 20 L")
        case .beer: return ("ビールケース（大瓶）", "Beer crate (large bottles)")
        case .crate: return ("折りたたみコンテナ 50L", "Folding crate 50 L")
        case .tote: return ("IBCタンク 1000L", "IBC tote 1000 L")
        case .box: return ("四角柱", "Box")
        case .cylinder: return ("円柱", "Cylinder")
        }
    }

    var localized: String { tr(names.ja, names.en) }

    static let byName: [String: CargoLabel] = {
        var labels: [String: CargoLabel] = [
            "Drum 200 L": .drum200,
            "米袋 30kg": .rice, "Rice sack 30 kg": .rice
        ]
        for label in allCases {
            labels[label.names.ja] = label
            labels[label.names.en] = label
        }
        return labels
    }()
}
