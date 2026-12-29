import Foundation

/// 自動積載（3 次元の詰め込み）
/// 「置ける候補の角（エクストリームポイント）」を順に試し、入る向きを探して置いていく方法。
/// 大きい荷物から順に置き、奥（x の小さい側）から壁を作るように積む。パレットは下の段から埋める。
/// 自動積載のしかた
enum PackMode: String, CaseIterable, Identifiable {
    /// 奥から壁を作るように詰める（片側に寄る）
    case wall
    /// 床全体に1段ずつ平らに広げ、重心が真ん中に来るように積む
    case flat
    var id: String { rawValue }
    var label: String {
        switch self {
        case .wall: return tr("奥から詰める", "Fill from the back")
        case .flat: return tr("平らにバランスよく", "Flat & balanced")
        }
    }
    var icon: String { self == .wall ? "square.stack.3d.forward.dottedline" : "square.3.layers.3d.bottom.filled" }
    /// 最後に選んだ積み方
    static var saved: PackMode {
        PackMode(rawValue: UserDefaults.standard.string(forKey: "packMode") ?? "") ?? .wall
    }
}

struct Packer {
    let container: ContainerSpec
    let types: [UUID: CargoType]
    var mode: PackMode = .wall
    /// 積む順番の条件（「積み方の条件」で選んだもの）
    var options: PackOptions = .saved
    /// 荷物の下に、底面積のこの割合以上の支えが必要
    var minSupport = 0.7

    struct Result {
        var placed: [Placed]
        var unplaced: [UUID: Int]
    }

    private var L: Double { container.lengthMM }
    private var W: Double { container.widthMM }
    private var H: Double { container.heightMM }

    /// すべて積み直す
    func pack(_ cargo: [CargoType], keep existing: [Placed] = []) -> Result {
        let cargo = cargo.filter { !$0.sizeBlank }   // 大きさが分からない荷物は積めない
        // 大きい（体積→底面積）順
        // 「平らにバランスよく」は重い荷物から（下の段に重いものが来る）。それ以外は大きい（体積）順
        let order = cargo.sorted {
            if let r = options.before($0, $1) { return r }   // 選んだ条件があればそれを優先
            let a = $0.lengthMM * $0.widthMM * $0.heightMM, b = $1.lengthMM * $1.widthMM * $1.heightMM
            if mode == .flat && $0.weightKg != $1.weightKg { return $0.weightKg > $1.weightKg }
            return a != b ? a > b : $0.weightKg > $1.weightKg
        }
        if options.groupByType, existing.isEmpty, order.count > 1, container.category != .pallet,
           let groups = groupedRows(order) {
            return Result(placed: groups, unplaced: [:])
        }
        var base = existing
        if existing.isEmpty, container.category == .pallet {
            let active = order.filter { $0.quantity > 0 }
            if active.count == 1, let result = palletInterlock(active[0]) { return result }
            if options.groupByType && active.count > 1 { return groupedPallet(active) }
            if active.count > 1 { base = mixedPalletBase(active) }
        }
        return place(order, base: base, center: existing.isEmpty)
    }

    /// types は入力時の総数、order はこの台に回ってきた残数。
    /// 分割する種類を一度に一つに絞り、次の台ではその続きを最初に積む。
    private func groupedPallet(_ order: [CargoType]) -> Result {
        func continued(_ t: CargoType) -> Bool {
            (types[t.id]?.quantity ?? t.quantity) > t.quantity
        }
        let priority = order.filter(continued) + order.filter { !continued($0) }
        // 続きがあるときは、別の段ボールのレンガ積みで土台を先取りしない。
        var placed = mixedPalletBase(continued(priority[0]) ? [priority[0]] : priority)
        let baseID = placed.first?.typeID
        var split = priority.contains { $0.id == baseID && $0.quantity > placed.count }
        var deferred: [CargoType] = []
        for t in priority where t.id != baseID {
            let trial = place([t], base: placed, center: false)
            guard trial.placed.count > placed.count else { continue }
            if trial.unplaced.isEmpty || placed.isEmpty {
                placed = trial.placed
                split = split || !trial.unplaced.isEmpty
            } else if !split {
                deferred.append(t)
            }
        }
        // まとまる種類を確定してから、単独でも一台に収まらない種類だけで隙間を埋める。
        if !split {
            for t in deferred {
                guard !pack([t]).unplaced.isEmpty else { continue }
                let trial = place([t], base: placed, center: false)
                if trial.placed.count > placed.count {
                    placed = trial.placed
                    break
                }
            }
        }
        var remaining = Dictionary(uniqueKeysWithValues: order.map { ($0.id, $0.quantity) })
        for p in placed { remaining[p.typeID, default: 0] -= 1 }
        return Result(placed: centered(placed), unplaced: remaining.filter { $0.value > 0 })
    }

