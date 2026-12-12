import Foundation

/// パレットに段ボールを積むときの「組み付け」（ハイ組）。
/// 段ごとに並びを変えて上下の継ぎ目をずらし、荷崩れしにくくする。
/// ・レンガ積み（交互列積み）：向きの違う2つのかたまりに分け、1段ごとに左右を入れ替える
/// ・風車積み（ピンホイール）：4つのかたまりを風車のように回して並べ、1段ごとに回る向きを逆にする
/// 両方できるときは、段ごとに交互に使う。片方しかできないときはそれだけを使う。
/// どちらもできない（または置ける数が減って積みきれなくなる）ときは nil を返し、普通の自動積込に任せる。
struct PalletPattern {
    struct R { var x, y, dx, dy: Double }

    let L: Double, W: Double
    let a: Double, b: Double   // 箱の長さ・幅（上から見た大きさ）

    // MARK: 1段の並べ方

    /// 全部同じ向き（ブロック積み）で並べたときの数
    var blockCount: Int {
        max(Int(L / a) * Int(W / b), Int(L / b) * Int(W / a))
    }

    /// レンガ積み：左側を a 向き、右側を b 向きで並べる（縦に分ける形と、横に分ける形の両方を試す）
    func brick() -> [R]? {
        var best: [R]? = nil
        func consider(_ rs: [R]) {
            guard interlocks(rs) else { return }
            if rs.count > (best?.count ?? 0) { best = rs }
        }
        for (u, v) in [(a, b), (b, a)] {
            // 縦に分ける：x 方向に [u 向きのかたまり | v 向きのかたまり]
            let maxP = Int(L / u)
            if maxP >= 1 {
                for p in 1...maxP {
                    let rows1 = Int(W / v)
                    let restL = L - Double(p) * u
                    let cols2 = Int(restL / v), rows2 = Int(W / u)
                    guard rows1 > 0, cols2 > 0, rows2 > 0 else { continue }
                    var rs: [R] = []
                    for i in 0..<p { for j in 0..<rows1 { rs.append(R(x: Double(i) * u, y: Double(j) * v, dx: u, dy: v)) } }
                    let x0 = Double(p) * u
                    for i in 0..<cols2 { for j in 0..<rows2 { rs.append(R(x: x0 + Double(i) * v, y: Double(j) * u, dx: v, dy: u)) } }
                    consider(rs)
                }
            }
            // 横に分ける：y 方向に [u 向き | v 向き]
            let maxQ = Int(W / v)
            if maxQ >= 1 {
                for q in 1...maxQ {
                    let cols1 = Int(L / u)
                    let restW = W - Double(q) * v
                    let rows2 = Int(restW / u), cols2 = Int(L / v)
                    guard cols1 > 0, rows2 > 0, cols2 > 0 else { continue }
                    var rs: [R] = []
                    for i in 0..<cols1 { for j in 0..<q { rs.append(R(x: Double(i) * u, y: Double(j) * v, dx: u, dy: v)) } }
                    let y0 = Double(q) * v
                    for i in 0..<cols2 { for j in 0..<rows2 { rs.append(R(x: Double(i) * v, y: y0 + Double(j) * u, dx: v, dy: u)) } }
                    consider(rs)
                }
            }
        }
        return best
    }

    /// 風車積み：左下・右上を u 向き、右下・左上を v 向きのかたまりにして、真ん中を囲むように並べる
    func pinwheel() -> [R]? {
        var best: [R]? = nil
        for (u, v) in [(a, b), (b, a)] {
            let cap = 30
            let maxP = min(cap, Int(L / u)), maxQ = min(cap, Int(W / v))
            guard maxP >= 1, maxQ >= 1 else { continue }
            for p in 1...maxP {
                for q in 1...maxQ {
                    let pu = Double(p) * u, qv = Double(q) * v
                    let maxR = min(cap, Int((L - pu) / v)), maxS = min(cap, Int((W - qv) / u))
                    guard maxR >= 1, maxS >= 1 else { continue }
                    // 左下と右上がぶつからない
                    if 2 * pu > L + 0.5 && 2 * qv > W + 0.5 { continue }
                    for r in stride(from: maxR, through: 1, by: -1) {
                        let rv = Double(r) * v
                        for s in stride(from: maxS, through: 1, by: -1) {
                            let su = Double(s) * u
                            // 右下と左上がぶつからない
                            if rv > pu + 0.5 && 2 * su > W + 0.5 { continue }
                            let n = 2 * (p * q + r * s)
                            if n <= (best?.count ?? 0) { break }
                            var rs: [R] = []
                            for i in 0..<p { for j in 0..<q {            // 左下（u 向き）
                                rs.append(R(x: Double(i) * u, y: Double(j) * v, dx: u, dy: v)) } }
                            for i in 0..<r { for j in 0..<s {            // 右下（v 向き）
                                rs.append(R(x: pu + Double(i) * v, y: Double(j) * u, dx: v, dy: u)) } }
                            for i in 0..<p { for j in 0..<q {            // 右上（u 向き）
                                rs.append(R(x: L - pu + Double(i) * u, y: W - qv + Double(j) * v, dx: u, dy: v)) } }
                            for i in 0..<r { for j in 0..<s {            // 左上（v 向き）
                                rs.append(R(x: Double(i) * v, y: W - su + Double(j) * u, dx: v, dy: u)) } }
                            if valid(rs) && interlocks(rs) { best = rs }
                        }
                    }
                }
            }
        }
        return best
    }

