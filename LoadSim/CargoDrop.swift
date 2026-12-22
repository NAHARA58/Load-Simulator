import Foundation

/// 追加の荷台の原点は、1台目の原点からの距離（mm）。荷物の保存座標は各荷台の内側を基準にする。
struct ExtraBed {
    let id: UUID
    let offset: SIMD2<Double>
    let container: ContainerSpec

    func contains(_ center: SIMD2<Double>) -> Bool {
        let p = center - offset
        return p.x >= 0 && p.x <= container.lengthMM && p.y >= 0 && p.y <= container.widthMM
    }

    func intersects(_ p: Placed) -> Bool {
        p.x < offset.x + container.lengthMM - 0.5 && p.maxX > offset.x + 0.5 &&
        p.y < offset.y + container.widthMM - 0.5 && p.maxY > offset.y + 0.5
    }
}

/// ドラッグ中は移動先が変わったときだけ、判定用の荷物と残り重量を集計する。
struct CargoDrop {
    let bed: ExtraBed?
    let container: ContainerSpec
    let inside: [Placed]
    let outside: [Placed]
    let packer: Packer
    let beds: [ExtraBed]
    let overweight: Bool
    var allowFloor = true

    @MainActor
    init(store: PlanStore, bed: ExtraBed?, beds: [ExtraBed], moving: [Placed]) {
        self.bed = bed
        self.beds = beds
        let spec = bed?.container ?? store.container
        container = spec
        let ids = Set(moving.map(\.id))
        let pool = store.items(in: bed?.id).filter { !ids.contains($0.id) }
        inside = pool.filter { !$0.outside }
        outside = pool.filter(\.outside)
        let types = Dictionary(uniqueKeysWithValues: store.cargo.map { ($0.id, $0) })
        packer = Packer(container: spec, types: types)
        let load = inside.reduce(0.0) { $0 + (types[$1.typeID]?.weightKg ?? 0) }
        let added = moving.reduce(0.0) { $0 + (types[$1.typeID]?.weightKg ?? 0) }
        overweight = load + added > spec.maxLoadKg + 0.001
    }

    func fitsInside(_ p: Placed) -> Bool {
        p.x >= -0.5 && p.y >= -0.5 && p.maxX <= container.lengthMM + 0.5 && p.maxY <= container.widthMM + 0.5
    }

    /// 床への移動は1台目の座標で扱い、どの荷台にもまたがらないことを確認する。
    func fitsOutside(_ p: Placed) -> Bool {
        guard allowFloor, bed == nil else { return false }
        let touchesMain = p.x < container.lengthMM - 0.5 && p.maxX > 0.5 &&
            p.y < container.widthMM - 0.5 && p.maxY > 0.5
        return !touchesMain && !beds.contains { $0.intersects(p) }
    }

    func settle(_ item: Placed) -> Placed? {
        var c = item
        if fitsInside(c) {
            guard !overweight else { return nil }
            c.outside = false
            c.z = packer.restingZ(for: c, placed: inside, ignoring: nil)
            guard packer.fits(c, placed: inside) else { return nil }
        } else {
            guard fitsOutside(c) else { return nil }
            c.outside = true
            c.z = packer.restingZ(for: c, placed: outside, ignoring: nil)
            if outside.contains(where: { c.overlaps($0) }) { return nil }
        }
        return c
    }
}
