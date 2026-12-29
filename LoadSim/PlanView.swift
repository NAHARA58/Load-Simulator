import SwiftUI

@main
struct LoadSimApp: App {
    @StateObject private var store = PlanStore()
    @StateObject private var pro = ProStore()
    @Environment(\.scenePhase) private var phase
    @AppStorage("lang") private var lang = "auto"

    init() { Theme.applyAppearance() }

    var body: some Scene {
        WindowGroup {
            if UserDefaults.standard.string(forKey: "exportDemo") != nil { ExportDemo() } else if UserDefaults.standard.bool(forKey: "blankDemo") {
                CargoBlankDemo().tint(Theme.accent).preferredColorScheme(.light)
            } else {
            HomeView()
                .environmentObject(store)
                .environmentObject(pro)
                .task(id: phase) {
                    if phase == .active { await pro.refresh() }
                }
                .id(lang)  // 言語を変えたら画面を作り直す
                .tint(Theme.accent)
                .preferredColorScheme(.light)
            }
        }
    }
}

/// 空欄のある読み取り結果 → 作成 → 荷物の入力
struct CargoBlankDemo: View {
    @StateObject private var store = PlanStore()
    @StateObject private var pro = ProStore()
    @State private var made = false
    var body: some View {
        if made { HomeView().environmentObject(store).environmentObject(pro) } else {
            ScanReviewView(result: result, source: .photos, hasCargo: true, onRetake: {}) { cargo, _ in
                store.cargo = cargo
                store.placed = []
                store.extras = []
                made = true
            }
        }
    }
    private var result: ScanResult {
        func rec(_ n: String, _ l: Double?, _ w: Double?, _ h: Double?, _ kg: Double?, _ q: Double?) -> ScanDraft {
            var r = ScanRecord()
            r.name = n; r.length = l; r.width = w; r.height = h; r.weight = kg; r.quantity = q; r.lengthUnit = .cm
            return ScanDraft(record: r, guessed: .cm, strip: nil)
        }
        var out = ScanResult()
        out.guessed = .cm
        out.drafts = [rec("スチール机", 70, 140, 70, nil, nil), rec("ロッカー", 45, 90, nil, nil, 3), rec("金庫", nil, nil, nil, nil, nil),
                      rec("段ボール", 40, 30, 30, 10, 20), rec("消す荷物", 10, 10, 10, nil, 1)]
        return out
    }
}

// MARK: - ホーム画面（上半分：輸送機器／下半分：荷物）

struct HomeView: View {
    @EnvironmentObject private var pro: ProStore
    @EnvironmentObject var store: PlanStore
    @AppStorage("lang") private var lang = "auto"
    @AppStorage(DisplayUnits.key) private var imperial = false
    @State private var page: TransportGroup = .truck
    @State private var path: [Route] = UserDefaults.standard.bool(forKey: "blankDemo") ? [.cargo(.cargoFirst)] : []
    @State private var history = ForwardHistory()
    @State private var showSavedPlans = false
    @State private var showPro = false
    @State private var showPrivacy = false

