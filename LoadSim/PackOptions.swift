import SwiftUI

/// 自動積込で「どの荷物から先に積むか」の条件。チェックした条件を上から順に優先する
struct PackOptions: Codable, Equatable {
    var byWeight = false
    var weightDesc = true
    var byVolume = false
    var volumeDesc = true
    var byQuantity = false
    var quantityDesc = true
    /// 種類ごとにまとめて積む（ほかの種類の隙間に入れない）
    var groupByType = false

    var isDefault: Bool { !byWeight && !byVolume && !byQuantity && !groupByType }

    init() {}

    // 以前保存した設定（新しい項目がない）も読めるようにする
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        byWeight = try c.decodeIfPresent(Bool.self, forKey: .byWeight) ?? false
        weightDesc = try c.decodeIfPresent(Bool.self, forKey: .weightDesc) ?? true
        byVolume = try c.decodeIfPresent(Bool.self, forKey: .byVolume) ?? false
        volumeDesc = try c.decodeIfPresent(Bool.self, forKey: .volumeDesc) ?? true
        byQuantity = try c.decodeIfPresent(Bool.self, forKey: .byQuantity) ?? false
        quantityDesc = try c.decodeIfPresent(Bool.self, forKey: .quantityDesc) ?? true
        groupByType = try c.decodeIfPresent(Bool.self, forKey: .groupByType) ?? false
    }

    private static let key = "packOptions"
    static var saved: PackOptions {
        get {
            guard let d = UserDefaults.standard.data(forKey: key),
                  let o = try? JSONDecoder().decode(PackOptions.self, from: d) else { return PackOptions() }
            return o
        }
        set {
            if let d = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(d, forKey: key) }
        }
    }

    /// a を b より先に積むか。どの条件でも同じなら nil（いつもの順番に任せる）
    func before(_ a: CargoType, _ b: CargoType) -> Bool? {
        func cmp(_ x: Double, _ y: Double, desc: Bool) -> Bool? {
            guard abs(x - y) > 1e-9 else { return nil }
            return desc ? x > y : x < y
        }
        if byWeight, let r = cmp(a.weightKg, b.weightKg, desc: weightDesc) { return r }
        if byVolume, let r = cmp(a.lengthMM * a.widthMM * a.heightMM, b.lengthMM * b.widthMM * b.heightMM, desc: volumeDesc) { return r }
        if byQuantity, let r = cmp(Double(a.quantity), Double(b.quantity), desc: quantityDesc) { return r }
        return nil
    }
}

/// 積み方の条件を選ぶ画面
struct PackOptionsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var o = PackOptions.saved

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    row(tr("重量順に積む", "By weight"), on: $o.byWeight, desc: $o.weightDesc,
                        descLabel: tr("重い順", "Heavy first"), ascLabel: tr("軽い順", "Light first"))
                    row(tr("容積順に積む", "By volume"), on: $o.byVolume, desc: $o.volumeDesc,
                        descLabel: tr("大きい順", "Large first"), ascLabel: tr("小さい順", "Small first"))
                    row(tr("数量順に積む", "By quantity"), on: $o.byQuantity, desc: $o.quantityDesc,
                        descLabel: tr("多い順", "Most first"), ascLabel: tr("少ない順", "Fewest first"))
                } header: {
                    Text(tr("積む順番", "Loading order"))
                } footer: {
                    Text(tr("チェックした条件を上から順に優先します（重量 → 容積 → 数量）。どれもチェックしないときは、いつもの順番（「平らにバランスよく」は重い順、「奥から詰める」は大きい順）で積みます。",
                            "Checked conditions apply top to bottom (weight → volume → quantity). With none checked, the usual order is used (Flat: heavy first, Fill from the back: large first)."))
                }
                Section {
                    checkbox(tr("種類ごとに積む", "Keep each type together"), on: $o.groupByType)
                } header: {
                    Text(tr("まとめ方", "Grouping"))
                } footer: {
                    Text(tr("同じ種類の荷物どうしが面で接してひとかたまりになる場所を優先して積みます。空いている隙間も埋めます。",
                            "Packages of the same type are placed touching each other face to face as one block, while still filling gaps."))
                }
            }
            .themedList()
            .navigationTitle(tr("積み方の条件", "Loading rules"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("完了", "Done")) { PackOptions.saved = o; dismiss() }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("キャンセル", "Cancel")) { dismiss() }
                }
            }
        }
    }

    private func checkbox(_ title: String, on: Binding<Bool>) -> some View {
        Button { on.wrappedValue.toggle() } label: {
            HStack(spacing: 10) {
                Image(systemName: on.wrappedValue ? "checkmark.square.fill" : "square")
                    .font(.title3)
                    .foregroundStyle(on.wrappedValue ? Theme.accent : Theme.muted)
                Text(title).fontWeight(on.wrappedValue ? .semibold : .regular).foregroundStyle(Theme.ink)
                Spacer()
            }
        }
        .buttonStyle(.plain)
        .padding(.vertical, 4)
    }

    private func row(_ title: String, on: Binding<Bool>, desc: Binding<Bool>, descLabel: String, ascLabel: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { on.wrappedValue.toggle() } label: {
                HStack(spacing: 10) {
                    Image(systemName: on.wrappedValue ? "checkmark.square.fill" : "square")
                        .font(.title3)
                        .foregroundStyle(on.wrappedValue ? Theme.accent : Theme.muted)
                    Text(title).fontWeight(on.wrappedValue ? .semibold : .regular).foregroundStyle(Theme.ink)
                    Spacer()
                }
            }
            .buttonStyle(.plain)
            Picker(title, selection: desc) {
                Text(descLabel + tr("（降順）", " (desc)")).tag(true)
                Text(ascLabel + tr("（昇順）", " (asc)")).tag(false)
            }
            .pickerStyle(.segmented)
            .disabled(!on.wrappedValue)
            .opacity(on.wrappedValue ? 1 : 0.4)
        }
        .padding(.vertical, 4)
    }
}
