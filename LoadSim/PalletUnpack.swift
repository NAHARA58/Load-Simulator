import Foundation

extension CargoType {
    /// 置いてあるパレット p の中の荷物を、p と同じ荷台の座標に直す（板は除く）。content は contents の番号。
    /// 寝かせてある・寸法を変えたなどで、登録時の形と合わないときは nil。
    func pieces(of p: Placed) -> [(content: Int, placed: Placed)]? {
        guard let parts, abs(p.dz - heightMM) < 1 else { return nil }
        let turns = p.quarterTurns ?? 0
        let turned = turns % 2 != 0
        let dx = turned ? p.dy : p.dx, dy = turned ? p.dx : p.dy
        // 3D表示（modelPose）と同じ向き。自動配置で長さと幅が入れ替わったものは逆向きに90°回っている。
        var yaw = turns
        if abs(dx - lengthMM) >= 1 || abs(dy - widthMM) >= 1 {
            guard abs(dx - widthMM) < 1, abs(dy - lengthMM) < 1 else { return nil }
            yaw += 3
        }
        yaw %= 4
        let indexes = groupedContents.indexes
        var result: [(content: Int, placed: Placed)] = []
        for part in parts where !part.deck {
            guard part.x >= -1, part.y >= -1, part.x + part.dx <= lengthMM + 1,
                  part.y + part.dy <= widthMM + 1, part.z + part.dz <= heightMM + 1 else { return nil }
            var cx = part.x + part.dx / 2 - lengthMM / 2
            var cy = part.y + part.dy / 2 - widthMM / 2
            var w = part.dx, d = part.dy
            for _ in 0..<yaw {
                (cx, cy) = (-cy, cx)
                swap(&w, &d)
            }
            let q = ((part.quarterTurns ?? 0) + yaw) % 4
            var item = Placed(typeID: id, x: p.x + p.dx / 2 + cx - w / 2, y: p.y + p.dy / 2 + cy - d / 2,
                              z: p.z + part.z, dx: w, dy: d, dz: part.dz)
            item.quarterTurns = q == 0 ? nil : q
            item.outside = p.outside
            result.append((indexes[result.count], item))
        }
        return result
    }

    /// 名前・寸法・重さ・見た目が同じ荷物か（荷物一覧で1行にまとめられるか）
    func sameCargo(as t: CargoType) -> Bool {
        parts == nil && t.parts == nil && displayName == t.displayName && packingShape == t.packingShape
            && lengthMM == t.lengthMM && widthMM == t.widthMM && heightMM == t.heightMM
            && abs(weightKg - t.weightKg) < 0.0001 && hue == t.hue && pattern == t.pattern
            && isBulkBag == t.isBulkBag && isDrum == t.isDrum
    }
}

extension PlanStore {
    enum Unpacked {
        /// weightEstimated：1個の重さが登録データにない荷物があり、合計から割り振った
        /// weightChange：登録後にパレットの重さを変えていた場合の、バラした後の合計との差（kg）
        case done(pallets: Int, items: Int, weightEstimated: Bool, weightChange: Double)
        case loadOnTop
        case failed
    }

    /// 選んだ登録済みパレットだけを、中の荷物1個ずつに分ける。板をなくした分だけ下げ、場所は変えない。
    /// 荷物一覧も入れ替え、一度の「戻す」で元に戻せる。
    func unpack(_ ids: Set<UUID>, in unit: UUID?) -> Unpacked {
        let original = items(in: unit)
        let pallets = original.filter { ids.contains($0.id) && type($0.typeID)?.parts != nil }
        guard !pallets.isEmpty else { return .failed }
        guard !hasLoadOnTop(Set(pallets.map(\.id)), in: unit) else { return .loadOnTop }

        var list = cargo
        var work = original
        var count = 0
        var estimated = false
        var change = 0.0
        for p in pallets {
            guard let i = list.firstIndex(where: { $0.id == p.typeID }) else { return .failed }
            let pallet = list[i]
            guard let pieces = pallet.pieces(of: p), !pieces.isEmpty else { return .failed }
            let contents = pallet.contents

            // 重さの分からない荷物には、残りの重さを体積の割合で割り振り、合計を変えない。
            let unknown = contents.filter { $0.weight == nil }
            let space = unknown.reduce(0) { $0 + $1.type.unitVolumeM3 * Double($1.count) }
            let known = contents.reduce(0) { $0 + ($1.weight ?? 0) * Double($1.count) }
            let rest = max(0, pallet.weightKg - known)
            if !unknown.isEmpty { estimated = true }
            if unknown.isEmpty || known > pallet.weightKg { change += known - pallet.weightKg }

            // パレットを1枚減らし、中の荷物を荷物一覧に足す（同じ荷物があれば個数を増やす）
            if pallet.quantity > 1 { list[i].quantity -= 1 } else { list.remove(at: i) }
            var typeIDs: [UUID] = []
            for content in contents {
                var t = content.type
                t.weightKg = content.weight ?? (space > 0 ? rest * t.unitVolumeM3 / space : 0)
                t.quantity = content.count
                if let same = list.firstIndex(where: { $0.sameCargo(as: t) }) {
                    list[same].quantity += content.count
                    typeIDs.append(list[same].id)
                } else {
                    list.append(t)
                    typeIDs.append(t.id)
                }
            }

            work.removeAll { $0.id == p.id }
            // 下の段から順に、真下にある荷物か床の上まで下ろす
            for piece in pieces.sorted(by: { $0.placed.z < $1.placed.z }) {
                var item = piece.placed
                item.typeID = typeIDs[piece.content]
                var z = 0.0
                for q in work where q.outside == item.outside && q.maxZ <= item.z + 1 {
                    let ox = min(item.maxX, q.maxX) - max(item.x, q.x)
                    let oy = min(item.maxY, q.maxY) - max(item.y, q.y)
                    if ox > 0.5 && oy > 0.5 { z = max(z, q.maxZ) }
                }
                item.z = z
                work.append(item)
            }
            count += pieces.count
        }

        var units = extras
        record(replacingCargoWith: list)
        cargo = list               // 荷物が変わると extras は空になるので、このあとに入れ直す
        if let i = units.firstIndex(where: { $0.id == unit }) {
            units[i].placed = work
        } else {
            placed = work
        }
        extras = units
        return .done(pallets: pallets.count, items: count, weightEstimated: estimated, weightChange: change)
    }
}