    // MARK: 判定

    private func valid(_ rs: [R]) -> Bool {
        for (i, p) in rs.enumerated() {
            if p.x < -0.5 || p.y < -0.5 || p.x + p.dx > L + 0.5 || p.y + p.dy > W + 0.5 { return false }
            for q in rs[(i + 1)...] where p.x < q.x + q.dx - 0.5 && q.x < p.x + p.dx - 0.5
                && p.y < q.y + q.dy - 0.5 && q.y < p.y + p.dy - 0.5 { return false }
        }
        return true
    }

    /// 反転した段と重ねたとき、並びが変わる（継ぎ目がずれる）なら組み付けになっている
    private func interlocks(_ rs: [R]) -> Bool {
        let m = mirrored(centeredLayer(rs))
        let c = centeredLayer(rs)
        func key(_ r: R) -> String { "\(Int(r.x.rounded())),\(Int(r.y.rounded())),\(Int(r.dx)),\(Int(r.dy))" }
        return Set(m.map(key)) != Set(c.map(key))
    }

    // MARK: 段の位置合わせ

    /// 段をパレットの真ん中に寄せる
    func centeredLayer(_ rs: [R]) -> [R] {
        let mx = rs.map { $0.x + $0.dx }.max() ?? 0, my = rs.map { $0.y + $0.dy }.max() ?? 0
        let ox = (L - mx) / 2, oy = (W - my) / 2
        return rs.map { R(x: $0.x + ox, y: $0.y + oy, dx: $0.dx, dy: $0.dy) }
    }

    /// 左右を反転した段（レンガ積みは左右が入れ替わり、風車積みは回る向きが逆になる）
    func mirrored(_ rs: [R]) -> [R] {
        rs.map { R(x: L - $0.x - $0.dx, y: $0.y, dx: $0.dx, dy: $0.dy) }
    }
}

extension Packer {
    /// パレットに1種類の段ボールだけを積むとき、組み付け（ハイ組）で積む。できなければ nil
    func palletInterlock(_ cargo: [CargoType]) -> Result? {
        guard container.category == .pallet else { return nil }
        let active = cargo.filter { $0.quantity > 0 }
        guard active.count == 1, let t = active.first, t.shape == .box, t.stackable else { return nil }
        let a = t.lengthMM, b = t.widthMM, h = t.heightMM
        guard abs(a - b) > 0.5, h > 0 else { return nil }   // 正方形の箱は向きを変えても同じ
        let L = container.lengthMM, W = container.widthMM
        let layers = Int(container.heightMM / h)
        guard layers >= 2 else { return nil }                 // 1段だけなら組む意味がない

        let pp = PalletPattern(L: L, W: W, a: a, b: b)
        let brick = pp.brick().map(pp.centeredLayer)
        let pin = pp.pinwheel().map(pp.centeredLayer)

        // 重さの上限まで含めて積みたい個数
        let byWeight = t.weightKg > 0 ? Int((container.maxLoadKg + 0.001) / t.weightKg) : Int.max
        let want = min(t.quantity, byWeight)
        let blockCapacity = pp.blockCount * layers

        // 段ごとの並び（両方できれば交互、片方ならその並びと反転を交互）
        func plan(_ base: [[PalletPattern.R]]) -> [[PalletPattern.R]] {
            (0..<layers).map { k in
                let p = base[k % base.count]
                return (k / base.count) % 2 == 1 ? pp.mirrored(p) : p
            }
        }
        // 組み付けで積める個数が、全部同じ向きで積む場合より少なくなり、しかも積みきれなくなるならやめる
        func acceptable(_ ls: [[PalletPattern.R]]) -> Bool {
            let cap = ls.reduce(0) { $0 + $1.count }
            return cap >= want || cap >= blockCapacity
        }
        var chosen: [[PalletPattern.R]]? = nil
        if let br = brick, let pw = pin, acceptable(plan([pw, br])) {
            chosen = plan([pw, br])
        } else {
            let singles = [pin, brick].compactMap { $0 }.map { plan([$0]) }.filter(acceptable)
            chosen = singles.max { $0.reduce(0) { $0 + $1.count } < $1.reduce(0) { $0 + $1.count } }
        }
        guard let ls = chosen else { return nil }

        var placed: [Placed] = []
        outer: for (k, layer) in ls.enumerated() {
            for r in layer {
                if placed.count >= want { break outer }
                placed.append(Placed(typeID: t.id, x: r.x, y: r.y, z: Double(k) * h, dx: r.dx, dy: r.dy, dz: h))
            }
        }
        let left = t.quantity - placed.count
        return Result(placed: placed, unplaced: left > 0 ? [t.id: left] : [:])
    }
}