    var body: some View {
        NavigationStack(path: $path) {
            GeometryReader { geo in
                let wide = geo.size.width > geo.size.height
                let layout = wide ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 14))
                let available = geo.size.height - 94
                ScrollView(.vertical) {
                    VStack(spacing: 14) {
                        layout {
                            transportHalf
                                .frame(maxWidth: .infinity)
                                .frame(height: wide ? max(220, available) : max(284, available * 0.56))
                                .surfacePanel(radius: 20)
                            cargoHalf
                                .frame(maxWidth: .infinity)
                                .frame(height: wide ? max(220, available) : max(220, available * 0.44))
                        }
                        Button { showSavedPlans = true } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "folder.fill").foregroundStyle(Theme.chip)
                                Text(tr("保存した状態を開く", "Open a saved plan"))
                                Spacer()
                                Image(systemName: pro.unlocked ? "chevron.right" : "lock.fill").font(.caption.bold())
                            }
                            .font(.headline).foregroundStyle(.white)
                            .padding(.horizontal, 18).frame(minHeight: 54)
                            .background(Theme.ink, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityValue(pro.unlocked ? "" : tr("Proの購入が必要です", "Requires Pro"))
                        HStack(spacing: 16) {
                            Button("Cargo Fit 3D") { showPro = true }
                                .fontWeight(.semibold)
                            Button(tr("プライバシーポリシー", "Privacy Policy")) { showPrivacy = true }
                        }
                        .font(.subheadline)
                        .frame(minHeight: 44)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 6)
                }
                .scrollBounceBehavior(.basedOnSize)
            }
            .background(Theme.background)
            .sheet(isPresented: $showPro) { ProSheet() }
            .sheet(isPresented: $showPrivacy) { PrivacySheet() }
            .sheet(isPresented: $showSavedPlans) {
                // 購入または復元したら、そのまま一覧へ。未購入時に保存データを読み込まない。
                if pro.unlocked {
                    SavedPlansView { path = [.load] }
                        .environmentObject(store)
                } else {
                    ProSheet()
                }
            }
            .navigationTitle("Cargo Fit 3D")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let next = history.next {
                    ToolbarItem(placement: .topBarLeading) {
                        ForwardButton { path.append(next) }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker(tr("単位", "Units"), selection: $imperial) {
                            Text(tr("メートル法", "Metric") + " (mm, kg, m³)").tag(false)
                            Text(tr("ヤード・ポンド法", "Imperial") + " (in, lb, ft³)").tag(true)
                        }
                    } label: {
                        Image(systemName: "ruler")
                    }
                    .accessibilityLabel(tr("単位", "Units"))
                    .accessibilityValue(imperial ? "in, lb, ft³" : "mm, kg, m³")
                }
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
            .navigationDestination(for: Route.self) { r in
                switch r {
                case .picker(let g):
                    // 輸送機器を選んだら、荷物の入力へ進む（戻るとこの選択画面に戻る）
                    ContainerPicker(group: g, onPicked: { path.append(.cargo(.transportFirst)) }, pushed: true)
                        .toolbar {
                            if history.next == .cargo(.transportFirst) {
                                ToolbarItem(placement: .topBarLeading) {
                                    ForwardButton { path.append(.cargo(.transportFirst)) }
                                }
                            }
                        }
                case .cargo(let flow): CargoListView(flow: flow, path: $path, history: $history)
                case .proposal: ProposalView(path: $path, history: $history)
                case .load: LoadView()
                }
            }
            .onAppear { page = TransportGroup.of(store.container.category) }
        }
        .onChange(of: path) { previous, current in
            history.update(from: previous, to: current, cargo: store.cargo, container: store.container)
        }
    }

    // MARK: 上半分：輸送機器（左右にスワイプして種類を選ぶ）

    private var transportHalf: some View {
        VStack(spacing: 6) {
            HStack {
                Text(tr("輸送機器から選ぶ", "Start from transport")).font(.headline).foregroundStyle(Theme.ink)
                Spacer()
                Label(tr("スワイプ", "Swipe"), systemImage: "arrow.left.and.right").font(.caption).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 16).padding(.top, 16)
            TransportCarousel(page: $page) { g in path.append(.picker(g)) } card: { g in transportCard(g) }
                .clipped()
            HStack(spacing: 5) {
                ForEach(TransportGroup.allCases, id: \.self) { group in
                    Capsule().fill(group == page ? Theme.accent : Theme.line)
                        .frame(width: group == page ? 18 : 6, height: 6)
                }
            }
            .accessibilityHidden(true)
            .padding(.bottom, 14)
        }
    }

    private func transportCard(_ g: TransportGroup) -> some View {
        let isCurrent = TransportGroup.of(store.container.category) == g
        return VStack(spacing: 5) {
            TransportIcon(group: g)
                .frame(maxWidth: 220, maxHeight: 120)
            Text(g.label).font(.title3.bold()).foregroundStyle(Theme.ink)
            Text(isCurrent ? tr("選択中・タップで変更", "Selected · tap to change") : tr("タップして選ぶ", "Tap to choose"))
                .font(.caption).foregroundStyle(isCurrent ? Theme.accent : Theme.muted)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // カードの枠はなし。くりぬいたアイコンと名前だけが輪の上を回る
        .contentShape(Rectangle())
    }

    // MARK: 下半分：荷物

    private var cargoHalf: some View {
        Button { path.append(.cargo(.cargoFirst)) } label: {
            VStack(spacing: 10) {
                HStack {
                    Text(tr("荷物から選ぶ", "Start from cargo")).font(.headline).foregroundStyle(Theme.ink)
                    Spacer()
                    Image(systemName: "arrow.right.circle.fill").font(.title2).foregroundStyle(Theme.accent)
                }
                Spacer(minLength: 0)
                LineArt(name: "IconCargo")
                    .frame(maxWidth: 160, maxHeight: 125)
                Text(store.cargo.isEmpty ? tr("タップして荷物を追加", "Tap to add cargo")
                     : tr("\(store.cargo.count)種類・合計\(store.listedCount)個", "\(store.cargo.count) types · \(store.listedCount) items"))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                if !store.cargo.isEmpty {
                    Text(Fmt.kg(store.cargo.reduce(0) { $0 + $1.weightKg * Double($1.quantity) }))
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(16)
            .surfacePanel(radius: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
                        // 真裏のカードは真横を向いてつぶれ、手前の隙間から見えるので、裏へ回る途中で消す。
                        .opacity((0.25 + 0.75 * depth) * min(1, depth / 0.25))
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

/// 輸送機器の絵（背景を透明にくりぬいた線画）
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
    }
}

// MARK: - 荷物の一覧

/// 画面の移動先
enum Route: Hashable {
    /// 輸送機器の種類（トラック・コンテナ・パレット・フリー）から車種を選ぶ
    case picker(TransportGroup)
    case cargo(CargoFlow)
    case proposal
    case load
}

/// 荷物の入力画面にどちらから来たか
enum CargoFlow: Hashable {
    /// 輸送機器を先に選んだ（入力後はそのまま3Dへ）
    case transportFirst
    /// 荷物から始めた（入力後に輸送機器を提案）
    case cargoFirst
}

private struct ForwardHistory {
    private var routes: [Route] = []
    private var cargo: [CargoType]?
    private var container: ContainerSpec?
    var next: Route? { routes.first }

    mutating func update(from old: [Route], to new: [Route], cargo: [CargoType], container: ContainerSpec) {
        if old.starts(with: new) {
            // 長押しで複数画面を戻った場合も、通った順に進める。
            routes.insert(contentsOf: old.dropFirst(new.count), at: 0)
            if old.last == .load {
                self.cargo = cargo
                self.container = container
            }
        } else if let next, new == old + [next] {
            routes.removeFirst()
        } else {
            self = ForwardHistory()
        }
    }

    @MainActor func canResume(_ store: PlanStore) -> Bool {
        cargo == store.cargo && container == store.container
    }
}

private struct ForwardButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: "chevron.forward").foregroundStyle(.black) }
            .accessibilityLabel(tr("進む", "Forward"))
    }
}