    private func place(_ order: [CargoType], base: [Placed], center: Bool) -> Result {
        // 組み付け済みの箱も重量、衝突判定、次の配置候補に反映する。
        var placed = base
        var weight = base.reduce(0) { $0 + (types[$1.typeID]?.weightKg ?? 0) }
        // 重心の計算用（重さ × 中心位置の合計）
        var momentX = base.reduce(0.0) { $0 + (types[$1.typeID]?.weightKg ?? 0) * ($1.x + $1.dx / 2) }
        var momentY = base.reduce(0.0) { $0 + (types[$1.typeID]?.weightKg ?? 0) * ($1.y + $1.dy / 2) }
        // 接触面積を比較する探索だけは、同点時の判定のため元の追加順を維持する。
        let clustered = options.groupByType && mode == .wall && container.category != .pallet
        var points = Self.initialPoints(placed)
        if !clustered { points.sort { score($0) < score($1) } }
        var unplaced: [UUID: Int] = [:]
        // 近くの荷物だけを調べるための升目（荷物が多いときの計算を速くする）
        let grid = SpatialGrid(cell: max(100, min(L, W) / 12))
        for p in placed { grid.add(p) }

        for t in order {
            // 種類ごとに積む：同じ種類どうしが面で接してひとかたまりになる場所を優先する
            let dims = t.orientations
            var bounds = TypeBounds()
            if options.groupByType {
                for p in placed where p.typeID == t.id { bounds.include(p) }
            }
            let already = base.filter { $0.typeID == t.id }.count
            var left = max(0, t.quantity - already)
            // この種類がもう入らないと分かった候補点（ぶつかる・はみ出す）。荷物は増える一方なので二度と試さない
            var dead = Set<SIMD3<Double>>()
            while left > 0 {
                if weight + t.weightKg > container.maxLoadKg + 0.001 { break }
                // 種類ごとに積むときは、奥から詰める置き方でかたまりを作る（平らに広げると次の種類の場所がなくなるため）
                var spot: Placed?
                if mode == .flat || container.category == .pallet {
                    // パレットはどちらの積み方でも、同じ段で隙間なく（周りの荷物やパレットの端にぴったり）並べる
                    // 平らに積む：高さをそろえるのが最優先。そのうえで種類ごとにまとめる
                    spot = findBalancedSpot(t, dims: dims, grid: grid, points: points,
                                            weight: weight, momentX: momentX, momentY: momentY, dead: &dead,
                                            hasSame: !bounds.empty)
                } else {
                    if !bounds.empty {
                        spot = clusterSpot(t, dims: dims, grid: grid, points: points, bounds: bounds, dead: &dead)
                    }
                    if spot == nil {
                        let ordered = clustered ? points.sorted { score($0) < score($1) } : points
                        spot = findSpot(t, dims: dims, grid: grid, points: ordered, dead: &dead)
                    }
                }
                guard var p = spot else { break }
                // 候補には一時IDを使い、採用した荷物だけに一意なIDを発行する。
                p.id = UUID()
                if options.groupByType { bounds.include(p) }
                placed.append(p)
                grid.add(p)
                weight += t.weightKg
                momentX += t.weightKg * (p.x + p.dx / 2)
                momentY += t.weightKg * (p.y + p.dy / 2)
                left -= 1
                addPoints(after: p, to: &points, grid: grid, ordered: !clustered)
            }
            if left > 0 { unplaced[t.id] = left }
        }
        if (mode == .flat || container.category == .pallet) && center { placed = centered(placed) }
        return Result(placed: placed, unplaced: unplaced)
    }

