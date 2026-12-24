import Foundation

/// パレットごと登録した荷物1枚分の内訳（種類ごとの個数）。積付図のPDFとExcelに表示する。
struct PalletContent {
    let type: CargoType
    var count: Int
    /// 1個の重さ。以前の登録データで分からないときは nil
    var weight: Double?
}

extension CargoType {
    var contents: [PalletContent] { groupedContents.items }

    private static let presetCargo = Catalog.cargoPresets.map(\.cargo)
    private static func preset(named name: String) -> CargoType? {
        guard let label = CargoLabel.byName[name] else { return nil }
        return presetCargo.first { CargoLabel.byName[$0.name] == label }
    }

    /// 種類ごとの内訳と、板を除いた部品それぞれが何番目の種類か
    var groupedContents: (items: [PalletContent], indexes: [Int]) {
        guard let parts else { return ([], []) }
        var result: [PalletContent] = []
        var indexes: [Int] = []
        for part in parts where !part.deck {
            let size = part.originalSize
            let round = part.cylinder == true
            var item = CargoType(name: part.itemName ?? part.modelLabel ?? tr("荷物", "Cargo"),
                                 shape: round ? .cylinder : .box,
                                 lengthMM: size.x, widthMM: size.y, heightMM: size.z,
                                 weightKg: part.itemWeight ?? 0, hue: part.hue, pattern: part.pattern)
            item.nameEdited = part.itemNameEdited
            // 円柱かどうかは登録時の形に従い、名前からは推測しない。
            item.bulkBag = part.bulkBag == true
            item.drum = part.drum
            // 名前を変えた荷物も、元の荷姿の絵と形で表示する。
            if part.itemNameEdited == true { item.iconLabel = part.modelLabel }
            let base = part.itemStackable == nil ? Self.preset(named: item.name) : nil
            item.allowTipping = part.itemTipping ?? base?.allowTipping ?? false
            item.stackable = part.itemStackable ?? base?.stackable ?? true
            if let i = result.firstIndex(where: {
                $0.weight == part.itemWeight && $0.type.name == item.name && $0.type.nameEdited == item.nameEdited
                    && $0.type.shape == item.shape && $0.type.lengthMM == item.lengthMM
                    && $0.type.widthMM == item.widthMM && $0.type.heightMM == item.heightMM
                    && $0.type.hue == item.hue && $0.type.pattern == item.pattern
            }) {
                result[i].count += 1
                indexes.append(i)
            } else {
                indexes.append(result.count)
                result.append(PalletContent(type: item, count: 1, weight: part.itemWeight))
            }
        }
        return (Self.fillingWeights(result, total: weightKg), indexes)
    }

    /// 以前の登録データには1個の重さがない。既定の重さで合計がパレットの重さと一致するときだけ使う。
    private static func fillingWeights(_ items: [PalletContent], total: Double) -> [PalletContent] {
        guard items.contains(where: { $0.weight == nil }) else { return items }
        var filled = items
        var sum = 0.0
        for i in filled.indices {
            if filled[i].weight == nil {
                guard let preset = preset(named: filled[i].type.name) else { return items }
                filled[i].weight = preset.weightKg
            }
            sum += (filled[i].weight ?? 0) * Double(filled[i].count)
        }
        return abs(sum - total) < 0.01 ? filled : items
    }
}

private extension CargoPart {
    /// 回転前の寸法（長さ・幅・高さ）。以前のデータでは置いた向きから求める。
    var originalSize: SIMD3<Double> {
        if let modelSize { return modelSize }
        guard cylinder == true else { return SIMD3(max(dx, dy), min(dx, dy), dz) }
        if abs(dx - dy) < 1 { return SIMD3(dx, dx, dz) }
        return abs(dy - dz) < 1 ? SIMD3(dy, dy, dx) : SIMD3(dx, dx, dy)
    }
}