private struct CargoListView: View {
    @EnvironmentObject var store: PlanStore
    let flow: CargoFlow
    @Binding var path: [Route]
    @Binding var history: ForwardHistory
    @State private var confirmDeleteAll = false
    @State private var showPresets = false
    @State private var scanSource: ScanSource?
    @State private var editingID: UUID?
    @State private var busy = false
    @State private var showContainerDetail = false

    private func duplicateCargo(_ id: UUID) {
        guard let index = store.cargo.firstIndex(where: { $0.id == id }) else { return }
        var copy = store.cargo[index]
        copy.id = UUID()
        let base = copy.displayName + tr("のコピー", " copy")
        let names = Set(store.cargo.map(\.displayName))
        var name = base
        var number = 2
        while names.contains(name) {
            name = "\(base) \(number)"
            number += 1
        }
        copy.displayName = name
        store.cargo.insert(copy, at: index + 1)
    }

    private func deleteCargo(_ indices: IndexSet) {
        store.cargo.remove(atOffsets: indices)
        store.syncPlacedWithCargo()
    }

    private func cargoActions(_ t: CargoType) -> some View {
        Group {
            Button { duplicateCargo(t.id) } label: {
                Label(tr("複製", "Duplicate"), systemImage: "doc.on.doc")
            }
            .tint(Theme.accent)
            Button(role: .destructive) {
                if let index = store.cargo.firstIndex(where: { $0.id == t.id }) {
                    deleteCargo(IndexSet(integer: index))
                }
            } label: {
                Label(tr("削除", "Delete"), systemImage: "trash")
            }
        }
    }

