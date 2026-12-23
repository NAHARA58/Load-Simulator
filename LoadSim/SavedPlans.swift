import SwiftUI

/// 保存した積付状態（輸送機器・荷物・置いた位置をまとめて）
struct SavedPlan: Codable, Identifiable {
    var id = UUID()
    var name: String
    var date: Date
    var container: ContainerSpec
    var cargo: [CargoType]
    var placed: [Placed]
    /// 追加積込み（2台目以降）
    var extras: [LoadUnit]? = nil

    var insideCount: Int { placed.filter { !$0.outside }.count }
    var totalCount: Int { cargo.reduce(0) { $0 + $1.quantity } }
}

/// 保存先：Documents/plans.json
enum PlanArchive {
    private static var url: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("plans.json")
    }

    static func load() -> [SavedPlan] {
        guard let d = try? Data(contentsOf: url),
              let a = try? JSONDecoder().decode([SavedPlan].self, from: d) else { return [] }
        return a.sorted { $0.date > $1.date }
    }

    static func save(_ a: [SavedPlan]) {
        if let d = try? JSONEncoder().encode(a) { try? d.write(to: url, options: .atomic) }
    }

    /// 同じ名前があれば上書き
    static func register(_ p: SavedPlan) {
        var a = load()
        if let i = a.firstIndex(where: { $0.name == p.name }) { a[i] = p } else { a.append(p) }
        save(a)
    }
}

/// 保存した積付状態の一覧（初期画面から開く）
struct SavedPlansView: View {
    @EnvironmentObject var store: PlanStore
    @Environment(\.dismiss) private var dismiss
    var onOpened: () -> Void
    @State private var plans = PlanArchive.load()
    @State private var pending: SavedPlan?

    var body: some View {
        NavigationStack {
            List {
                if plans.isEmpty {
                    Text(tr("まだありません。Cargo Fit Proでは、3D確認画面の保存メニューから積付状態を保存できます。",
                            "No saved plans yet. With Cargo Fit Pro, open the save menu in the 3D view to save a plan."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                ForEach(plans) { p in
                    Button { pending = p } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(p.name, systemImage: "folder.fill").font(.headline).foregroundStyle(Theme.ink)
                            Text("\(p.container.name)\((p.extras ?? []).isEmpty ? "" : tr(" ほか\((p.extras ?? []).count)", " +\((p.extras ?? []).count)"))・\(tr("積載", "loaded")) \(p.insideCount + (p.extras ?? []).reduce(0) { $0 + $1.placed.count })/\(p.totalCount)")
                                .font(.caption).foregroundStyle(.secondary)
                            Text(p.date.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption2.monospacedDigit()).foregroundStyle(Theme.muted)
                        }
                        .padding(.vertical, 4)
                    }
                }
                .onDelete { idx in
                    plans.remove(atOffsets: idx)
                    PlanArchive.save(plans)
                }
            }
            .themedList()
            .navigationTitle(tr("保存した積付状態", "Saved plans"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("閉じる", "Close")) { dismiss() } } }
            .alert(tr("今の輸送機器と荷物は、開いた内容に置き換わります。開きますか？",
                      "Your current transport and cargo will be replaced. Open it?"),
                   isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } })) {
                Button(tr("開く", "Open")) {
                    if let p = pending {
                        store.open(p)
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { onOpened() }
                    }
                    pending = nil
                }
                Button(tr("キャンセル", "Cancel"), role: .cancel) { pending = nil }
            }
        }
    }
}
