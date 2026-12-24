import Foundation

/// セットは登録・呼び出しの単位。積載計算と3D操作はパレット1枚ごとに行う。
struct PalletSet: Identifiable, Codable {
    var id = UUID()
    var name: String
    private var pallets: [CargoType] = []
    private(set) var itemCount = 0

    var count: Int { pallets.reduce(0) { $0 + $1.quantity } }
    var weight: Double { pallets.reduce(0) { $0 + $1.weightKg * Double($1.quantity) } }
    var summary: String {
        if count == 1, let pallet = pallets.first {
            return "\(pallet.sizeText)・\(Fmt.kg(weight))"
        }
        return tr("\(count)枚・荷物\(itemCount)個・\(Fmt.kg(weight))",
                  "\(count) pallets · \(itemCount) items · \(Fmt.kg(weight))")
    }

    init(units: [LoadUnit], types: [UUID: CargoType]) {
        name = ""
        for unit in units where unit.container.category == .pallet {
            let items = unit.placed.filter { !$0.outside }
            guard !items.isEmpty else { continue }
            itemCount += items.count
            let c = unit.container
            var parts: [CargoPart] = []
            if c.deckMM > 0 {
                parts.append(CargoPart(x: 0, y: 0, z: 0, dx: c.lengthMM, dy: c.widthMM,
                                       dz: c.deckMM, hue: 0.08, deck: true))
            }
            var weight = 0.0
            var length = c.lengthMM, width = c.widthMM, height = 0.0
            for p in items {
                let t = types[p.typeID]
                length = max(length, p.maxX)
                width = max(width, p.maxY)
                height = max(height, p.maxZ)
                weight += t?.weightKg ?? 0
                parts.append(CargoPart(x: p.x, y: p.y, z: p.z + c.deckMM,
                                       dx: p.dx, dy: p.dy, dz: p.dz, hue: t?.hue ?? 0.5,
                                       pattern: t?.pattern,
                                       cylinder: t?.packingShape == .cylinder ? true : nil,
                                       bulkBag: t?.isBulkBag == true ? true : nil,
                                       drum: t?.isDrum == true,
                                       modelLabel: t?.cargoLabel?.names.en,
                                       modelSize: t.map { SIMD3($0.lengthMM, $0.widthMM, $0.heightMM) },
                                       quarterTurns: p.quarterTurns,
                                       itemName: t?.name, itemNameEdited: t?.nameEdited,
                                       itemWeight: t?.weightKg,
                                       itemTipping: t?.allowTipping, itemStackable: t?.stackable))
            }
            // 同じ積み姿・重さのものは数量で持ち、部品データを重複させない。
            if let i = pallets.firstIndex(where: {
                $0.lengthMM == length && $0.widthMM == width && $0.heightMM == height + c.deckMM
                    && $0.weightKg == weight && $0.parts == parts
            }) {
                pallets[i].quantity += 1
            } else {
                pallets.append(CargoType(name: "", lengthMM: length, widthMM: width,
                                         heightMM: height + c.deckMM, weightKg: weight,
                                         allowTipping: false, stackable: false, parts: parts))
            }
        }
    }

    /// 同じセットを複数回追加しても配置の参照先が重ならないようにする。
    func makeCargo() -> [CargoType] {
        pallets.enumerated().map { index, pallet in
            var cargo = pallet
            cargo.id = UUID()
            cargo.name = pallets.count == 1 ? name : "\(name) · \(index + 1)"
            return cargo
        }
    }
}

enum PalletSetArchive {
    private static var url: URL {
        URL.documentsDirectory.appending(path: "pallet-sets.json")
    }

    static func load() throws -> [PalletSet] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([PalletSet].self, from: Data(contentsOf: url))
    }

    static func save(_ sets: [PalletSet]) throws {
        try JSONEncoder().encode(sets).write(to: url, options: .atomic)
    }

    /// 同名があり、上書きが未確認なら書き込まずに false を返す。
    static func register(_ set: PalletSet, overwrite: Bool) throws -> Bool {
        var sets = try load()
        if let index = sets.firstIndex(where: { $0.name == set.name }) {
            guard overwrite else { return false }
            sets.remove(at: index)
        }
        sets.insert(set, at: 0)
        try save(sets)
        return true
    }
}