    private func cargoRow(_ t: CargoType) -> some View {
        HStack(spacing: 6) {
            Button { editingID = t.id } label: {
                HStack(spacing: 8) {
                    CargoIcon(cargo: t)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.displayName).font(.headline).foregroundStyle(Theme.ink)
                        Text(t.isBlank(.weight) ? t.sizeText : "\(t.sizeText)・\(Fmt.kg(t.weightKg))")
                            .font(.caption).foregroundStyle(.secondary)
                        if !t.sizeBlank {
                            Text(Fmt.itemVolume(t.unitVolumeM3, quantity: t.quantity))
                                .font(.caption).foregroundStyle(.secondary)
                                .lineLimit(1).minimumScaleFactor(0.75)
                        }
                        if let blank = t.blankText {
                            Text(blank).font(.caption.weight(.semibold)).foregroundStyle(.orange)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            HStack(spacing: 0) {
                quantityButton(t, delta: -1)
                Text("\(t.quantity)")
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .frame(minWidth: 24)
                quantityButton(t, delta: 1)
            }
            .fixedSize()
            .background(Theme.chip, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func quantityButton(_ t: CargoType, delta: Int) -> some View {
        Button {
            guard let index = store.cargo.firstIndex(where: { $0.id == t.id }) else { return }
            let next = store.cargo[index].quantity + delta
            guard (1...Limits.cargoQuantity).contains(next) else { return }
            store.cargo[index].quantity = next
            store.cargo[index].fill(.quantity)
            store.syncPlacedWithCargo()
        } label: {
            Image(systemName: delta > 0 ? "plus" : "minus")
                .font(.body.bold())
                .foregroundStyle(Theme.accent)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonRepeatBehavior(.enabled)
        .disabled(delta > 0 ? t.quantity >= Limits.cargoQuantity : t.quantity <= 1)
        .accessibilityLabel(t.displayName + tr(delta > 0 ? "を増やす" : "を減らす",
                                       delta > 0 ? " increase quantity" : " decrease quantity"))
        .accessibilityValue(String(t.quantity))
    }

    var body: some View {
        List {
            if flow == .transportFirst {
                Section {
                    // タップで内寸・積載可能重量を修正
                    Button { showContainerDetail = true } label: {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                HStack {
                                    TransportThumbnail(spec: store.container)
                                    Text(store.container.name)
                                }
                                    .foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.tertiary)
                            }
                            ContainerInfoRows(spec: store.container)
                                .foregroundStyle(.primary)
                        }
                    }
                } header: {
                    Text(tr("選んだ輸送機器", "Selected transport"))
                } footer: {
                    Text(tr("タップすると内寸・積載可能重量を修正できます", "Tap to adjust inner size and max load"))
                }
            }
            Section {
                ForEach(store.cargo) { t in
                    cargoRow(t)
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) { cargoActions(t) }
                }
                .onDelete(perform: deleteCargo)
                Button { showPresets = true } label: {
                    Label(tr("荷物を追加", "Add cargo"), systemImage: "plus.circle.fill")
                }
                Button { scanSource = .camera } label: {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tr("紙のリストを撮影して追加", "Scan a paper list"))
                            Text(tr("例：", "e.g. ") + CargoScanExample.text)
                                .font(.caption).foregroundStyle(Theme.muted)
                        }
                    } icon: {
                        Image(systemName: "doc.viewfinder.fill")
                    }
                }
                Button { scanSource = .photos } label: {
                    Label(tr("写真から読み取って追加", "Read a list from photos"), systemImage: "photo.on.rectangle.angled")
                }
            } header: {
                Text(tr("荷物", "Cargo"))
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                if let note = store.sizeBlankNote { Text(note).foregroundStyle(.orange) }
                Text(tr("合計 \(store.listedCount) 個・\(Fmt.kg(store.cargo.reduce(0) { $0 + $1.weightKg * Double($1.quantity) }))",
                        "Total \(store.listedCount) items · \(Fmt.kg(store.cargo.reduce(0) { $0 + $1.weightKg * Double($1.quantity) }))"))
                }
            }
        }
        .themedList()
        .sheet(isPresented: $showContainerDetail) {
            ContainerDetailSheet().environmentObject(store)
        }
        .navigationTitle(tr("荷物の入力", "Cargo"))
        .toolbar {
            if history.next != nil {
                ToolbarItem(placement: .topBarLeading) {
                    ForwardButton {
                        if flow == .cargoFirst {
                            path.append(.proposal)
                        } else if history.canResume(store) {
                            path.append(.load)
                        } else {
                            packAndShow()
                        }
                    }
                    .disabled(store.totalCount == 0 || busy)
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { confirmDeleteAll = true } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel(tr("荷物をすべて削除", "Delete all cargo"))
                .disabled(store.cargo.isEmpty || busy)
                EditButton()
            }
        }
        .alert(tr("荷物をすべて削除しますか？", "Delete all cargo?"), isPresented: $confirmDeleteAll) {
            Button(tr("すべて削除", "Delete all"), role: .destructive) {
                deleteCargo(IndexSet(integersIn: store.cargo.indices))
            }
            Button(tr("キャンセル", "Cancel"), role: .cancel) {}
        } message: {
            Text(tr("一覧の荷物（合計 \(store.listedCount) 個）を削除します。保存済みの積付状態や登録済みの荷物は残ります。",
                    "All \(store.listedCount) items will be removed from this list. Saved plans and cargo presets will be kept."))
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                if flow == .transportFirst { packAndShow() } else { path.append(.proposal) }
            } label: {
                HStack {
                    if busy { ProgressView() }
                    Label(flow == .transportFirst ? tr("積んで3Dで確認", "Load and view in 3D")
                                                  : tr("積める輸送機器を提案", "Suggest transports"),
                          systemImage: flow == .transportFirst ? "cube" : "sparkles")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .font(.headline).buttonBorderShape(.roundedRectangle(radius: 14))
            .disabled(store.totalCount == 0 || busy)
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(Theme.background)
        }
        .sheet(isPresented: $showPresets) {
            CargoPresetPicker(allowPalletSets: flow == .cargoFirst || store.container.category != .pallet,
                              hasCargo: !store.cargo.isEmpty, onPickSet: { set, replace in
                let cargo = (replace ? [] : store.cargo) + set.makeCargo()
                store.record(replacingCargoWith: cargo)
                store.cargo = cargo
                store.syncPlacedWithCargo()
            }, onPickMany: { made in
                let cargo = store.cargo + made
                store.record(replacingCargoWith: cargo)
                store.cargo = cargo
                store.syncPlacedWithCargo()
            }) { c in
                store.cargo.append(c)
                editingID = c.id
            }
        }
        .fullScreenCover(item: $scanSource) { source in
            CargoScanView(source: source, hasCargo: !store.cargo.isEmpty) { scanned, replace in
                let cargo = (replace ? [] : store.cargo) + scanned
                store.record(replacingCargoWith: cargo)
                store.cargo = cargo
                store.syncPlacedWithCargo()
            }
        }
        .sheet(item: $editingID) { id in
            if let i = store.cargo.firstIndex(where: { $0.id == id }) {
                CargoEditor(cargo: store.cargo[i]) { edited in
                    guard let index = store.cargo.firstIndex(where: { $0.id == edited.id }),
                          store.cargo[index] != edited else { return }
                    store.cargo[index] = edited
                    store.syncPlacedWithCargo()
                }
            }
        }
    }

    private func packAndShow() {
        busy = true
        let container = store.container, cargo = store.cargo
        let types = Dictionary(uniqueKeysWithValues: cargo.map { ($0.id, $0) })
        let mode = PackMode.saved
        Task.detached(priority: .userInitiated) {
            let r = Packer(container: container, types: types, mode: mode).pack(cargo)
            await MainActor.run {
                store.record()
                store.extras = []
                store.placed = r.placed
                busy = false
                path.append(.load)
            }
        }
    }
}