    /// 種類ごとに奥行きを確保する。全数が入らないときは通常の探索で隙間も使う。
    private func groupedRows(_ order: [CargoType]) -> [Placed]? {
        let total = order.reduce(0.0) { $0 + Double($1.quantity) * $1.weightKg }
        guard total <= container.maxLoadKg + 0.001 else { return nil }
        struct Block {
            let cargo: CargoType
            let size: SIMD3<Double>
            let columns: Int
            let rows: Int
            var depth: Double { Double(rows) * size.x }
        }

        func plan(height: Double) -> [Block]? {
            var blocks: [Block] = []
            var depth = 0.0
            for t in order where t.quantity > 0 {
                var best: Block?
                for d in t.orientations {
                    guard d.x > 0, d.y > 0, d.z > 0, d.y <= W, d.z <= height else { continue }
                    let columns = Int(min(Double(t.quantity), W / d.y))
                    let layers = t.stackable ? Int(min(Double(t.quantity), height / d.z)) : 1
                    let stacks = 1 + (t.quantity - 1) / layers
                    let rows = 1 + (stacks - 1) / columns
                    let block = Block(cargo: t, size: d, columns: columns, rows: rows)
                    if block.depth < (best?.depth ?? .infinity) { best = block }
                }
                guard let block = best else { return nil }
                depth += block.depth
                guard depth <= L else { return nil }
                blocks.append(block)
            }
            return blocks
        }

        guard var blocks = plan(height: H) else { return nil }
        if mode == .flat {
            // 全種類が収まる範囲で積み上げ高さを下げる。
            var low = 0.0, high = H
            for _ in 0..<16 {
                let mid = (low + high) / 2
                if let lower = plan(height: mid) {
                    blocks = lower
                    high = mid
                } else {
                    low = mid
                }
            }
        }
        var result: [Placed] = []
        var start = 0.0
        for b in blocks {
            let d = b.size
            for i in 0..<b.cargo.quantity {
                let strip = i / b.columns
                let x = start + Double(strip % b.rows) * d.x
                let y = Double(i % b.columns) * d.y
                let z = Double(strip / b.rows) * d.z
                result.append(Placed(typeID: b.cargo.id, x: x, y: y, z: z, dx: d.x, dy: d.y, dz: d.z))
            }
            start += b.depth
        }
        return mode == .flat ? centered(result) : result
    }

    /// 1 個だけ空いている場所に置く（手動モードの「追加」用）
    func placeOne(_ t: CargoType, placed: [Placed]) -> Placed? {
        var dead = Set<SIMD3<Double>>()
        let grid = SpatialGrid(cell: max(100, min(L, W) / 12))
        for p in placed { grid.add(p) }
        let points = Self.initialPoints(placed).sorted { score($0) < score($1) }
        guard var item = findSpot(t, dims: t.orientations, grid: grid, points: points, dead: &dead) else { return nil }
        item.id = UUID()
        return item
    }

    // MARK: - 候補点

    private static func initialPoints(_ placed: [Placed]) -> [SIMD3<Double>] {
        var pts: [SIMD3<Double>] = [[0, 0, 0]]
        for p in placed {
            pts.append([p.maxX, p.y, p.z]); pts.append([p.x, p.maxY, p.z]); pts.append([p.x, p.y, p.maxZ])
        }
        return pts
    }

    private func addPoints(after p: Placed, to points: inout [SIMD3<Double>], grid: SpatialGrid, ordered: Bool) {
        var new: [SIMD3<Double>] = [[p.maxX, p.y, p.z], [p.x, p.maxY, p.z]]
        if types[p.typeID]?.stackable ?? true { new.append([p.x, p.y, p.maxZ]) }
        // 床や下の荷物の上に「落とした」位置も候補にする（浮いた角を減らす）
        for q in new where q.z > 0 {
            let drop = dropZ(x: q.x, y: q.y, placed: grid.near(q.x - 1, q.y - 1, q.x + 1, q.y + 1))
            if drop < q.z { new.append([q.x, q.y, drop]) }
        }
        points.removeAll { pt in pt == [p.x, p.y, p.z] }
        for q in new where q.x < L - 1 && q.y < W - 1 && q.z < H - 1 {
            // すでに荷物の中に入っている点は捨てる
            if grid.near(q.x - 1, q.y - 1, q.x + 1, q.y + 1).contains(where: { $0.x - 0.5 < q.x && q.x < $0.maxX - 0.5 && $0.y - 0.5 < q.y && q.y < $0.maxY - 0.5 && $0.z - 0.5 < q.z && q.z < $0.maxZ - 0.5 }) { continue }
            if ordered {
                var lo = 0, hi = points.count
                let key = score(q)
                while lo < hi {
                    let mid = (lo + hi) / 2
                    if score(points[mid]) < key { lo = mid + 1 } else { hi = mid }
                }
                if lo == points.count || points[lo] != q { points.insert(q, at: lo) }
            } else if !points.contains(q) { points.append(q) }
        }
    }

