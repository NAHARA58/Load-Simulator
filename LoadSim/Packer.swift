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
        // パレットに段ボール1種類だけなら、できるだけ組み付け（ハイ組）で積む
        if existing.isEmpty, let r = palletInterlock(cargo) { return r }
        var placed = existing
        var weight = existing.reduce(0) { $0 + (types[$1.typeID]?.weightKg ?? 0) }
        // 重心の計算用（重さ × 中心位置の合計）
        var momentX = existing.reduce(0.0) { $0 + (types[$1.typeID]?.weightKg ?? 0) * ($1.x + $1.dx / 2) }
        var momentY = existing.reduce(0.0) { $0 + (types[$1.typeID]?.weightKg ?? 0) * ($1.y + $1.dy / 2) }
        var points = Self.initialPoints(placed)
        var unplaced: [UUID: Int] = [:]

        // 大きい（体積→底面積）順
        let order = cargo.sorted {
            let a = $0.lengthMM * $0.widthMM * $0.heightMM, b = $1.lengthMM * $1.widthMM * $1.heightMM
            return a != b ? a > b : $0.weightKg > $1.weightKg
        }
        for t in order {
            let already = existing.filter { $0.typeID == t.id }.count
            var left = max(0, t.quantity - already)
            // この種類がもう入らないと分かった候補点（ぶつかる・はみ出す）。荷物は増える一方なので二度と試さない
            var dead = Set<SIMD3<Double>>()
            while left > 0 {
                if weight + t.weightKg > container.maxLoadKg + 0.001 { break }
                let spot = mode == .flat
                    ? findBalancedSpot(t, placed: placed, points: points, weight: weight, momentX: momentX, momentY: momentY, dead: &dead)
                    : findSpot(t, placed: placed, points: points, dead: &dead)
                guard let p = spot else { break }
                placed.append(p)
                weight += t.weightKg
                momentX += t.weightKg * (p.x + p.dx / 2)
                momentY += t.weightKg * (p.y + p.dy / 2)
                left -= 1
                addPoints(after: p, to: &points, placed: placed)
            }
            if left > 0 { unplaced[t.id] = left }
        }
        if mode == .flat && existing.isEmpty { placed = centered(placed) }
        return Result(placed: placed, unplaced: unplaced)
    }

    /// 1 個だけ空いている場所に置く（手動モードの「追加」用）
    func placeOne(_ t: CargoType, placed: [Placed]) -> Placed? {
        var dead = Set<SIMD3<Double>>()
        return findSpot(t, placed: placed, points: Self.initialPoints(placed), dead: &dead)
    }

    // MARK: - 候補点

    private static func initialPoints(_ placed: [Placed]) -> [SIMD3<Double>] {
        var pts: [SIMD3<Double>] = [[0, 0, 0]]
        for p in placed {
            pts.append([p.maxX, p.y, p.z]); pts.append([p.x, p.maxY, p.z]); pts.append([p.x, p.y, p.maxZ])
        }
        return pts
    }

    private func addPoints(after p: Placed, to points: inout [SIMD3<Double>], placed: [Placed]) {
        var new: [SIMD3<Double>] = [[p.maxX, p.y, p.z], [p.x, p.maxY, p.z]]
        if types[p.typeID]?.stackable ?? true { new.append([p.x, p.y, p.maxZ]) }
        // 床や下の荷物の上に「落とした」位置も候補にする（浮いた角を減らす）
        for q in new where q.z > 0 {
            let drop = dropZ(x: q.x, y: q.y, placed: placed)
            if drop < q.z { new.append([q.x, q.y, drop]) }
        }
        points.removeAll { pt in pt == [p.x, p.y, p.z] }
        for q in new where q.x < L - 1 && q.y < W - 1 && q.z < H - 1 {
            // すでに荷物の中に入っている点は捨てる
            if placed.contains(where: { $0.x - 0.5 < q.x && q.x < $0.maxX - 0.5 && $0.y - 0.5 < q.y && q.y < $0.maxY - 0.5 && $0.z - 0.5 < q.z && q.z < $0.maxZ - 0.5 }) { continue }
            if !points.contains(q) { points.append(q) }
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
    private func findBalancedSpot(_ t: CargoType, placed: [Placed], points: [SIMD3<Double>],
                                  weight: Double, momentX: Double, momentY: Double,
                                  dead: inout Set<SIMD3<Double>>) -> Placed? {
        let sorted = points.sorted { a, b in
            if a.z != b.z { return a.z < b.z }
            if a.x != b.x { return a.x < b.x }
            return a.y < b.y
        }
        let dims = t.orientations
        let cx = L / 2, cy = W / 2
        let total = weight + t.weightKg
        var best: Placed?
        var bestScore = Double.infinity
        var level: Double?
        for pt in sorted where !dead.contains(pt) {
            if let lv = level, pt.z > lv + 0.5 { break }   // 一段上の候補までは見ない
            var allBlocked = true
            for d in dims {
                let c = Placed(typeID: t.id, x: pt.x, y: pt.y, z: pt.z, dx: d.x, dy: d.y, dz: d.z)
                if !blocked(c, placed: placed) { allBlocked = false }
                guard fits(c, placed: placed) else { continue }
                if level == nil { level = pt.z }
                let gx = total > 0 ? (momentX + t.weightKg * (c.x + c.dx / 2)) / total : c.x + c.dx / 2
                let gy = total > 0 ? (momentY + t.weightKg * (c.y + c.dy / 2)) / total : c.y + c.dy / 2
                // 重心のずれ（入れ物の大きさで割ってそろえる）＋ 少しだけ奥・左を優先して隙間を作りにくくする
                let sc = pow((gx - cx) / L, 2) + pow((gy - cy) / W, 2) + (c.x / L + c.y / W) * 0.0005
                if sc < bestScore { bestScore = sc; best = c }
            }
            if allBlocked { dead.insert(pt) }
        }
        return best
    }

    /// 荷物全体を、入れ物の床の真ん中に寄せる（並びは変えずにまとめて動かす）
    private func centered(_ placed: [Placed]) -> [Placed] {
        guard !placed.isEmpty else { return placed }
        let minX = placed.map(\.x).min()!, maxX = placed.map(\.maxX).max()!
        let minY = placed.map(\.y).min()!, maxY = placed.map(\.maxY).max()!
        let sx = ((L - (maxX - minX)) / 2 - minX).rounded(.down)
        let sy = ((W - (maxY - minY)) / 2 - minY).rounded(.down)
        guard sx > 0.5 || sy > 0.5 else { return placed }
        return placed.map { var p = $0; p.x += max(0, sx); p.y += max(0, sy); return p }
    }

    private func findSpot(_ t: CargoType, placed: [Placed], points: [SIMD3<Double>],
                          dead: inout Set<SIMD3<Double>>) -> Placed? {
        let sorted = points.sorted { a, b in
            let sa = score(a), sb = score(b)
            if sa.0 != sb.0 { return sa.0 < sb.0 }
            if sa.1 != sb.1 { return sa.1 < sb.1 }
            return sa.2 < sb.2
        }
        let dims = t.orientations
        for pt in sorted where !dead.contains(pt) {
            var allBlocked = true
            for d in dims {
                let c = Placed(typeID: t.id, x: pt.x, y: pt.y, z: pt.z, dx: d.x, dy: d.y, dz: d.z)
                if blocked(c, placed: placed) { continue }
                allBlocked = false
                if supported(c, placed: placed) { return c }
            }
            // どの向きでもぶつかる・はみ出す点は、この種類では二度と試さない（支えが足りないだけの点は残す）
            if allBlocked { dead.insert(pt) }
        }
        return nil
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
    func supported(_ c: Placed, placed: [Placed], ignoring: UUID? = nil) -> Bool {
        if c.z < 0.5 { return true }
        var area = 0.0
        for p in placed where p.id != ignoring && abs(p.maxZ - c.z) < 0.5 {
            let ox = min(c.maxX, p.maxX) - max(c.x, p.x)
            let oy = min(c.maxY, p.maxY) - max(c.y, p.y)
            guard ox > 0, oy > 0 else { continue }
            if !(types[p.typeID]?.stackable ?? true) { return false }
            area += ox * oy
        }
        return area >= c.dx * c.dy * minSupport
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
