import SwiftUI

@main
struct LoadSimApp: App {
    @StateObject private var store = PlanStore()
    @AppStorage("lang") private var lang = "auto"

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(store)
                .id(lang)  // 言語を変えたら画面を作り直す
        }
    }
}

// MARK: - ホーム画面（上半分：輸送機器／下半分：荷物）

struct HomeView: View {
    @EnvironmentObject var store: PlanStore
    @AppStorage("lang") private var lang = "auto"
    @State private var page: TransportGroup = .truck
    @State private var pickerGroup: TransportGroup?
    @State private var showDetail = false
    @State private var goCargo = false
    @State private var goLoad = false
    @State private var busy = false

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                VStack(spacing: 12) {
                    transportHalf
                        .frame(height: (geo.size.height - 12) / 2)
                    cargoHalf
                        .frame(height: (geo.size.height - 12) / 2)
                }
                .padding(.horizontal)
            }
            .safeAreaInset(edge: .bottom) { actionBar }
            .navigationTitle(tr("積付シミュレーター", "Load Simulator"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker(tr("言語", "Language"), selection: $lang) {
                            Text(tr("自動（iPhoneの設定）", "Automatic (system)")).tag("auto")
                            Text("日本語").tag("ja")
                            Text("English").tag("en")
                        }
                    } label: { Image(systemName: "globe") }
                }
            }
            .navigationDestination(isPresented: $goCargo) { CargoListView() }
            .navigationDestination(isPresented: $goLoad) { LoadView() }
            .sheet(item: $pickerGroup) { g in ContainerPicker(group: g) }
            .sheet(isPresented: $showDetail) { ContainerDetailSheet() }
            .onAppear { page = TransportGroup.of(store.container.category) }
        }
    }

    // MARK: 上半分：輸送機器（左右にスワイプして種類を選ぶ）

    private var transportHalf: some View {
        VStack(spacing: 6) {
            HStack {
                Text(tr("輸送機器", "Transport")).font(.headline)
                Spacer()
                Text(tr("← スワイプで切り替え →", "← swipe to switch →")).font(.caption2).foregroundStyle(.secondary)
            }
            TabView(selection: $page) {
                ForEach(TransportGroup.allCases) { g in
                    Button { pickerGroup = g } label: { transportCard(g) }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 4)
                        .tag(g)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))
            // 選んでいる輸送機器
            Button { showDetail = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(store.container.name).font(.subheadline).lineLimit(1)
                        Text("\(store.container.sizeText)・\(Fmt.kg(store.container.maxLoadKg))")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    Text(tr("詳細・調整", "Details")).font(.caption)
                    Image(systemName: "chevron.right").font(.caption)
                }
                .padding(10)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
            }
            .buttonStyle(.plain)
        }
    }

    private func transportCard(_ g: TransportGroup) -> some View {
        let isCurrent = TransportGroup.of(store.container.category) == g
        return VStack(spacing: 10) {
            TransportIcon(group: g)
                .frame(maxWidth: 220, maxHeight: 120)
            Text(g.label).font(.title2).bold()
            Text(isCurrent ? tr("選択中・タップで変更", "Selected · tap to change") : tr("タップして選ぶ", "Tap to choose"))
                .font(.caption).foregroundStyle(isCurrent ? Color.accentColor : .secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color(.secondarySystemBackground))
                .overlay(RoundedRectangle(cornerRadius: 16)
                    .stroke(isCurrent ? Color.accentColor : .clear, lineWidth: 2))
        )
        .padding(.bottom, 26) // ページの点の分
    }

    // MARK: 下半分：荷物

    private var cargoHalf: some View {
        Button { goCargo = true } label: {
            VStack(spacing: 10) {
                HStack {
                    Text(tr("荷物", "Cargo")).font(.headline)
                    Spacer()
                }
                Spacer(minLength: 0)
                Image(systemName: "shippingbox.fill")
                    .resizable().scaledToFit()
                    .foregroundStyle(Color(red: 0.78, green: 0.58, blue: 0.36))
                    .frame(maxWidth: 150, maxHeight: 110)
                Text(store.cargo.isEmpty ? tr("タップして荷物を追加", "Tap to add cargo")
                     : tr("\(store.cargo.count)種類・合計\(store.totalCount)個", "\(store.cargo.count) types · \(store.totalCount) items"))
                    .font(.title3).bold()
                if !store.cargo.isEmpty {
                    Text(Fmt.kg(store.cargo.reduce(0) { $0 + $1.weightKg * Double($1.quantity) }))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(12)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    // MARK: 下：積むボタン

    private var actionBar: some View {
        HStack(spacing: 10) {
            Button { goLoad = true } label: {
                Label(tr("3Dで見る", "3D view"), systemImage: "cube").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
            Button { autoPackAndShow() } label: {
                HStack {
                    if busy { ProgressView() }
                    Label(tr("自動で積む", "Auto-load"), systemImage: "wand.and.stars")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(store.cargo.isEmpty || busy)
        }
        .controlSize(.large)
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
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

/// 輸送機器の絵
struct TransportIcon: View {
    let group: TransportGroup
    var body: some View {
        switch group {
        case .truck:
            Image(systemName: "box.truck.fill").resizable().scaledToFit()
        case .free:
            Image(systemName: "cube.transparent").resizable().scaledToFit()
        case .container:
            // 海上コンテナ（波板の縦線）
            GeometryReader { g in
                let w = g.size.width, h = g.size.height
                ZStack {
                    RoundedRectangle(cornerRadius: 4).stroke(lineWidth: 4)
                    Path { p in
                        let n = 9
                        for i in 1..<n {
                            let x = w * CGFloat(i) / CGFloat(n)
                            p.move(to: CGPoint(x: x, y: h * 0.12)); p.addLine(to: CGPoint(x: x, y: h * 0.88))
                        }
                    }
                    .stroke(lineWidth: 2.5)
                    ForEach(0..<4, id: \.self) { i in
                        Rectangle().frame(width: 10, height: 10)
                            .position(x: i % 2 == 0 ? 5 : w - 5, y: i < 2 ? 5 : h - 5)
                    }
                }
            }
            .aspectRatio(2.2, contentMode: .fit)
        case .pallet:
            // パレット（天板＋桁）
            GeometryReader { g in
                let w = g.size.width, h = g.size.height
                ZStack(alignment: .top) {
                    VStack(spacing: h * 0.06) {
                        ForEach(0..<3, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 2).frame(height: h * 0.14)
                        }
                    }
                    .frame(height: h * 0.55)
                    HStack {
                        ForEach(0..<3, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 2).frame(width: w * 0.14, height: h * 0.32)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .offset(y: h * 0.62)
                }
            }
            .aspectRatio(1.8, contentMode: .fit)
        }
    }
}

// MARK: - 荷物の一覧

struct CargoListView: View {
    @EnvironmentObject var store: PlanStore
    @State private var showPresets = false
    @State private var editingID: UUID?
    @State private var smallest: [TransportGroup: ContainerSpec] = [:]
    @State private var searching = false
    @State private var searched = false

    var body: some View {
        List {
            smallestSection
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
            } footer: {
                Text(tr("合計 \(store.totalCount) 個・\(Fmt.kg(store.cargo.reduce(0) { $0 + $1.weightKg * Double($1.quantity) }))",
                        "Total \(store.totalCount) items · \(Fmt.kg(store.cargo.reduce(0) { $0 + $1.weightKg * Double($1.quantity) }))"))
            }
        }
        .navigationTitle(tr("荷物", "Cargo"))
        .toolbar { EditButton() }
        .task(id: store.cargo) { await findSmallest() }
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

extension CargoListView {
    /// この荷物が全部入る、いちばん小さい輸送機器
    @ViewBuilder
    var smallestSection: some View {
        if !store.cargo.isEmpty {
            Section {
                if searching {
                    HStack { ProgressView(); Text(tr("探しています…", "Searching…")).foregroundStyle(.secondary) }
                } else if searched {
                    ForEach([TransportGroup.truck, .container, .pallet]) { g in
                        HStack(alignment: .top, spacing: 10) {
                            TransportIcon(group: g).frame(width: 34, height: 22).foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(g.label).font(.caption).foregroundStyle(.secondary)
                                if let c = smallest[g] {
                                    Text(c.name).font(.subheadline).bold()
                                    Text("\(c.sizeText)・\(Fmt.kg(c.maxLoadKg))")
                                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                } else {
                                    Text(tr("全部は入りません", "Doesn't fit everything")).font(.subheadline).foregroundStyle(.orange)
                                }
                            }
                            Spacer()
                            if let c = smallest[g] {
                                if store.container.id == c.id && !store.container.edited {
                                    Text(tr("選択中", "Selected")).font(.caption).foregroundStyle(.green)
                                } else {
                                    Button(tr("使う", "Use")) { use(c) }.buttonStyle(.bordered).font(.caption)
                                }
                            }
                        }
                    }
                    if smallest.isEmpty {
                        Text(tr("用意している輸送機器には全部は入りません。フリーで大きさを決めるか、荷物を分けてください。",
                                "No preset fits everything. Use Custom or split the cargo."))
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
            } header: {
                Text(tr("全部入る最小の輸送機器（種類ごと）", "Smallest transport that fits all (by type)"))
            } footer: {
                Text(tr("トラック・コンテナ・パレットそれぞれで、用意している輸送機器を小さい順に自動積載で試し、全部の荷物が積載可能重量以内で入る最初のものを表示します。「使う」を押すとその輸送機器で積みます。",
                        "For trucks, containers and pallets, presets are tried smallest first with auto-loading; the first that fits everything within its max load is shown. Tap Use to load with it."))
            }
        }
    }

    func use(_ c: ContainerSpec) {
        store.container = c
        let types = Dictionary(uniqueKeysWithValues: store.cargo.map { ($0.id, $0) })
        store.placed = Packer(container: c, types: types).pack(store.cargo).placed
    }

    func findSmallest() async {
        let cargo = store.cargo
        guard !cargo.isEmpty else { smallest = [:]; searched = false; return }
        searching = true
        // 入力中に何度も計算しないよう少し待つ
        try? await Task.sleep(nanoseconds: 400_000_000)
        if Task.isCancelled { return }
        let result = await Task.detached(priority: .userInitiated) { () -> [TransportGroup: ContainerSpec] in
            var out: [TransportGroup: ContainerSpec] = [:]
            for g in [TransportGroup.truck, .container, .pallet] {
                if let c = Self.smallestFitting(cargo, in: g) { out[g] = c }
            }
            return out
        }.value
        if Task.isCancelled { return }
        smallest = result
        searching = false
        searched = true
    }

    nonisolated static func smallestFitting(_ cargo: [CargoType], in group: TransportGroup) -> ContainerSpec? {
        let total = cargo.reduce(0) { $0 + $1.quantity }
        let weight = cargo.reduce(0.0) { $0 + $1.weightKg * Double($1.quantity) }
        let volume = cargo.reduce(0.0) { $0 + $1.lengthMM * $1.widthMM * $1.heightMM / 1e9 * Double($1.quantity) }
        let types = Dictionary(uniqueKeysWithValues: cargo.map { ($0.id, $0) })
        for c in Catalog.containers.filter({ group.categories.contains($0.category) }).sorted(by: { $0.volumeM3 < $1.volumeM3 }) {
            if Task.isCancelled { return nil }
            // 明らかに入らないものは計算せずに飛ばす
            if weight > c.maxLoadKg || volume > c.volumeM3 { continue }
            let fitsEach = cargo.allSatisfy { t in
                t.orientations.contains { $0.x <= c.lengthMM && $0.y <= c.widthMM && $0.z <= c.heightMM }
            }
            if !fitsEach { continue }
            if Packer(container: c, types: types).pack(cargo).placed.count == total { return c }
        }
        return nil
    }
}

// MARK: - 選んでいる輸送機器の詳細と数値調整

struct ContainerDetailSheet: View {
    @EnvironmentObject var store: PlanStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Label(store.container.name, systemImage: store.container.category.icon)
                    ContainerInfoRows(spec: store.container)
                }
                Section(tr("数値を調整", "Adjust numbers")) {
                    ContainerAdjustView(spec: $store.container)
                }
            }
            .navigationTitle(tr("輸送機器", "Transport"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("閉じる", "Close")) { dismiss() } } }
            .keyboardDone()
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