    /// (x, y) の位置で真下にある一番高い面
    private func dropZ(x: Double, y: Double, placed: [Placed]) -> Double {
        var z = 0.0
        for p in placed where p.x - 0.5 <= x && x < p.maxX - 0.5 && p.y - 0.5 <= y && y < p.maxY - 0.5 {
            z = max(z, p.maxZ)
        }
        return z
    }

    // MARK: - 置き場所探し

    private func score(_ p: SIMD3<Double>) -> (Double, Double, Double) {
        // パレットと「平らに」は下の段から、それ以外は奥から壁を作るように
        (container.category == .pallet || mode == .flat) ? (p.z, p.x, p.y) : (p.x, p.z, p.y)
    }

    /// 一番低い段の置ける場所の中から、全体の重心が真ん中に一番近づく場所を選ぶ
    private func findBalancedSpot(_ t: CargoType, dims: [SIMD3<Double>], grid: SpatialGrid, points: [SIMD3<Double>],
                                  weight: Double, momentX: Double, momentY: Double,
                                  dead: inout Set<SIMD3<Double>>, hasSame: Bool) -> Placed? {
        let cx = L / 2, cy = W / 2
        let total = weight + t.weightKg
        // 候補（置き方, 重心のずれ, 周りとの接し具合, 同じ種類と接する面積）
        var cands: [(Placed, Double, Double, Double)] = []
        let preferTouch = container.category == .pallet && hasSame
        var level: Double?
        for pt in points where !dead.contains(pt) {
            if let lv = level, pt.z > lv + 0.5 { break }   // 一段上の候補までは見ない
            var allBlocked = true
            for d in dims {
                let c = Placed(id: t.id, typeID: t.id, x: pt.x, y: pt.y, z: pt.z, dx: d.x, dy: d.y, dz: d.z)
                if c.maxX > L + 0.5 || c.maxY > W + 0.5 || c.maxZ > H + 0.5 { continue }
                let local = grid.near(c.x, c.y, c.maxX, c.maxY)
                if blocked(c, placed: local) { continue }
                allBlocked = false
                guard supported(c, placed: local, fullMixedSupport: container.category == .pallet) else { continue }
                if level == nil && !preferTouch { level = pt.z }
                let gx = total > 0 ? (momentX + t.weightKg * (c.x + c.dx / 2)) / total : c.x + c.dx / 2
                let gy = total > 0 ? (momentY + t.weightKg * (c.y + c.dy / 2)) / total : c.y + c.dy / 2
                // 重心のずれ（入れ物の大きさで割ってそろえる）
                let dev = ((gx - cx) / L * (gx - cx) / L + (gy - cy) / W * (gy - cy) / W).squareRoot()
                let neighbors = grid.near(c.x - 1, c.y - 1, c.maxX + 1, c.maxY + 1)
                let sameArea = hasSame ? sameFaceArea(c, neighbors) : 0
                // 同じ種類に接する候補が見つかるまでは、上の段も調べる。
                if preferTouch && sameArea > 0 && level == nil {
                    cands.removeAll()
                    level = pt.z
                }
                if preferTouch && level != nil && sameArea == 0 { continue }
                cands.append((c, dev, contact(c, neighbors: neighbors), sameArea))
            }
            if allBlocked { dead.insert(pt) }
        }
        guard !cands.isEmpty else { return nil }
        // ① 高さをそろえるのが最優先：上の面がいちばん低くなる置き方だけを残す
        let lowTop = cands.map { $0.0.maxZ }.min()!
        let flat = cands.filter { $0.0.maxZ <= lowTop + 1 }
        // ② 重心のずれがほぼ同じ（種類ごとにまとめるときは大きさの5%以内、ふだんは2%以内）
        let bestDev = flat.map(\.1).min()!
        // パレットは隙間を作らないのを重心より優先（重心は最後にまとめて真ん中へ寄せる）
        let ok = container.category == .pallet ? flat : flat.filter { $0.1 <= bestDev + (options.groupByType ? 0.05 : 0.02) }
        // ③ 種類ごとにまとめるときは同じ種類と接する面積 → ④ 壁や周りの荷物によく接する（隙間を作らない）
        return ok.max { a, b in
            if abs(a.3 - b.3) > 1 { return a.3 < b.3 }
            if abs(a.2 - b.2) > 0.001 { return a.2 < b.2 }
            if abs(a.1 - b.1) > 1e-9 { return a.1 > b.1 }
            return (a.0.x + a.0.y) > (b.0.x + b.0.y)
        }?.0
    }