// MARK: - 輸送機器の提案（荷物から始めたとき）

private struct ProposalView: View {
    @EnvironmentObject var store: PlanStore
    @Binding var path: [Route]
    @Binding var history: ForwardHistory
    /// 輸送機器ごとの「積めた個数」
    @State private var results: [String: Int] = [:]
    @State private var done = false
    @State private var confirm: ContainerSpec?

    private var candidates: [ContainerSpec] {
        Catalog.containers + [store.customContainer]
    }

    var body: some View {
        let total = store.totalCount
        let fitting = candidates.filter { results[$0.id] == total }
        let notFitting = candidates.filter { r in results[r.id].map { $0 < total } ?? false }
        List {
            if let note = store.sizeBlankNote {
                Text(note).font(.callout).foregroundStyle(.orange)
            }
            if !done {
                HStack { ProgressView(); Text(tr("積めるか計算しています…", "Checking what fits…")).foregroundStyle(.secondary) }
            }
            ForEach([TransportGroup.truck, .container, .pallet, .free]) { g in
                let rows = fitting.filter { g.categories.contains($0.category) }.sorted { $0.volumeM3 < $1.volumeM3 }
                if !rows.isEmpty {
                    Section {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { i, c in
                            Button { use(c) } label: { row(c, recommended: i == 0, missing: 0) }
                                .listRowInsets(proposalInsets)
                        }
                    } header: {
                        Text(tr("積める：\(g.label)", "Fits: \(g.label)"))
                    }
                }
            }
            if done && fitting.isEmpty {
                Text(tr("全部を1台・1基・1枚に積める輸送機器はありません。下から選ぶと、積みきれない分の台数も3D画面で確認できます。",
                        "Nothing holds everything. Pick one below to see how many more you need."))
                    .font(.callout).foregroundStyle(.orange)
            }
            if !notFitting.isEmpty {
                Section {
                    ForEach(notFitting.sorted { $0.volumeM3 < $1.volumeM3 }) { c in
                        Button { confirm = c } label: { row(c, recommended: false, missing: total - (results[c.id] ?? 0)) }
                            .listRowInsets(proposalInsets)
                    }
                } header: {
                    Text(tr("積みきれない輸送機器", "Doesn't fit everything"))
                }
            }
        }
        .environment(\.defaultMinListRowHeight, 44)
        .themedList()
        .navigationTitle(tr("輸送機器の提案", "Suggested transport"))
        .toolbar {
            if history.next == .load {
                ToolbarItem(placement: .topBarLeading) {
                    ForwardButton {
                        if history.canResume(store) {
                            path.append(.load)
                        } else {
                            use(store.container)
                        }
                    }
                    .disabled(store.totalCount == 0)
                }
            }
        }
        .task(id: store.cargo) { await compute() }
        .alert(tr("積みきれませんがよろしいですか？", "Not everything fits. Continue?"),
               isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } })) {
            Button("OK") { if let c = confirm { use(c) }; confirm = nil }
            Button("NO", role: .cancel) { confirm = nil }
        } message: {
            if let c = confirm {
                Text(tr("\(c.name)には \(total - (results[c.id] ?? 0)) 個積めません。",
                        "\(total - (results[c.id] ?? 0)) items won't fit in \(c.name)."))
            }
        }
    }

    private var proposalInsets: EdgeInsets {
        EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8)
    }

    private func row(_ c: ContainerSpec, recommended: Bool, missing: Int) -> some View {
        let size = c.sizeText.replacingOccurrences(of: " × ", with: "×")
        let details = size + "・" + Fmt.kg(c.maxLoadKg)
        return HStack(spacing: 5) {
            VStack(spacing: 0) {
                TransportThumbnail(spec: c)
                if missing > 0 {
                    Text(tr("\(missing)個積めません", "\(missing) won't fit"))
                        .font(.caption).foregroundStyle(.orange)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                } else if recommended {
                    Text(tr("おすすめ", "Best")).font(.caption2).bold()
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.green.opacity(0.2), in: Capsule()).foregroundStyle(.green)
                }
            }
            .frame(width: 88)
            VStack(alignment: .leading, spacing: 0) {
                Text(c.name).font(.headline).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                ViewThatFits(in: .horizontal) {
                    Text(details).fixedSize(horizontal: true, vertical: false)
                    Text(details.replacingOccurrences(of: Locale.current.groupingSeparator ?? " ", with: ""))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private func use(_ c: ContainerSpec) {
        let types = Dictionary(uniqueKeysWithValues: store.cargo.map { ($0.id, $0) })
        store.record()
        store.container = c
        store.extras = []
        store.placed = Packer(container: c, types: types, mode: PackMode.saved).pack(store.cargo).placed
        path.append(.load)
    }

    private func compute() async {
        results = [:]
        done = false
        let cargo = store.cargo
        let types = Dictionary(uniqueKeysWithValues: cargo.map { ($0.id, $0) })
        let mode = PackMode.saved
        // 小さい輸送機器から、CPU の数だけ同時に計算する（終わったものから表示）
        let list = candidates.sorted(by: { $0.volumeM3 < $1.volumeM3 })
        let width = max(2, ProcessInfo.processInfo.activeProcessorCount - 1)
        await withTaskGroup(of: (String, Int).self) { group in
            var next = 0
            func add() {
                guard next < list.count else { return }
                let c = list[next]; next += 1
                group.addTask(priority: .userInitiated) {
                    (c.id, Packer(container: c, types: types, mode: mode).pack(cargo).placed.count)
                }
            }
            for _ in 0..<width { add() }
            for await (id, n) in group {
                if Task.isCancelled { group.cancelAll(); return }
                results[id] = n
                add()
            }
        }
        if Task.isCancelled { return }
        done = true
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
                    HStack {
                        TransportThumbnail(spec: store.container)
                        Text(store.container.name)
                    }
                    ContainerInfoRows(spec: store.container)
                }
                ContainerAdjustView(spec: $store.container)
            }
            .themedList()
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
                Text(Fmt.volume(spec.volumeM3)).font(.body.monospacedDigit())
            }
            if !spec.note.isEmpty {
                Text(spec.note).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}
