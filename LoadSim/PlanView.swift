import SwiftUI

@main
struct LoadSimApp: App {
    @StateObject private var store = PlanStore()
    @AppStorage("lang") private var lang = "auto"

    var body: some Scene {
        WindowGroup {
            PlanView()
                .environmentObject(store)
                .id(lang)  // 言語を変えたら画面を作り直す
        }
    }
}

/// メイン画面：入れ物と荷物を決めて、積む
struct PlanView: View {
    @EnvironmentObject var store: PlanStore
    @AppStorage("lang") private var lang = "auto"
    @State private var showContainerPicker = false
    @State private var showPresets = false
    @State private var editingID: UUID?
    @State private var goLoad = false
    @State private var busy = false

    var body: some View {
        NavigationStack {
            Form {
                containerSection
                cargoSection
                Section {
                    Button {
                        autoPackAndShow()
                    } label: {
                        HStack {
                            Spacer()
                            if busy { ProgressView().padding(.trailing, 6) }
                            Label(tr("自動で積んで3Dで見る", "Auto-load and view in 3D"), systemImage: "wand.and.stars")
                                .font(.headline)
                            Spacer()
                        }
                    }
                    .disabled(store.cargo.isEmpty || busy)
                    Button {
                        goLoad = true
                    } label: {
                        HStack {
                            Spacer()
                            Label(tr("3Dで見る・手で配置する", "View in 3D / place by hand"), systemImage: "cube")
                            Spacer()
                        }
                    }
                    if !store.placed.isEmpty {
                        Text(tr("積付結果：\(store.placed.count) / \(store.totalCount) 個・\(Fmt.kg(store.placedWeight))",
                                "Result: \(store.placed.count) / \(store.totalCount) items · \(Fmt.kg(store.placedWeight))"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(tr("積付シミュレーター", "Load Simulator"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker(tr("言語", "Language"), selection: $lang) {
                            Text(tr("自動（iPhoneの設定）", "Automatic (system)")).tag("auto")
                            Text("日本語").tag("ja")
                            Text("English").tag("en")
                        }
                    } label: {
                        Image(systemName: "globe")
                    }
                }
            }
            .navigationDestination(isPresented: $goLoad) { LoadView() }
            .keyboardDone()
            .sheet(isPresented: $showContainerPicker) { ContainerPicker() }
            .sheet(isPresented: $showPresets) {
                CargoPresetPicker { c in
                    store.cargo.append(c)
                    editingID = c.id
                }
            }
            .sheet(item: $editingID) { id in
                if let i = store.cargo.firstIndex(where: { $0.id == id }) {
                    CargoEditor(cargo: $store.cargo[i])
                        .onDisappear { store.syncPlacedWithCargo() }
                }
            }
        }
    }

    // MARK: - 入れ物

    private var containerSection: some View {
        let c = store.container
        return Section {
            Button { showContainerPicker = true } label: {
                HStack {
                    Image(systemName: c.category.icon).font(.title2).frame(width: 36)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(c.name).font(.headline).foregroundStyle(.primary)
                        Text(c.category.label).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                }
            }
            ContainerInfoRows(spec: c)
            DisclosureGroup(tr("数値を調整", "Adjust numbers")) {
                ContainerAdjustView(spec: $store.container)
            }
        } header: {
            Text(tr("輸送機器", "Container"))
        }
    }

    // MARK: - 荷物

    private var cargoSection: some View {
        Section {
            ForEach(store.cargo) { t in
                Button { editingID = t.id } label: {
                    HStack(spacing: 12) {
                        Image(systemName: t.shape == .box ? "shippingbox.fill" : "cylinder.fill")
                            .foregroundStyle(t.color).font(.title3).frame(width: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.name).foregroundStyle(.primary)
                            Text("\(t.sizeText)・\(Fmt.kg(t.weightKg))").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("× \(t.quantity)").font(.callout.monospacedDigit()).foregroundStyle(.primary)
                    }
                }
            }
            .onDelete { idx in
                store.cargo.remove(atOffsets: idx)
                store.syncPlacedWithCargo()
            }
            Button { showPresets = true } label: {
                Label(tr("荷物を追加", "Add cargo"), systemImage: "plus.circle.fill")
            }
        } header: {
            Text(tr("荷物", "Cargo"))
        } footer: {
            Text(tr("合計 \(store.totalCount) 個・\(Fmt.kg(store.cargo.reduce(0) { $0 + $1.weightKg * Double($1.quantity) }))",
                    "Total \(store.totalCount) items · \(Fmt.kg(store.cargo.reduce(0) { $0 + $1.weightKg * Double($1.quantity) }))"))
        }
    }

    private func autoPackAndShow() {
        busy = true
        let container = store.container
        let cargo = store.cargo
        let types = Dictionary(uniqueKeysWithValues: cargo.map { ($0.id, $0) })
        Task.detached(priority: .userInitiated) {
            let r = Packer(container: container, types: types).pack(cargo)
            await MainActor.run {
                store.placed = r.placed
                busy = false
                goLoad = true
            }
        }
    }
}

extension UUID: @retroactive Identifiable {
    public var id: UUID { self }
}

/// 入れ物の寸法・重量・確かさの表示
struct ContainerInfoRows: View {
    let spec: ContainerSpec
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(spec.category == .pallet ? tr("平面×積み高さ", "Footprint × height") : tr("内寸（奥行×幅×高さ）", "Inner L × W × H"))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(spec.accuracy.label).font(.caption2).bold()
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(spec.accuracy.color.opacity(0.18), in: Capsule())
                    .foregroundStyle(spec.accuracy.color)
            }
            Text(spec.sizeText).font(.body.monospacedDigit())
            if spec.edited {
                Text(tr("※ プリセットから数値を変更しています", "* Numbers changed from the preset"))
                    .font(.caption2).foregroundStyle(.orange)
            }
            HStack {
                Text(tr("積載可能重量", "Max load")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(Fmt.kg(spec.maxLoadKg)).font(.body.monospacedDigit())
            }
            HStack {
                Text(tr("容積", "Volume")).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(String(format: "%.2f m³", spec.volumeM3)).font(.body.monospacedDigit())
            }
            if !spec.note.isEmpty {
                Text(spec.note).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}