    /// 荷物の4つの側面のうち、壁やほかの荷物に接している長さの割合（0〜1）
    private func contact(_ c: Placed, neighbors: [Placed]) -> Double {
        let near = neighbors
            .filter { $0.z < c.maxZ - 0.5 && c.z < $0.maxZ - 0.5 }
        func span(_ a0: Double, _ a1: Double, _ b0: Double, _ b1: Double) -> Double { max(0, min(a1, b1) - max(a0, b0)) }
        var touched = 0.0
        // 奥（x の小さい側）と手前
        for (face, isMin) in [(c.x, true), (c.maxX, false)] {
            if container.category != .pallet, (isMin && face < 0.5) || (!isMin && face > L - 0.5) { touched += c.dy; continue }
            let s = near.filter { abs((isMin ? $0.maxX : $0.x) - face) < 0.5 }.reduce(0) { $0 + span(c.y, c.maxY, $1.y, $1.maxY) }
            touched += min(c.dy, s)
        }
        // 左右（y）
        for (face, isMin) in [(c.y, true), (c.maxY, false)] {
            if container.category != .pallet, (isMin && face < 0.5) || (!isMin && face > W - 0.5) { touched += c.dx; continue }
            let s = near.filter { abs((isMin ? $0.maxY : $0.y) - face) < 0.5 }.reduce(0) { $0 + span(c.x, c.maxX, $1.x, $1.maxX) }
            touched += min(c.dx, s)
        }
        return touched / (2 * (c.dx + c.dy))
    }

    /// どの荷物もまたがない位置で前後に区切った列（奥から順の添字）
    private func separateRows(_ items: [Placed]) -> [[Int]] {
        var rows: [[Int]] = []
        var end = -Double.infinity
        for i in items.indices.sorted(by: { items[$0].x < items[$1].x }) {
            if rows.isEmpty || items[i].x >= end - 0.01 { rows.append([]) }
            rows[rows.count - 1].append(i)
            end = max(end, items[i].maxX)
        }
        return rows
    }

    /// 前後の重さをそろえる。続いた列をひとまとまりのまま、隣のまとまりと入れ替えるか前後を反転する。
    /// 列の長さの合計も、列の中の並び・段・支えも変わらないので、積める個数は減らない。
    private func lengthBalanced(_ items: [Placed]) -> [Placed] {
        func kg(_ p: Placed) -> Double { types[p.typeID]?.weightKg ?? 0 }
        let total = items.reduce(0.0) { $0 + kg($1) }
        guard total > 0 else { return items }
        var out = items
        for _ in 0..<6 {
            let rows = separateRows(out)
            guard rows.count > 1 else { break }
            let n = rows.count
            let base = out[rows[0][0]].x
            let end = out.map(\.maxX).max()!
            // 列の境目の位置と、そこまでの重さ・モーメントの累計
            let edge = rows.map { out[$0[0]].x - base } + [end - base]
            var mass = [0.0], moment = [0.0]
            for row in rows {
                mass.append(mass.last! + row.reduce(0.0) { $0 + kg(out[$1]) })
                moment.append(moment.last! + row.reduce(0.0) { $0 + kg(out[$1]) * (out[$1].x + out[$1].dx / 2 - base) })
            }
            // 全体を空きの分だけ前後にずらしても残る、重心のずれ（長さに対する割合）
            let slack = max(0, L - edge[n])
            func rest(_ m: Double) -> Double {
                let g = m / total
                return max(0, g - L / 2, L / 2 - g - slack) / L
            }
            let now = rest(moment[n])
            if now <= 0.005 { break }
            // 種類ごとに積むときは、同じ種類のかたまりの途中では切らない
            let kinds = rows.map { row in Set(row.map { out[$0].typeID }) }
            let cuts = (0...n).filter { i in
                i == 0 || i == n || !options.groupByType || kinds[i - 1].isDisjoint(with: kinds[i])
            }
            var best = (rest: now, i: 0, j: 0, k: 0)
            for a in cuts.indices {
                for b in cuts.indices where b > a {
                    let i = cuts[a], j = cuts[b]
                    // i..<j の前後を反転（k = j）
                    let turned = rest(moment[n] + (mass[j] - mass[i]) * (edge[i] + edge[j]) - 2 * (moment[j] - moment[i]))
                    if turned < best.rest - 1e-9 { best = (turned, i, j, j) }
                    for c in cuts.indices where c > b {
                        // i..<j と j..<k を入れ替え
                        let k = cuts[c]
                        let moved = rest(moment[n] + (mass[j] - mass[i]) * (edge[k] - edge[j])
                                         - (mass[k] - mass[j]) * (edge[j] - edge[i]))
                        if moved < best.rest - 1e-9 { best = (moved, i, j, k) }
                    }
                }
            }
            guard best.rest < now - 1e-4 else { break }
            let (i, j, k) = (best.i, best.j, best.k)
            if j == k {
                for q in rows[i..<j].joined() { out[q].x = 2 * base + edge[i] + edge[j] - out[q].x - out[q].dx }
            } else {
                for q in rows[i..<j].joined() { out[q].x += edge[k] - edge[j] }
                for q in rows[j..<k].joined() { out[q].x -= edge[j] - edge[i] }
            }
        }
        return out
    }

