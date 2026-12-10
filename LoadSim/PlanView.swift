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
                Text(tr("← スワイプで回転 →", "← swipe to rotate →")).font(.caption2).foregroundStyle(.secondary)
            }
            TransportCarousel(page: $page) { g in pickerGroup = g } card: { g in transportCard(g) }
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
                LineArt(name: "IconBox")
                    .frame(maxWidth: 150, maxHeight: 120)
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
            Menu {
                ForEach(PackMode.allCases) { m in
                    Button { autoPackAndShow(m) } label: { Label(m.label, systemImage: m.icon) }
                }
            } label: {
                HStack {
                    if busy { ProgressView() }
                    Label(tr("自動で積む", "Auto-load"), systemImage: "wand.and.stars")
                    Image(systemName: "chevron.up").font(.caption2)
                }
                .frame(maxWidth: .infinity)
            }
            .menuStyle(.button)
            .buttonStyle(.borderedProminent)
            .disabled(store.cargo.isEmpty || busy)
        }
        .controlSize(.large)
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func autoPackAndShow(_ mode: PackMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: "packMode")
        busy = true
        let container = store.container
        let cargo = store.cargo
        let types = Dictionary(uniqueKeysWithValues: cargo.map { ($0.id, $0) })
        Task.detached(priority: .userInitiated) {
            let r = Packer(container: container, types: types, mode: mode).pack(cargo)
            await MainActor.run {
                store.placed = r.placed
                busy = false
                goLoad = true
            }
        }
    }
}

/// 輸送機器のカードを輪の上に立体的に並べ、左右のスワイプで回す
struct TransportCarousel<Card: View>: View {
    @Binding var page: TransportGroup
    let onTapFront: (TransportGroup) -> Void
    @ViewBuilder let card: (TransportGroup) -> Card
    @State private var drag: CGFloat = 0   // カード何枚分ずらしているか

    private let items = TransportGroup.allCases

    var body: some View {
        GeometryReader { geo in
            let n = Double(items.count)
            let step = max(geo.size.width * 0.45, 1)
            let index = Double(items.firstIndex(of: page) ?? 0)
            let current = index - Double(drag)
            ZStack {
                ForEach(Array(items.enumerated()), id: \.element) { i, g in
                    let rel = Self.relative(Double(i), current, n)
                    let angle = rel * 2 * Double.pi / n
                    let depth = (cos(angle) + 1) / 2          // 1：手前、0：奥
                    card(g)
                        .frame(width: geo.size.width * 0.58, height: geo.size.height * 0.92)
                        .rotation3DEffect(.degrees(-rel * 360 / n * 0.55), axis: (x: 0, y: 1, z: 0), perspective: 0.6)
                        .scaleEffect(0.55 + 0.45 * depth)
                        .offset(x: sin(angle) * geo.size.width * 0.36)
                        .opacity(0.25 + 0.75 * depth)
                        .zIndex(depth)
                        .onTapGesture {
                            if abs(rel) < 0.5 {
                                onTapFront(g)
                            } else {
                                withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) { page = g }
                            }
                        }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { v in drag = v.translation.width / step }
                    .onEnded { v in
                        let steps = Int((v.predictedEndTranslation.width / step).rounded())
                        let count = items.count
                        let newIndex = ((Int(index) - steps) % count + count) % count
                        withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) {
                            page = items[newIndex]
                            drag = 0
                        }
                    }
            )
        }
    }

    /// i 番目のカードが正面から何枚分ずれているか（-n/2〜n/2 に回り込ませる）
    static func relative(_ i: Double, _ current: Double, _ n: Double) -> Double {
        var r = (i - current).truncatingRemainder(dividingBy: n)
        if r > n / 2 { r -= n }
        if r < -n / 2 { r += n }
        return r
    }
}

/// 輸送機器の絵（線画。暗い画面でも見えるよう白い下地の上に描く）
struct TransportIcon: View {
    let group: TransportGroup
    var body: some View {
        LineArt(name: {
            switch group {
            case .truck: return "IconTruck"
            case .container: return "IconContainer"
            case .pallet: return "IconPallet"
            case .free: return "IconFree"
            }
        }())
    }
}

struct LineArt: View {
    let name: String
    var body: some View {
        Image(name)
            .resizable()
            .scaledToFit()
            .padding(6)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 8))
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
                            TransportIcon(group: g).frame(width: 40, height: 32)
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
        store.placed = Packer(container: c, types: types, mode: PackMode.saved).pack(store.cargo).placed
    }

    func findSmallest() async {
        let cargo = store.cargo
        guard !cargo.isEmpty else { smallest = [:]; searched = false; return }
        searching = true
        // 入力中に何度も計算しないよう少し待つ
        try? await Task.sleep(nanoseconds: 400_000_000)
        if Task.isCancelled { return }
        let mode = PackMode.saved
        let result = await Task.detached(priority: .userInitiated) { () -> [TransportGroup: ContainerSpec] in
            var out: [TransportGroup: ContainerSpec] = [:]
            for g in [TransportGroup.truck, .container, .pallet] {
                if let c = Self.smallestFitting(cargo, in: g, mode: mode) { out[g] = c }
            }
            return out
        }.value
        if Task.isCancelled { return }
        smallest = result
        searching = false
        searched = true
    }

    nonisolated static func smallestFitting(_ cargo: [CargoType], in group: TransportGroup, mode: PackMode) -> ContainerSpec? {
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
            if Packer(container: c, types: types, mode: mode).pack(cargo).placed.count == total { return c }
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
