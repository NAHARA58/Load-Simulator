import Foundation

/// パレットに段ボールを積むときの「組み付け」（ハイ組）。
/// 段ごとに並びを変えて上下の継ぎ目をずらし、荷崩れしにくくする。
/// ・レンガ積み（交互列積み）：向きの違う2つのかたまりに分け、1段ごとに左右を入れ替える
/// ・風車積み（ピンホイール）：4つのかたまりを風車のように回して並べ、1段ごとに回る向きを逆にする
/// 両方できるときは、たくさん積める方を使う（同じ数なら風車積み）。1段ごとに反転して継ぎ目をずらす。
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
                    for r in stride(from: maxR, through: 1, by: -1) {
                        let rv = Double(r) * v
                        for s in stride(from: maxS, through: 1, by: -1) {
                            let su = Double(s) * u
                            // 4ブロックの外形を箱の寸法で決める。中央の空き面積は
                            // |pu - rv| × |qv - su|。どちらかの辺が揃う配置だけを使う。
                            guard abs(pu - rv) < 1e-6 || abs(qv - su) < 1e-6 else { continue }
                            let n = 2 * (p * q + r * s)
                            if n <= (best?.count ?? 0) { break }
                            var rs: [R] = []
                            for i in 0..<p { for j in 0..<q {            // 左下（u 向き）
                                rs.append(R(x: Double(i) * u, y: Double(j) * v, dx: u, dy: v)) } }
                            for i in 0..<r { for j in 0..<s {            // 右下（v 向き）
                                rs.append(R(x: pu + Double(i) * v, y: Double(j) * u, dx: v, dy: u)) } }
                            for i in 0..<p { for j in 0..<q {            // 右上（u 向き）
                                rs.append(R(x: rv + Double(i) * u, y: su + Double(j) * v, dx: u, dy: v)) } }
                            for i in 0..<r { for j in 0..<s {            // 左上（v 向き）
                                rs.append(R(x: Double(i) * v, y: qv + Double(j) * u, dx: v, dy: u)) } }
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

    /// 端数の段は箱の向きを保ち、手前の箱に当たるまで各軸で詰める。
    func compactTop(_ layer: [R], count: Int) -> [R] {
        var boxes = Array(layer.prefix(count))
        for (axis, depth, cross, span) in [(\R.x, \R.dx, \R.y, \R.dy),
                                           (\R.y, \R.dy, \R.x, \R.dx)] {
            boxes.sort { $0[keyPath: axis] < $1[keyPath: axis] }
            for i in boxes.indices {
                let box = boxes[i]
                var edge = 0.0
                for other in boxes[..<i] {
                    let overlap = min(box[keyPath: cross] + box[keyPath: span],
                                      other[keyPath: cross] + other[keyPath: span])
                        - max(box[keyPath: cross], other[keyPath: cross])
                    if overlap > 1e-6 {
                        edge = max(edge, other[keyPath: axis] + other[keyPath: depth])
                    }
                }
                boxes[i][keyPath: axis] = edge
            }
        }
        return centeredLayer(boxes)
    }

    /// 反転した段でも外形の中心をパレット中央に揃える。
    func centeredLayer(_ rs: [R]) -> [R] {
        guard let minX = rs.map(\.x).min(), let minY = rs.map(\.y).min() else { return [] }
        let mx = rs.map { $0.x + $0.dx }.max() ?? 0, my = rs.map { $0.y + $0.dy }.max() ?? 0
        let ox = (L - mx - minX) / 2, oy = (W - my - minY) / 2
        return rs.map { R(x: $0.x + ox, y: $0.y + oy, dx: $0.dx, dy: $0.dy) }
    }

    /// 左右を反転した段（レンガ積みは左右が入れ替わり、風車積みは回る向きが逆になる）
    func mirrored(_ rs: [R]) -> [R] {
        rs.map { R(x: L - $0.x - $0.dx, y: $0.y, dx: $0.dx, dy: $0.dy) }
    }
}

extension Packer {
    /// 混載でも同じ箱が複数段になる場合は、単品と同じ組み付けを土台にする。
    /// 明示した積載順を追い越さず、指定がなければ缶などの小口の荷物は後から積む。
    func mixedPalletBase(_ order: [CargoType]) -> [Placed] {
        let explicitOrder = options.byWeight || options.byVolume || options.byQuantity
        for t in order {
            // ケースや袋も衝突判定は箱だが、混載時の段ボールの土台には含めない。
            switch t.cargoLabel {
            case .carton60, .carton80, .carton100, .carton120, .carton140, .carton160, .fruit, .box, nil:
                if t.parts == nil, t.quantity >= 3, let result = palletInterlock(t),
                   result.placed.contains(where: { $0.z > 0 }) {
                    return result.placed
                }
            default: break
            }
            if explicitOrder && t.weightKg <= container.maxLoadKg + 0.001 &&
                t.orientations.contains(where: {
                    $0.x <= container.lengthMM + 0.5 && $0.y <= container.widthMM + 0.5 &&
                    $0.z <= container.heightMM + 0.5
                }) { break }
        }
        return []
    }

    /// 1種類分の組み付け（レンガ積み・風車積み）を計算する。
    func palletInterlock(_ t: CargoType) -> Result? {
        guard container.category == .pallet, t.packingShape == .box, t.stackable,
              t.lengthMM > 0, t.widthMM > 0 else { return nil }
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

        // 段ごとの並び（その並びと反転を交互）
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
        // 風車積みとレンガ積みのうち、たくさん積める（積載効率がいい）方を使う。同じ数なら風車積み
        let candidates = [pin, brick].compactMap { $0 }.map { plan([$0]) }.filter(acceptable)
        var chosen: [[PalletPattern.R]]? = nil
        for c in candidates where c.reduce(0, { $0 + $1.count }) > (chosen?.reduce(0, { $0 + $1.count }) ?? -1) {
            chosen = c
        }
        guard let ls = chosen else { return nil }

        var placed: [Placed] = []
        var below: [Placed] = []
        for (k, layer) in ls.enumerated() {
            let count = min(layer.count, want - placed.count)
            guard count > 0 else { break }
            func makeLayer(_ boxes: [PalletPattern.R]) -> [Placed] {
                boxes.map { Placed(typeID: t.id, x: $0.x, y: $0.y, z: Double(k) * h,
                                   dx: $0.dx, dy: $0.dy, dz: h) }
            }
            let boxes = count == layer.count ? layer : pp.compactTop(layer, count: count)
            var next = makeLayer(boxes)
            if k > 0 && !next.allSatisfy({ supported($0, placed: below) }) {
                // 反転や中央寄せで支えが不足する場合は、直下の箱に重ねる。
                let nearest = below.sorted {
                    hypot($0.x + $0.dx / 2 - L / 2, $0.y + $0.dy / 2 - W / 2)
                        < hypot($1.x + $1.dx / 2 - L / 2, $1.y + $1.dy / 2 - W / 2)
                }
                next = makeLayer(nearest.prefix(count).map {
                    PalletPattern.R(x: $0.x, y: $0.y, dx: $0.dx, dy: $0.dy)
                })
            }
            placed += next
            below = next
        }
        let left = t.quantity - placed.count
        return Result(placed: placed, unplaced: left > 0 ? [t.id: left] : [:])
    }
}