    /// 左右の重さをそろえる。前後に切り離せる列ごとに左右を反転するので、
    /// 列の中の並び・段・支えは変わらず、積める個数も減らない。
    private func sideBalanced(_ items: [Placed]) -> [Placed] {
        let total = items.reduce(0.0) { $0 + (types[$1.typeID]?.weightKg ?? 0) }
        guard total > 0 else { return items }
        let rows = separateRows(items)
        // 列ごとの左右の片寄り（重さ × 中央からの距離）
        var moments = rows.map { row in
            row.reduce(0.0) { $0 + (types[items[$1].typeID]?.weightKg ?? 0) * (items[$1].y + items[$1].dy / 2 - W / 2) }
        }
        var sum = moments.reduce(0, +)
        var out = items
        // ずれが幅の 0.5% 以内になるか、よくならなくなるまで、いちばん効く列から反転する
        while abs(sum) > total * W * 0.005 {
            guard let k = moments.indices.min(by: { abs(sum - 2 * moments[$0]) < abs(sum - 2 * moments[$1]) }),
                  abs(sum - 2 * moments[k]) < abs(sum) - 1e-6 else { break }
            for i in rows[k] { out[i].y = W - out[i].y - out[i].dy }
            sum -= 2 * moments[k]
            moments[k] = -moments[k]
        }
        return out
    }

    /// 混載時は荷物全体の重心を、外形が収まる範囲で床の中央に寄せる。
    private func centered(_ items: [Placed]) -> [Placed] {
        guard !items.isEmpty else { return items }
        let placed = container.category == .pallet ? items : sideBalanced(lengthBalanced(items))
        let minX = placed.map(\.x).min()!, maxX = placed.map(\.maxX).max()!
        let minY = placed.map(\.y).min()!, maxY = placed.map(\.maxY).max()!
        let total = placed.reduce(0.0) { $0 + (types[$1.typeID]?.weightKg ?? 0) }
        let gx: Double, gy: Double
        let pallet = container.category == .pallet
        let mixed = pallet && placed.contains { $0.typeID != placed[0].typeID }
        if (!pallet || mixed) && total > 0 {
            gx = placed.reduce(0.0) { $0 + (types[$1.typeID]?.weightKg ?? 0) * ($1.x + $1.dx / 2) } / total
            gy = placed.reduce(0.0) { $0 + (types[$1.typeID]?.weightKg ?? 0) * ($1.y + $1.dy / 2) } / total
        } else {
            gx = (minX + maxX) / 2; gy = (minY + maxY) / 2
        }
        let dx = min(max(L / 2 - gx, -minX), L - maxX)
        let dy = min(max(W / 2 - gy, -minY), W - maxY)
        let sx = pallet ? dx : dx.rounded(.towardZero)
        let sy = pallet ? dy : dy.rounded(.towardZero)
        guard sx != 0 || sy != 0 else { return placed }
        return placed.map { var p = $0; p.x += sx; p.y += sy; return p }
    }

    private func findSpot(_ t: CargoType, dims: [SIMD3<Double>], grid: SpatialGrid, points: [SIMD3<Double>],
                          dead: inout Set<SIMD3<Double>>) -> Placed? {
        for pt in points where !dead.contains(pt) {
            var allBlocked = true
            for d in dims {
                let c = Placed(id: t.id, typeID: t.id, x: pt.x, y: pt.y, z: pt.z, dx: d.x, dy: d.y, dz: d.z)
                if c.maxX > L + 0.5 || c.maxY > W + 0.5 || c.maxZ > H + 0.5 { continue }
                let local = grid.near(c.x, c.y, c.maxX, c.maxY)
                if blocked(c, placed: local) { continue }
                allBlocked = false
                if supported(c, placed: local) { return c }
            }
            // どの向きでもぶつかる・はみ出す点は、この種類では二度と試さない（支えが足りないだけの点は残す）
            if allBlocked { dead.insert(pt) }
        }
        return nil
    }

    private struct TypeBounds {
        var low = SIMD3<Double>(repeating: .infinity)
        var high = SIMD3<Double>(repeating: -.infinity)
        var empty: Bool { low.x == .infinity }
        mutating func include(_ p: Placed) {
            low = [min(low.x, p.x), min(low.y, p.y), min(low.z, p.z)]
            high = [max(high.x, p.maxX), max(high.y, p.maxY), max(high.z, p.maxZ)]
        }
    }

    /// 種類ごとに積む：同じ種類の荷物と接する面積がいちばん大きい置き場所（隙間も埋める）。
    /// 同じ種類に接する場所がなければ nil（いつもの置き方に任せる）
    private func clusterSpot(_ t: CargoType, dims: [SIMD3<Double>], grid: SpatialGrid, points: [SIMD3<Double>], bounds: TypeBounds,
                             dead: inout Set<SIMD3<Double>>) -> Placed? {
        let reach = dims.map { max($0.x, $0.y, $0.z) }.max() ?? 0
        let low = bounds.low - reach, high = bounds.high + reach
        var best: Placed?
        var bestArea = 0.0
        var bestKey = (Double.infinity, Double.infinity, Double.infinity)
        for pt in points where pt.x >= low.x && pt.x <= high.x && pt.y >= low.y && pt.y <= high.y
            && pt.z >= low.z && pt.z <= high.z && !dead.contains(pt) {
            var allBlocked = true
            for d in dims {
                let c = Placed(id: t.id, typeID: t.id, x: pt.x, y: pt.y, z: pt.z, dx: d.x, dy: d.y, dz: d.z)
                if c.maxX > L + 0.5 || c.maxY > W + 0.5 || c.maxZ > H + 0.5 { continue }
                let local = grid.near(c.x - 1, c.y - 1, c.maxX + 1, c.maxY + 1)
                if blocked(c, placed: local) { continue }
                allBlocked = false
                guard supported(c, placed: local) else { continue }
                let area = sameFaceArea(c, local)
                guard area > 0 else { continue }
                // 接する面積が大きい順。同じなら低い・奥・左を優先（隙間を下から埋める）
                let key = (c.z, c.x, c.y)
                if area > bestArea + 1 || (abs(area - bestArea) <= 1 && key < bestKey) {
                    best = c; bestArea = area; bestKey = key
                }
            }
            if allBlocked { dead.insert(pt) }
        }
        return best
    }

    /// 同じ種類の荷物と面で接している面積（mm²）
    private func sameFaceArea(_ c: Placed, _ others: [Placed]) -> Double {
        func ov(_ a0: Double, _ a1: Double, _ b0: Double, _ b1: Double) -> Double { max(0, min(a1, b1) - max(a0, b0)) }
        var a = 0.0
        for o in others where o.typeID == c.typeID {
            if abs(o.maxX - c.x) < 0.5 || abs(c.maxX - o.x) < 0.5 { a += ov(c.y, c.maxY, o.y, o.maxY) * ov(c.z, c.maxZ, o.z, o.maxZ) }
            if abs(o.maxY - c.y) < 0.5 || abs(c.maxY - o.y) < 0.5 { a += ov(c.x, c.maxX, o.x, o.maxX) * ov(c.z, c.maxZ, o.z, o.maxZ) }
            if abs(o.maxZ - c.z) < 0.5 || abs(c.maxZ - o.z) < 0.5 { a += ov(c.x, c.maxX, o.x, o.maxX) * ov(c.y, c.maxY, o.y, o.maxY) }
        }
        return a
    }

    /// はみ出す、またはほかの荷物とぶつかる
    private func blocked(_ c: Placed, placed: [Placed]) -> Bool {
        let eps = 0.5
        guard c.x >= -eps, c.y >= -eps, c.z >= -eps,
              c.maxX <= L + eps, c.maxY <= W + eps, c.maxZ <= H + eps else { return true }
        for p in placed where c.overlaps(p) { return true }
        return false
    }

    func fits(_ c: Placed, placed: [Placed], ignoring: UUID? = nil) -> Bool {
        let eps = 0.5
        guard c.x >= -eps, c.y >= -eps, c.z >= -eps,
              c.maxX <= L + eps, c.maxY <= W + eps, c.maxZ <= H + eps else { return false }
        for p in placed where p.id != ignoring {
            if c.overlaps(p) { return false }
        }
        return supported(c, placed: placed, ignoring: ignoring)
    }

    /// 底面が床、または積み重ね可能な荷物でじゅうぶん支えられているか
    func supported(_ c: Placed, placed: [Placed], ignoring: UUID? = nil,
                   fullMixedSupport: Bool = false) -> Bool {
        if c.z < 0.5 { return true }
        var area = 0.0
        var mixed = false
        for p in placed where p.id != ignoring && abs(p.maxZ - c.z) < 0.5 {
            let ox = min(c.maxX, p.maxX) - max(c.x, p.x)
            let oy = min(c.maxY, p.maxY) - max(c.y, p.y)
            guard ox > 0, oy > 0 else { continue }
            if !(types[p.typeID]?.stackable ?? true) { return false }
            if p.typeID != c.typeID { mixed = true }
            area += ox * oy
        }
        // 混載パレットでは小箱の端から大箱が張り出す配置を避ける。
        // 同種のレンガ積みには従来の支持率を適用する。
        let footprint = c.dx * c.dy
        if fullMixedSupport && mixed {
            return area >= footprint * (1 - 1e-10)
        }
        return area >= footprint * minSupport
    }

    /// (x, y) に置いたときの高さ（下にある荷物の一番高い上面）
    func restingZ(for c: Placed, placed: [Placed], ignoring: UUID?) -> Double {
        var z = 0.0
        for p in placed where p.id != ignoring {
            let ox = min(c.maxX, p.maxX) - max(c.x, p.x)
            let oy = min(c.maxY, p.maxY) - max(c.y, p.y)
            if ox > 0.5 && oy > 0.5 { z = max(z, p.maxZ) }
        }
        return z
    }
}

/// 床を升目に分けて、各升目にかかっている荷物を覚えておく。指定した範囲の近くの荷物だけを素早く取り出せる
final class SpatialGrid {
    let cell: Double
    private var buckets: [Int: [Int]] = [:]
    private(set) var items: [Placed] = []
    private var mark: [Int] = []
    private var stamp = 0

    init(cell: Double) { self.cell = cell }

    private func key(_ i: Int, _ j: Int) -> Int { i &* 73_856_093 ^ j &* 19_349_663 }
    private func range(_ a: Double, _ b: Double) -> ClosedRange<Int> {
        let lo = Int((a / cell).rounded(.down)), hi = Int((b / cell).rounded(.down))
        return lo...max(lo, hi)
    }

    func add(_ p: Placed) {
        let idx = items.count
        items.append(p)
        mark.append(0)
        for i in range(p.x, p.maxX) { for j in range(p.y, p.maxY) { buckets[key(i, j), default: []].append(idx) } }
    }

    /// (x0, y0)–(x1, y1) の範囲にかかる升目にある荷物（重複なし）
    func near(_ x0: Double, _ y0: Double, _ x1: Double, _ y1: Double) -> [Placed] {
        stamp += 1
        var out: [Placed] = []
        for i in range(x0, x1) {
            for j in range(y0, y1) {
                guard let b = buckets[key(i, j)] else { continue }
                for idx in b where mark[idx] != stamp {
                    mark[idx] = stamp
                    out.append(items[idx])
                }
            }
        }
        return out
    }
}
