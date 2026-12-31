import SwiftUI

/// 3D で積載状態を見る・手で動かす画面
struct LoadView: View {
    @EnvironmentObject var store: PlanStore
    @EnvironmentObject private var pro: ProStore
    @State private var showPro = false
    @StateObject private var scene = SceneController()
    @State private var showPlayback = false
    @State private var showUnplaced = false
    @State private var showPackOptions = false
    @AppStorage("packMode") private var selectedPackMode: PackMode = .wall
    /// 積み方の条件を開く前の設定（変わっていたら閉じたときに積み直す）
    @State private var optionsBefore = PackOptions.saved
    // 追加積込み
    @State private var askAddLoad = false
    @State private var pickExtraTransport = false
    // 積付状態の保存
    @State private var askPlanName = false
    @State private var planName = ""
    @State private var confirmPlanOverwrite = false
    @State private var planSavedMessage: String?
    @State private var showTransportPicker = false
    // パレットごと荷物として登録
    @State private var askPalletName = false
    @State private var palletName = ""
    @State private var confirmPalletOverwrite = false
    @State private var palletSavedMessage: String?
    @State private var palletDraft: PalletSet?
    @State private var savedSet: PalletSet?
    @State private var loadingSet: PalletSet?
    @State private var busy = false
    /// 積みきれない荷物を運ぶのに、同じ輸送機器があと何台（基・枚）いるか
    @State private var extra: ExtraNeed?
    @State private var calculatingExtra = false
    @State private var lastAutoLoad: PlanStore.Snapshot?
    @State private var editingSize: SizeField?
    @State private var sizeInput = ""

    private struct ExtraNeed {
        // 見積もり時の配置は、入力と積み方が一致する間だけ再利用する。
        let plan: PlanStore.Snapshot
        let mode: PackMode
        let options: PackOptions
        let prepared: [LoadUnit]
        var leftover: Int
        var units: Int
        /// 1台に1個も入らない荷物がある
        var impossible: Bool
        var weightLimited = false
    }

    private var types: [UUID: CargoType] { Dictionary(uniqueKeysWithValues: store.cargo.map { ($0.id, $0) }) }

    // 枚数の見積もり中や、一部の荷物が規格外でも追加先を選べるようにする。
    private var hasPalletRemainder: Bool {
        store.container.category == .pallet && store.totalCount > store.inside.count + store.extrasTotal
    }

    private var loadingScreen: some View {
        ZStack(alignment: .top) {
            SceneContainerView(controller: scene)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("loadScene")) } action: {
                    scene.sceneFrame = $0
                }
                .ignoresSafeArea(edges: .bottom)
            VStack(spacing: 8) {
                statsBar
                if extra != nil || (calculatingExtra && !busy) { extraBanner(extra) }
                if hasPalletRemainder || extra != nil || !store.extras.isEmpty { addLoadBar }
                if let m = scene.message {
                    Text(m).font(.footnote).padding(6)
                        .background(.red.opacity(0.85), in: Capsule()).foregroundStyle(.white)
                }
                GeometryReader { area in
                    if busy {
                        ProgressView(tr("計算中…", "Calculating…")).padding().surfacePanel()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        CargoLegend(store: store, filter: $scene.visibleCargoID, height: area.size.height)
                    }
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("loadScene")) } action: {
                    scene.availableFrame = $0
                }
                HStack(alignment: .center, spacing: 6) {
                    HStack(spacing: 6) {
                        // 複数選択のオン・オフ
                        Button { scene.multiSelect.toggle() } label: {
                            Label(scene.multiSelect ? tr("複数選択 ON", "Multi ON") : tr("複数選択 OFF", "Multi OFF"),
                                  systemImage: scene.multiSelect ? "checkmark.circle.fill" : "circle")
                                .font(.caption.bold())
                                .lineLimit(1).minimumScaleFactor(0.7)
                                .padding(.horizontal, 10)
                                .frame(height: 36)
                                .background(scene.multiSelect ? Theme.accent : Theme.card, in: Capsule())
                                .foregroundStyle(scene.multiSelect ? .white : Theme.ink)
                        }
                        .buttonStyle(.plain)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        ResetViewButton { scene.resetCamera() }
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    RotateButton { dx, dy in scene.orbit(dx: dx, dy: dy) }
                    HStack(spacing: 6) {
                        ContactShadowButton(isOn: $scene.highlightContacts)
                        ZStack { palletRegistration }
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                }
                bottomBar
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .coordinateSpace(name: "loadScene")
        .allowsHitTesting(!busy)
        .navigationTitle("")
        .alert(tr("積付状態を保存", "Save this plan"), isPresented: $askPlanName) {
            TextField(tr("名前", "Name"), text: $planName)
            Button(tr("保存", "Save")) { trySavePlan() }
            Button(tr("キャンセル", "Cancel"), role: .cancel) {}
        } message: {
            Text(tr("輸送機器・荷物・積んだ位置をまとめて保存します。最初の画面の「保存した状態を開く」から開けます。",
                    "Saves the transport, cargo and positions. Open it from “Open a saved plan” on the first screen."))
        }
        .alert(tr("同じ名称があります。上書きしますか？", "A plan with the same name exists. Overwrite it?"),
               isPresented: $confirmPlanOverwrite) {
            Button(tr("上書きする", "Overwrite"), role: .destructive) { savePlan(overwrite: true) }
            Button(tr("キャンセル", "Cancel"), role: .cancel) {}
        }
        .alert(planSavedMessage ?? "", isPresented: Binding(get: { planSavedMessage != nil },
                                                             set: { if !$0 { planSavedMessage = nil } })) {
            Button("OK", role: .cancel) {}
        }
        .alert(isSet ? tr("パレットセットを登録", "Save pallet set") : tr("パレットごと荷物として登録", "Save the loaded pallet as cargo"), isPresented: $askPalletName) {
            TextField(tr("例：A商品パレット", "e.g. Product A pallet"), text: $palletName)
            Button(tr("登録", "Save")) { savePallet(overwrite: false) }
                .disabled(palletName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button(tr("キャンセル", "Cancel"), role: .cancel) {}
        } message: {
            Text(palletSummary)
        }
        .alert(tr("同じ名称があります。上書きしますか？", "A package with the same name exists. Overwrite it?"),
               isPresented: $confirmPalletOverwrite) {
            Button(tr("上書きする", "Overwrite"), role: .destructive) { savePallet(overwrite: true) }
            Button(tr("キャンセル", "Cancel"), role: .cancel) {}
        }
        .alert(palletSavedMessage ?? "", isPresented: Binding(get: { palletSavedMessage != nil },
                                                               set: { if !$0 { palletSavedMessage = nil } })) {
            if let set = savedSet, set.itemCount == store.totalCount {
                Button(tr("輸送機器を選んで積む", "Choose transport and load")) { loadingSet = set }
            }
            Button(tr("閉じる", "Close"), role: .cancel) {}
        }
        .sheet(item: $loadingSet) { set in
            ContainerPicker(onSelect: { spec in
                autoPack(PackMode.saved, into: spec, palletSet: set)
            }, excludePallets: true)
                .environmentObject(store)
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // 操作ボタンの間に輸送機器名が収まらなければ、文字の断片を残さない。
            ToolbarItem(placement: .principal) {
                ViewThatFits(in: .horizontal) {
                    Text(store.container.name)
                        .font(.headline)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    Color.clear.frame(width: 0, height: 1)
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                PlanSaveMenu(showPro: { showPro = true }) {
                    planName = store.container.name + " " + Date().formatted(date: .numeric, time: .shortened)
                    askPlanName = true
                }
                .disabled(busy)
                // 輸送機器を切り替える（トラック・コンテナ・パレット・フリーから選ぶ）
                Button { scene.selected = nil; showTransportPicker = true } label: { Image(systemName: "box.truck") }
                    .disabled(busy)
                    .accessibilityLabel(tr("輸送機器を変更", "Change transport"))
                    .accessibilityValue(store.container.name)
                Button { store.undo(); scene.selected = nil } label: { Image(systemName: "arrow.uturn.backward") }
                    .disabled(busy || store.undoStack.isEmpty)
                    .accessibilityLabel(tr("戻す", "Undo"))
                Button { store.redo(); scene.selected = nil } label: { Image(systemName: "arrow.uturn.forward") }
                    .disabled(busy || store.redoStack.isEmpty)
                    .accessibilityLabel(tr("進む", "Redo"))
            }
        }
        .onAppear {
            scene.store = store
            scene.sync(force: true)
        }
        .onChange(of: store.cargo) { _, _ in scene.visibleCargoID = nil; scene.sync() }
        .onChange(of: store.placed) { _, _ in scene.sync() }
        .onChange(of: store.extras) { _, _ in scene.sync() }
        .task(id: busy ? nil : store.snapshot) { await computeExtra() }
        .confirmationDialog(tr("追加積込み", "Load the rest"), isPresented: $askAddLoad, titleVisibility: .visible) {
            if hasPalletRemainder {
                if let e = extra, !e.impossible, e.units <= 50 {
                    Button(tr("同じパレットに積む（あと\(unitWord(e.units))）",
                              "Same pallet (\(unitWord(e.units)))")) { addSameUnits() }
                } else {
                    Button(tr("同じパレットに積む", "Load onto identical pallets")) { addSameUnits() }
                }
            } else if let e = extra, !e.impossible {
                Button(tr("同じ輸送機器に入れて積む（あと\(unitWord(e.units))）", "Same transport (\(unitWord(e.units)))")) { addSameUnits() }
            }
            if hasPalletRemainder || extra != nil {
                Button(tr("別の輸送機器に入れて積む", "Another transport")) { pickExtraTransport = true }
            }
            if !store.extras.isEmpty {
                Button(tr("追加した輸送機器を外す", "Remove added transports"), role: .destructive) {
                    store.extras = []
                }
            }
            Button(tr("キャンセル", "Cancel"), role: .cancel) {}
        } message: {
            Text(tr("積みきれない荷物を、別の輸送機器に入れて横に並べます。", "Put the remaining cargo into more transports shown side by side."))
        }
        .sheet(isPresented: $pickExtraTransport) {
            ContainerPicker(onSelect: { c in addUnit(c) })
                .environmentObject(store)
        }
        .onChange(of: store.container) { _, _ in scene.sync() }
        .fullScreenCover(isPresented: $showPlayback) {
            LoadPlayback(store: store, highlightContacts: $scene.highlightContacts)
        }
        .sheet(isPresented: $showPro) { ProSheet() }
        .sheet(isPresented: $showUnplaced) { unplacedSheet }
        .sheet(isPresented: $showPackOptions, onDismiss: {
            // 条件を変えて「完了」したら、確認画面に戻った時点で積み直す
            if PackOptions.saved != optionsBefore { autoPack(PackMode.saved) }
        }) { PackOptionsView() }
        .sheet(isPresented: $showTransportPicker) {
            ContainerPicker(onSelect: { spec in
                guard spec != store.container else { return }
                autoPack(PackMode.saved, into: spec)
            })
                .environmentObject(store)
        }
    }

    var body: some View {
        let unit = DisplayUnits.Quantity.length.symbol
        let title = tr("寸法を入力", "Enter size") + " (" + unit + ")"
        return loadingScreen.alert(title,
               isPresented: Binding(get: { editingSize != nil }, set: { if !$0 { editingSize = nil } })) {
            TextField(unit, text: $sizeInput).keyboardType(.decimalPad)
            Button("OK") { if let f = editingSize { applySize(f) }; editingSize = nil }
            Button(tr("キャンセル", "Cancel"), role: .cancel) { editingSize = nil }
        } message: {
            if let f = editingSize {
                let r = sizeRange(f)
                Text(Fmt.mm(r.lowerBound) + tr("〜", "–") + Fmt.length(r.upperBound))
            }
        }
    }

    // MARK: - 上：集計

    private var statsBar: some View {
        let c = store.container
        let wRatio = c.maxLoadKg > 0 ? store.placedWeight / c.maxLoadKg : 0
        let vRatio = c.volumeM3 > 0 ? store.placedVolume / c.volumeM3 : 0
        let left = store.cargo.reduce(0) { $0 + store.notLoaded(of: $1) }
        return HStack(spacing: 12) {
            stat(tr("個数", "Items"), "\(store.inside.count) / \(store.totalCount)", left > 0 ? .orange : .white)
            stat(tr("重量", "Weight"), "\(Fmt.kg(store.placedWeight))\n\(Fmt.pct(wRatio))", wRatio > 1 ? Color(red: 1, green: 0.51, blue: 0.48) : .white)
            stat(tr("容積率", "Volume"), Fmt.pct(vRatio), .white)
            Button { showPlayback = true } label: {
                Image(systemName: "play.circle.fill").font(.title)
                    .foregroundStyle(.white).frame(width: 44, height: 44)
            }
            .accessibilityLabel(tr("積付手順を再生", "Play loading sequence"))
            .disabled(store.inside.isEmpty && store.extrasTotal == 0)
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .background(Theme.ink, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - 積付状態の保存

    private func trySavePlan() {
        guard pro.unlocked else { showPro = true; return }
        let name = planName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else {
            planSavedMessage = tr("名前を入力してください", "Please enter a name")
            return
        }
        if PlanArchive.load().contains(where: { $0.name == name }) {
            confirmPlanOverwrite = true
        } else {
            savePlan(overwrite: false)
        }
    }

    private func savePlan(overwrite: Bool) {
        guard pro.unlocked else { showPro = true; return }
        let name = planName.trimmingCharacters(in: .whitespaces)
        PlanArchive.register(SavedPlan(name: name, date: Date(), container: store.container,
                                       cargo: store.cargo, placed: store.placed, extras: store.extras))
        planSavedMessage = overwrite ? tr("「\(name)」を上書き保存しました", "Updated “\(name)”")
                                     : tr("「\(name)」を保存しました", "Saved “\(name)”")
    }

    // MARK: - パレットごと荷物として登録

    @ViewBuilder
    private var palletRegistration: some View {
        let primary = store.container.category == .pallet && store.placed.contains { !$0.outside }
        let count = store.extras.reduce(primary ? 1 : 0) { n, unit in
            n + (unit.container.category == .pallet && unit.placed.contains { !$0.outside } ? 1 : 0)
        }
        if count > 0 {
            let title = count > 1 ? tr("セット登録", "Save set") : tr("荷物として登録", "Save as cargo")
            let icon = pro.unlocked ? "square.and.arrow.down" : "lock"
            let label = ViewThatFits(in: .horizontal) {
                Label(title, systemImage: icon).fixedSize()
                Text(title).fixedSize()
                Image(systemName: icon).font(.body)
            }
            .font(.caption.bold()).lineLimit(1)
            .padding(.horizontal, 8).frame(minWidth: 44, minHeight: 36)
            .background(Theme.card, in: Capsule()).foregroundStyle(Theme.ink)
            .accessibilityLabel(title)
            if !pro.unlocked {
                Button { showPro = true } label: { label }.buttonStyle(.plain)
                    .accessibilityValue("Cargo Fit 3D")
            } else if count > 1 {
                Menu {
                    Button(tr("全\(count)枚をセットで登録", "Save all \(count) pallets as a set")) { preparePallet(all: true) }
                    Button(tr("最初の1枚だけ登録", "Save only the first pallet")) { preparePallet(all: false) }
                } label: { label }
            } else {
                Button { preparePallet(all: false) } label: { label }.buttonStyle(.plain)
            }
        }
    }

    private func preparePallet(all: Bool) {
        guard pro.unlocked else { showPro = true; return }
        let units = ([LoadUnit(container: store.container, placed: store.placed)] + store.extras)
            .filter { $0.container.category == .pallet && $0.placed.contains { !$0.outside } }
        palletDraft = PalletSet(units: all ? units : Array(units.prefix(1)), types: types)
        savedSet = nil
        palletName = ""
        askPalletName = true
    }

    private var isSet: Bool { (palletDraft?.count ?? 0) > 1 }

    private var palletSummary: String {
        guard let draft = palletDraft else { return "" }
        let destination = isSet ? tr("パレットセット", "Pallet sets") : tr("その他", "Other")
        return tr("\(draft.summary)\nパレットに載っている荷物だけを「\(destination)」に登録します。重量にパレット本体は含みません。",
                  "\(draft.summary)\nOnly items on the selected pallets are saved to “\(destination)”. Weight excludes the pallets.")
    }

    private func savePallet(overwrite: Bool) {
        guard pro.unlocked else { showPro = true; return }
        guard var draft = palletDraft, draft.count > 0 else { return }
        draft.name = palletName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !draft.name.isEmpty else { return }
        if isSet {
            do {
                guard try PalletSetArchive.register(draft, overwrite: overwrite) else {
                    confirmPalletOverwrite = true
                    return
                }
                savedSet = draft
                palletSavedMessage = tr("「\(draft.name)」を「荷物を追加」の「パレットセット」に登録しました",
                                        "Saved “\(draft.name)” to Add cargo → Pallet sets")
            } catch {
                palletSavedMessage = tr("パレットセットを保存できませんでした", "Could not save the pallet set.")
            }
        } else if let cargo = draft.makeCargo().first {
            if !overwrite && SavedCargo.load().contains(where: { $0.displayName == draft.name }) {
                confirmPalletOverwrite = true
                return
            }
            SavedCargo.register(cargo)
            palletSavedMessage = tr("「\(draft.name)」を「その他」に登録しました", "Saved “\(draft.name)” to Other")
        }
    }

    private func stat(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.caption2.weight(.medium)).foregroundStyle(Theme.chip)
            // 長い数値（14,224.35 lb など）は単位だけ折り返さず、1行に収まる大きさまで縮める
            VStack(spacing: 0) {
                ForEach(Array(value.split(separator: "\n").enumerated()), id: \.offset) { _, line in
                    Text(line).lineLimit(1).minimumScaleFactor(0.6)
                }
            }
            .font(.callout.monospacedDigit()).bold().foregroundStyle(color)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - 下：操作

    @ViewBuilder
    private var bottomBar: some View {
        VStack(spacing: 8) {
            if scene.containerSelected, let spec = panelSpec {
                containerPanel(spec)
            }
            if let sid = scene.selected, let p = store.items(in: scene.selectedUnit).first(where: { $0.id == sid }), let t = store.type(p.typeID) {
                VStack(spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.displayName).font(.subheadline).bold()
                            Text(t.isBulkBag ? "\(t.sizeText)・\(Fmt.kg(t.weightKg))" : "\(Fmt.mm(p.dx)) × \(Fmt.mm(p.dy)) × \(Fmt.mm(p.dz)) \(DisplayUnits.Quantity.length.symbol)・\(Fmt.kg(t.weightKg))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !p.outside {
                            Button { takeOutSelected() } label: { Image(systemName: "arrow.up.right.square") }
                                .accessibilityLabel(tr("外に出す", "Take out"))
                        } else {
                            putBackButton
                        }
                        Button { rotateSelected() } label: { Image(systemName: "rotate.right") }
                            .accessibilityLabel(tr("水平に90°回す", "Turn 90°"))
                        Button { tipSelected() } label: { Image(systemName: "cube.transparent") }
                            .accessibilityLabel(tr("向きを変える（横倒し）", "Lay on another side"))
                        Button(role: .destructive) { removeSelected() } label: { Image(systemName: "trash") }
                    }
                    unpackButton
                }
                .buttonStyle(.bordered)
                .padding(10)
                .surfacePanel()
            } else if scene.selection.count > 1 {
                // 複数選んでいるとき
                VStack(spacing: 8) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tr("\(scene.selection.count)個を選択中", "\(scene.selection.count) selected")).font(.subheadline).bold()
                            Text(tr("選んだ荷物のどれかをドラッグすると、まとめて動きます",
                                    "Drag any selected package to move them together"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if store.placed.contains(where: { scene.selection.contains($0.id) && $0.outside }) {
                            putBackButton
                        }
                        if store.items(in: scene.selectedUnit).contains(where: { scene.selection.contains($0.id) && !$0.outside }) {
                            Button { takeOutSelected() } label: { Image(systemName: "arrow.up.right.square") }
                                .accessibilityLabel(tr("外に出す", "Take out"))
                        }
                        Button(role: .destructive) { removeSelected() } label: { Image(systemName: "trash") }
                    }
                    unpackButton
                }
                .buttonStyle(.bordered)
                .padding(10)
                .surfacePanel()
            }
            HStack(spacing: 8) {
                Spacer()
                Button {
                    store.takeAllOut()
                    scene.visibleCargoID = nil
                    scene.message = nil
                } label: {
                    Label(tr("全部出す", "All out"), systemImage: "tray.and.arrow.up")
                        .modifier(BarLabel())
                        .frame(height: 30)
                }
                .buttonStyle(.bordered)
                .disabled(store.inside.isEmpty && store.extrasTotal == 0)
                Button { showUnplaced = true } label: {
                    Label(tr("未積載", "Not loaded"), systemImage: "tray")
                        .modifier(BarLabel())
                        .frame(height: 30)
                }
                .buttonStyle(.bordered)
                Menu {
                    ForEach(PackMode.allCases) { m in
                        Button { autoPack(m) } label: {
                            Label(m.label, systemImage: selectedPackMode == m ? "checkmark.square.fill" : "square")
                        }
                        .accessibilityAddTraits(selectedPackMode == m ? .isSelected : [])
                    }
                    Divider()
                    Button { optionsBefore = PackOptions.saved; showPackOptions = true } label: {
                        Label(PackOptions.saved.isDefault ? tr("積み方の条件…", "Loading rules…")
                                                          : tr("積み方の条件…（設定中）", "Loading rules… (on)"),
                              systemImage: "slider.horizontal.3")
                    }
                } label: {
                    Label(tr("自動積込", "Auto-load"), systemImage: "wand.and.stars")
                        .modifier(BarLabel())
                        .frame(height: 30)
                }
                .menuStyle(.button)
                .buttonStyle(.borderedProminent)
                .disabled(busy)
            }
            .padding(8)
            .surfacePanel()
            if scene.selected == nil && !scene.containerSelected {
                Text(tr("荷物をタップして選ぶと、ドラッグで動かせます（離すと水色の影の場所に置きます。複数選択ONなら続けてタップで複数選べます）。輸送機器をタップすると角の白い丸でサイズを変えられます。それ以外は1本指で移動、2本指で角度・拡大縮小。",
                        "Tap a package to select it, then drag it (it lands where the blue preview is; with Multi ON, tap more to select several). Tap the container to resize it with the white dots. Otherwise: one finger moves the view, two fingers change angle and zoom."))
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(6).surfacePanel(radius: 8)
            }
        }
    }

    /// 選択中に登録済みのパレットがあるときだけ出す
    @ViewBuilder
    private var unpackButton: some View {
        let count = store.items(in: scene.selectedUnit).filter {
            scene.selection.contains($0.id) && store.type($0.typeID)?.parts != nil
        }.count
        if count > 0 {
            Button { unpackSelected() } label: {
                Label(count == 1 ? tr("このパレットをバラす", "Unpack this pallet")
                                 : tr("選んだパレット\(count)枚をバラす", "Unpack \(count) pallets"),
                      systemImage: "shippingbox")
                    .frame(maxWidth: .infinity)
            }
            .disabled(busy)
        }
    }

    /// 入れ物を選んでいるときの寸法表示（白い丸をドラッグ中も更新）
    private func containerPanel(_ spec: ContainerSpec) -> some View {
        let index = panelIndex
        let c = index == nil ? scene.liveSize ?? spec : spec
        let dragging = index == nil && scene.liveSize != nil
        let title = index.map { tr("\($0 + 2)台目：\(c.name)", "#\($0 + 2): \(c.name)") } ?? c.name
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.subheadline).bold().lineLimit(1)
                Spacer()
                // 規定値がある輸送機器で、サイズ（または積載重量）を変えていたら「規定値に戻す」
                if !dragging, let preset = presetOf(c), preset.differs(from: c) {
                    Button { resetToPreset(preset) } label: {
                        Label(tr("規定値に戻す", "Reset"), systemImage: "arrow.counterclockwise")
                            .font(.caption.bold())
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                Button { scene.containerSelected = false } label: { Image(systemName: "xmark.circle.fill") }
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                sizeValue(.length, c.category == .pallet ? tr("長さ", "Length") : tr("奥行き", "Length"), c.lengthMM, dragging)
                sizeValue(.width, tr("幅", "Width"), c.widthMM, dragging)
                sizeValue(.height, c.category == .pallet ? tr("積み高さ", "Height") : tr("高さ", "Height"), c.heightMM, dragging)
            }
            Text(index == nil
                 ? tr("白い丸をドラッグするか、数値をタップして入力（下の角：奥行き・幅／上の角：高さ）",
                      "Drag a white dot or tap a number to type it (bottom corners: length & width, top corners: height)")
                 : tr("数値をタップして入力できます", "Tap a number to type it"))
                .font(.caption2).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            loadMap(spec, placed: index.map { store.extras[$0].placed } ?? store.inside)
        }
        .padding(10)
        .surfacePanel()
    }

    /// 床のどこに重さがかかっているか（色が濃いほど重い、丸は重心）
    private func loadMap(_ c: ContainerSpec, placed: [Placed]) -> some View {
        let map = LoadMap(container: c, placed: placed,
                          types: Dictionary(uniqueKeysWithValues: store.cargo.map { ($0.id, $0) }))
        return VStack(spacing: 4) {
            HStack {
                Text(LoadMap.title).font(.caption.bold())
                Spacer()
                Text(map.note).font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
            Image(uiImage: map.image(maxSize: CGSize(width: 340, height: 84)))
                .resizable().scaledToFit()
                // 画面が混み合っても縮まないよう、高さを決めておく
                .frame(maxWidth: .infinity).frame(height: 84)
            if let missing = map.missingNote {
                Text(missing).font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(LoadMap.title)
        .accessibilityValue([map.note, map.missingNote].compactMap { $0 }.joined(separator: "、"))
    }

    /// 選んでいる輸送機器が追加積込みの何番目か（1台目なら nil）
    private var panelIndex: Int? {
        guard let id = scene.containerUnit else { return nil }
        return store.extras.firstIndex { $0.id == id }
    }

    /// 選んでいる輸送機器
    private var panelSpec: ContainerSpec? {
        guard scene.containerUnit != nil else { return store.container }
        return panelIndex.map { store.extras[$0].container }
    }

    /// カタログにある輸送機器なら、その規定値
    private func presetOf(_ c: ContainerSpec) -> ContainerSpec? {
        guard c.category != .custom else { return nil }
        return Catalog.containers.first { $0.id == c.id }
    }

    private func resetToPreset(_ preset: ContainerSpec) {
        let removed: Int
        if scene.containerUnit != nil {
            guard let i = panelIndex else { return }
            store.record()
            var unit = store.extras[i]
            unit.container = preset
            unit.placed.removeAll {
                $0.maxX > preset.lengthMM + 0.5 || $0.maxY > preset.widthMM + 0.5 || $0.maxZ > preset.heightMM + 0.5
            }
            removed = store.extras[i].placed.count - unit.placed.count
            store.extras[i] = unit
        } else {
            let before = store.inside.count
            store.record()
            store.container = preset
            removed = before - store.inside.count
        }
        scene.message = removed > 0
            ? tr("規定値に戻しました（はみ出した\(removed)個を外しました）", "Reset to standard size (\(removed) removed)")
            : tr("規定値に戻しました", "Reset to standard size")
    }

    enum SizeField: String, Identifiable {
        case length, width, height
        var id: String { rawValue }
    }

    private func sizeValue(_ f: SizeField, _ title: String, _ v: Double, _ active: Bool) -> some View {
        // タップすると数値を入力できる
        Button {
            sizeInput = Fmt.mm(v)
            editingSize = f
        } label: {
            VStack(spacing: 2) {
                Text(title).font(.caption2).foregroundStyle(.secondary)
                Text("\(Fmt.mm(v)) \(DisplayUnits.Quantity.length.symbol)").font(.callout.monospacedDigit()).bold()
                    .foregroundStyle(active ? Theme.accent : Theme.ink)
                    .underline(true, color: .secondary.opacity(0.5))
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }

    /// 入力できる範囲（積んである荷物より小さくはできない）
    private func sizeRange(_ f: SizeField) -> ClosedRange<Double> {
        if let i = panelIndex {
            let c = store.extras[i].container, placed = store.extras[i].placed
            let used: Double, limit: Double, now: Double
            switch f {
            case .length: (used, limit, now) = (placed.map(\.maxX).max() ?? 0, Limits.containerLength, c.lengthMM)
            case .width: (used, limit, now) = (placed.map(\.maxY).max() ?? 0, Limits.containerWidth, c.widthMM)
            case .height: (used, limit, now) = (placed.map(\.maxZ).max() ?? 0, Limits.containerHeight, c.heightMM)
            }
            let hi = max(now, limit)
            return min(max(100, used), hi)...hi
        }
        let inside = store.inside
        switch f {
        case .length:
            // 手前側の外に置いた荷物にぶつからないところまで
            let c = store.container
            let block = store.outsideItems.filter { $0.x >= c.lengthMM - 0.5 && $0.y < c.widthMM && $0.maxY > 0 }
                .map { $0.x - 100 }.min() ?? .infinity
            let hi = max(c.lengthMM, min(Limits.containerLength, block))
            let lo = max(100, inside.map(\.maxX).max() ?? 0)
            return min(lo, hi)...hi
        case .width:
            // 横の外に置いた荷物にぶつからないところまで
            let c = store.container
            let block = store.outsideItems.filter { $0.y >= c.widthMM - 0.5 && $0.x < c.lengthMM && $0.maxX > 0 }
                .map { $0.y - 100 }.min() ?? .infinity
            let hi = max(c.widthMM, min(Limits.containerWidth, block))
            let lo = max(100, inside.map(\.maxY).max() ?? 0)
            return min(lo, hi)...hi
        case .height:
            return max(100, inside.map(\.maxZ).max() ?? 0)...Limits.containerHeight
        }
    }

    private func applySize(_ f: SizeField) {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        guard let input = formatter.number(from: sizeInput.trimmingCharacters(in: .whitespaces))?.doubleValue,
              input.isFinite, let current = panelSpec else { return }
        let original: Double
        switch f {
        case .length: original = current.lengthMM
        case .width: original = current.widthMM
        case .height: original = current.heightMM
        }
        guard sizeInput != Fmt.mm(original) else { return }
        let v = DisplayUnits.Quantity.length.metric(input)
        let requested = DisplayUnits.imperial ? v : v.rounded()
        let r = sizeRange(f)
        let value = min(max(requested, r.lowerBound), r.upperBound)
        var c = current
        switch f {
        case .length: c.lengthMM = value
        case .width: c.widthMM = value
        case .height: c.heightMM = value
        }
        guard c != current else { return }
        if let i = panelIndex {
            if c.category != .custom { c.edited = true }
            store.record()
            store.extras[i].container = c
        } else {
            if c.category == .custom { store.customContainer = c } else { c.edited = true }
            store.record()
            store.container = c
        }
        if value != requested {
            scene.message = tr("入力できる範囲（\(Fmt.mm(r.lowerBound))〜\(Fmt.mm(r.upperBound)) \(DisplayUnits.Quantity.length.symbol)）に合わせました",
                               "Adjusted to the allowed range (\(Fmt.mm(r.lowerBound))–\(Fmt.mm(r.upperBound)) \(DisplayUnits.Quantity.length.symbol))")
        }
    }

    private var unplacedSheet: some View {
        NavigationStack {
            List {
                // 外に出している荷物も「積めていない」に数える
                let rows = store.cargo.filter { store.notLoaded(of: $0) > 0 }
                if rows.isEmpty {
                    Text(tr("すべて積めています", "Everything is loaded")).foregroundStyle(.secondary)
                }
                ForEach(rows) { t in
                    HStack {
                        Circle().fill(t.color).frame(width: 14, height: 14)
                        VStack(alignment: .leading) {
                            Text(t.displayName)
                            let out = store.outsideCount(of: t.id)
                            Text("\(t.sizeText)・\(tr("残り", "left")) \(store.notLoaded(of: t))"
                                 + (out > 0 ? tr("（うち外に出している \(out)）", " (\(out) taken out)") : ""))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(tr("1個積む", "Add 1")) { addOne(t) }.buttonStyle(.bordered)
                    }
                }
            }
            .themedList()
            .navigationTitle(tr("積めていない荷物", "Not loaded"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("閉じる", "Close")) { showUnplaced = false } } }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - 積みきれない分

    private func unitWord(_ n: Int) -> String {
        switch TransportGroup.of(store.container.category) {
        case .truck, .free: return tr("\(n)台", n == 1 ? "1 more" : "\(n) more")
        case .container: return tr("\(n)基", n == 1 ? "1 more" : "\(n) more")
        case .pallet: return tr("\(n)枚", n == 1 ? "1 more" : "\(n) more")
        }
    }

    private func extraBanner(_ e: ExtraNeed?) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            if let e {
                extraDetails(e)
            } else {
                Text(tr("積みきれない荷物計算中", "Calculating unloaded items…"))
                    .font(.subheadline).bold()
            }
            Spacer()
        }
        .padding(10)
        .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
    }

    private func extraDetails(_ e: ExtraNeed) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(tr("積みきれない荷物：\(e.leftover)個", "Not loaded: \(e.leftover) items")).font(.subheadline).bold()
            let names = store.incompatibleCargo.map(\.displayName)
            if !names.isEmpty {
                let warning = tr("この輸送機器では「\(names.joined(separator: "」、「"))」は積めません",
                                 "This transport cannot carry: \(names.joined(separator: ", "))")
                ViewThatFits(in: .vertical) {
                    Text(warning).fixedSize(horizontal: false, vertical: true)
                    ScrollView { Text(warning).frame(maxWidth: .infinity, alignment: .leading) }
                }
                .font(.caption)
                .frame(maxHeight: 72, alignment: .topLeading)
                .fixedSize(horizontal: false, vertical: true)
            } else if e.impossible && e.units == 99 {
                Text(tr("追加が100以上必要な可能性があります。", "More than 99 additional units may be needed."))
                    .font(.caption)
            } else if e.impossible {
                Text(tr("この輸送機器には入らない大きさ・重さの荷物があります。",
                        "Some items can't fit this transport at all."))
                    .font(.caption)
            } else if e.weightLimited {
                let capacity = Fmt.kg(store.container.maxLoadKg)
                let remaining = Fmt.kg(max(0, store.container.maxLoadKg - store.placedWeight))
                Text(tr("重量制限：上限\(capacity)・残り\(remaining)",
                        "Weight limit: \(capacity) · \(remaining) available"))
                    .font(.caption)
            } else {
                Text(tr("同じ「\(store.container.name)」での追加目安：\(unitWord(e.units))",
                        "Estimated: \(unitWord(e.units)) \(store.container.name)"))
                    .font(.caption)
            }
        }
    }

    /// 青い「追加積込み」の帯：タップで、同じ／別の輸送機器に残りを積む
    private var addLoadBar: some View {
        Button { askAddLoad = true } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus.rectangle.on.rectangle")
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("追加積込み", "Load the rest")).font(.subheadline).bold()
                    if !store.extras.isEmpty {
                        Text(tr("追加：\(store.extras.count)（\(store.extrasTotal)個）を表示中",
                                "Added: \(store.extras.count) (\(store.extrasTotal) items) displayed"))
                            .font(.caption)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.bold())
            }
            .foregroundStyle(.white)
            .padding(10)
            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    /// 残っている荷物（輸送機器ごとの積み込み用に個数を減らした一覧）
    private func leftoverCargo() -> [CargoType] {
        store.cargo.compactMap { t in
            let n = store.notLoaded(of: t)
            guard n > 0 else { return nil }
            var c = t; c.quantity = n; return c
        }
    }

    private func finishAdditionalLoad(_ units: [LoadUnit]) {
        let hadOutside = !store.outsideItems.isEmpty
        store.finishAdditionalLoad(units)
        if !units.isEmpty || hadOutside || !store.outsideItems.isEmpty {
            scene.visibleCargoID = nil
            scene.sync()
            scene.resetCamera(includeAdditional: true)
        }
    }

    /// 同じ輸送機器を、全部積めるまで足していく
    private var matchingExtras: [LoadUnit]? {
        guard let extra, extra.mode == PackMode.saved, extra.options == PackOptions.saved,
              extra.plan == store.snapshot else { return nil }
        return extra.prepared
    }

    private func addSameUnits() {
        if let cached = matchingExtras, !cached.isEmpty {
            extra = nil
            finishAdditionalLoad(cached)
            return
        }
        let spec = store.container
        let types = self.types
        let left = leftoverCargo()
        let before = store.snapshot
        busy = true
        Task.detached(priority: .userInitiated) {
            var remaining = left
            var units: [LoadUnit] = []
            while !remaining.isEmpty && units.count < 50 {
                let placed = Packer(container: spec, types: types, mode: PackMode.saved).pack(remaining).placed
                if placed.isEmpty { break }
                units.append(LoadUnit(container: spec, placed: placed))
                var used: [UUID: Int] = [:]
                for p in placed { used[p.typeID, default: 0] += 1 }
                remaining = remaining.compactMap { t in
                    var c = t; c.quantity -= used[t.id] ?? 0
                    return c.quantity > 0 ? c : nil
                }
            }
            let done = units
            await MainActor.run {
                guard before == store.snapshot else { busy = false; return }
                finishAdditionalLoad(done)
                if done.isEmpty {
                    scene.message = tr("この輸送機器には積めません。寸法と重量を確認してください。",
                                       "Nothing fits. Check dimensions and weight.")
                } else {
                    scene.message = nil
                }
                busy = false
            }
        }
    }

    /// 選んだ輸送機器を1つ足して、残りを積む
    private func addUnit(_ spec: ContainerSpec) {
        if spec == store.container, let first = matchingExtras?.first {
            extra = nil
            finishAdditionalLoad([first])
            return
        }
        let types = self.types
        let left = leftoverCargo()
        let before = store.snapshot
        busy = true
        Task.detached(priority: .userInitiated) {
            let placed = Packer(container: spec, types: types, mode: PackMode.saved).pack(left).placed
            await MainActor.run {
                guard before == store.snapshot else { busy = false; return }
                finishAdditionalLoad(placed.isEmpty ? [] : [LoadUnit(container: spec, placed: placed)])
                if placed.isEmpty {
                    scene.message = tr("その輸送機器には入りませんでした", "Nothing fits that transport")
                } else {
                    scene.message = nil
                }
                busy = false
            }
        }
    }

    /// 追加車両に割り当てた荷物を除き、今の輸送機器で運ぶ分だけを判定する。
    private func computeExtra() async {
        guard !Task.isCancelled else { return }
        calculatingExtra = false
        extra = nil
        guard !busy else { return }
        let plan = store.snapshot
        let inside = store.inside
        let count = store.totalCount - inside.count - store.extrasTotal
        guard count > 0 else { return }
        try? await Task.sleep(nanoseconds: 300_000_000)
        guard !Task.isCancelled, !busy, plan == store.snapshot else { return }

        let packer = Packer(container: plan.container, types: types, mode: PackMode.saved)
        let justPacked = plan == lastAutoLoad
        let task = Task.detached(priority: .utility) { () -> ExtraNeed? in
            var counts = Dictionary(uniqueKeysWithValues: plan.cargo.map { ($0.id, $0.loadableQuantity) })
            for unit in plan.extras {
                for p in unit.placed { counts[p.typeID, default: 0] -= 1 }
            }
            func pending(_ counts: [UUID: Int]) -> [CargoType] {
                plan.cargo.compactMap { t in
                    guard let n = counts[t.id], n > 0 else { return nil }
                    var c = t; c.quantity = n; return c
                }
            }
            let primary = pending(counts)
            let totalWeight = primary.reduce(0.0) { $0 + $1.weightKg * Double($1.quantity) }
            let overweight = totalWeight > plan.container.maxLoadKg + 0.001

            // 手で降ろした場合や寸法変更後は、未積載でも積み直せば収まることがある。
            // 自動積込の直後や、重量・容積だけで超過が分かる場合は再計算しない。
            if !justPacked && !overweight {
                let volume = primary.reduce(0.0) { $0 + $1.unitVolumeM3 * Double($1.quantity) }
                if volume <= plan.container.volumeM3 + 1e-9,
                   packer.pack(primary).unplaced.isEmpty { return nil }
            }

            for p in inside { counts[p.typeID, default: 0] -= 1 }
            var remaining = pending(counts)
            guard !remaining.isEmpty else { return nil }
            var units = 0
            var prepared: [LoadUnit] = []
            while !remaining.isEmpty && units < 99 {
                if Task.isCancelled { return nil }
                let placed = packer.pack(remaining).placed
                if placed.isEmpty { break }
                if prepared.count < 50 {
                    prepared.append(LoadUnit(container: plan.container, placed: placed))
                }
                for p in placed { counts[p.typeID, default: 0] -= 1 }
                remaining = pending(counts)
                units += 1
            }
            return ExtraNeed(plan: plan, mode: packer.mode, options: packer.options, prepared: prepared,
                             leftover: count, units: units, impossible: !remaining.isEmpty,
                             weightLimited: overweight)
        }
        // 短時間で終わるときは帯を点滅させない。計算自体は待たせない。
        let notice = Task { @MainActor in
            try await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, !busy, plan == store.snapshot else { return }
            calculatingExtra = true
        }
        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            notice.cancel()
            task.cancel()
        }
        notice.cancel()
        guard !Task.isCancelled, !busy, plan == store.snapshot else { return }
        calculatingExtra = false
        extra = result
    }

    // MARK: - 処理

    private func autoPack(_ mode: PackMode, into target: ContainerSpec? = nil, palletSet: PalletSet? = nil) {
        guard !busy else { return }
        selectedPackMode = mode
        let before = store.snapshot
        let container = target ?? before.container
        let cargo = palletSet?.makeCargo() ?? before.cargo
        let byID = Dictionary(uniqueKeysWithValues: cargo.map { ($0.id, $0) })
        let packer = Packer(container: container, types: byID, mode: mode)
        busy = true
        extra = nil
        Task.detached(priority: .userInitiated) {
            // 追加車両と外に出した分を含め、元の荷物一覧から一度だけ積み直す。
            let result = packer.pack(cargo)
            // 追加機器を順に試し、積み直しで空になった追加機器を除く。
            var remaining = result.unplaced
            let extras = (target == nil && palletSet == nil ? before.extras : []).compactMap { unit -> LoadUnit? in
                var updated = unit
                let pending = cargo.compactMap { item -> CargoType? in
                    guard let count = remaining[item.id], count > 0 else { return nil }
                    var copy = item
                    copy.quantity = count
                    return copy
                }
                if pending.isEmpty {
                    updated.placed = []
                } else {
                    let next = Packer(container: unit.container, types: byID, mode: mode,
                                      options: packer.options).pack(pending)
                    updated.placed = next.placed
                    remaining = next.unplaced
                }
                if updated.placed.isEmpty { return nil }
                return updated
            }
            await MainActor.run {
                defer { busy = false }
                guard before == store.snapshot else { return }
                store.record(replacingCargoWith: palletSet == nil ? nil : cargo)
                if palletSet != nil { store.cargo = cargo }
                if let target {
                    if target.category == .custom { store.customContainer = target }
                    store.container = target
                    scene.containerSelected = false
                }
                if store.extras != extras { store.extras = extras }
                store.placed = result.placed
                let removedUnits = target == nil && palletSet == nil && extras.count < before.extras.count
                if !extras.isEmpty || removedUnits { store.stageRemainder() }
                if removedUnits || !store.outsideItems.isEmpty || before.placed.contains(where: { $0.outside }) {
                    scene.visibleCargoID = nil
                    scene.sync()
                    scene.resetCamera(includeAdditional: !extras.isEmpty)
                }
                lastAutoLoad = store.snapshot
                scene.selected = nil
                scene.message = nil
            }
        }
    }

    private func addOne(_ t: CargoType) {
        // 外に出しているものがあれば、それを1個戻す
        if let o = store.placed.first(where: { $0.typeID == t.id && $0.outside }) {
            if store.putBack([o.id]) == 0 {
                scene.message = tr("戻せる場所がありません（重さか空きが足りません）", "No room to put it back (space or weight)")
            } else {
                scene.message = nil
            }
            return
        }
        if store.placedWeight + t.weightKg > store.container.maxLoadKg {
            scene.message = tr("積載可能重量を超えます", "Exceeds the max load")
            return
        }
        if let p = Packer(container: store.container, types: types).placeOne(t, placed: store.inside) {
            store.record()
            store.placed.append(p)
            scene.selected = p.id
            scene.message = nil
        } else {
            scene.message = tr("空いている場所がありません", "No free space")
        }
    }

    private func rotateSelected() {
        if store.hasLoadOnTop(scene.selection, in: scene.selectedUnit) {
            scene.message = PlanStore.loadOnTopMessage
            return
        }
        let unit = scene.selectedUnit
        guard let sid = scene.selected, var c = store.items(in: unit).first(where: { $0.id == sid }) else { return }
        c.turnRight()
        if let ok = scene.adjusted(c, in: unit) {
            store.move([ok], from: unit, to: unit)
            scene.message = nil
        } else {
            scene.message = tr("ここでは回転できません", "Can't rotate here")
        }
    }

    /// 荷物の向きを変える（立てる・寝かせる）。「横倒しにしてよい」がオフの荷物は高さの向きを変えない
    private func tipSelected() {
        if store.hasLoadOnTop(scene.selection, in: scene.selectedUnit) {
            scene.message = PlanStore.loadOnTopMessage
            return
        }
        let unit = scene.selectedUnit
        guard let sid = scene.selected, var c = store.items(in: unit).first(where: { $0.id == sid }),
              let t = store.type(c.typeID) else { return }
        let list = t.orientations
        guard list.count > 2 else {
            scene.message = tr("横倒し不可の荷物です（荷物の設定で変えられます）", "This package can't be laid on its side (change it in the cargo settings)")
            return
        }
        let cur = SIMD3<Double>(c.dx, c.dy, c.dz)
        let idx = list.firstIndex { abs($0.x - cur.x) < 1 && abs($0.y - cur.y) < 1 && abs($0.z - cur.z) < 1 } ?? 0
        // 高さが変わる向きを順に試す（中心の位置はそのまま）
        let cx = c.x + c.dx / 2, cy = c.y + c.dy / 2
        for k in 1..<list.count {
            let d = list[(idx + k) % list.count]
            if abs(d.z - cur.z) < 1 { continue }
            c.quarterTurns = nil
            c.dx = d.x; c.dy = d.y; c.dz = d.z
            c.x = cx - d.x / 2; c.y = cy - d.y / 2
            if let ok = scene.adjusted(c, in: unit, search: true) {
                store.move([ok], from: unit, to: unit)
                scene.message = nil
                return
            }
        }
        scene.message = tr("ここでは向きを変えられません", "Can't change the direction here")
    }

    /// 外に出した荷物を輸送機器に戻すボタン（目立つように文字付き）
    private var putBackButton: some View {
        Button { putBackSelected() } label: {
            Label(tr("戻す", "Put back"), systemImage: "arrow.down.left.square")
        }
        .buttonStyle(.borderedProminent)
    }

    private func putBackSelected() {
        let ids = store.placed.filter { scene.selection.contains($0.id) && $0.outside }.map(\.id)
        guard !ids.isEmpty else { return }
        let n = store.putBack(ids)
        // 戻し先が複数の車両に分かれる場合は選択を解除する。
        if n > 0 && ids.count > 1 { scene.selection = [] }
        if n == 0 {
            scene.message = tr("戻せる場所がありません（重さか空きが足りません）", "No room to put it back (space or weight)")
        } else if n < ids.count {
            scene.message = tr("\(ids.count - n)個は戻せませんでした", "\(ids.count - n) couldn't be put back")
        } else {
            scene.message = nil
        }
    }

    private func takeOutSelected() {
        if store.hasLoadOnTop(scene.selection, in: scene.selectedUnit) {
            scene.message = PlanStore.loadOnTopMessage
            return
        }
        let ids = store.items(in: scene.selectedUnit).filter { scene.selection.contains($0.id) && !$0.outside }.map(\.id)
        guard !ids.isEmpty else { return }
        if store.takeOut(ids, from: scene.selectedUnit) < ids.count {
            scene.message = tr("外に置く場所がありません", "No space outside")
        }
    }

    private func unpackSelected() {
        switch store.unpack(scene.selection, in: scene.selectedUnit) {
        case let .done(pallets, items, weightEstimated, weightChange):
            scene.selection = []
            scene.visibleCargoID = nil
            var text = tr("パレット\(pallets)枚をバラしました（荷物\(items)個）", "Unpacked \(pallets) pallet(s) into \(items) items")
            if weightEstimated {
                text += tr("。1個の重さが登録されていない荷物は、合計から割り振りました",
                           ". Some unit weights were missing and were estimated from the total")
            }
            if abs(weightChange) >= 0.05 {
                let gap = (weightChange > 0 ? "+" : "−") + Fmt.kg(abs(weightChange))
                text += tr("。登録したパレットの重さと中身の合計が違うため、総重量が\(gap)変わりました",
                           ". Total weight changed by \(gap) because the saved pallet weight differs from its contents")
            }
            scene.message = text
        case .loadOnTop:
            scene.message = PlanStore.loadOnTopMessage
        case .failed:
            scene.message = tr("このパレットは、登録したときと寸法や向きが違うためバラせません",
                               "Can't unpack: this pallet's size or orientation has changed since it was saved")
        }
    }

    private func removeSelected() {
        guard !scene.selection.isEmpty else { return }
        if store.hasLoadOnTop(scene.selection, in: scene.selectedUnit) {
            scene.message = PlanStore.loadOnTopMessage
            return
        }
        store.record()
        let ids = scene.selection
        if let i = store.extras.firstIndex(where: { $0.id == scene.selectedUnit }) {
            store.extras[i].placed.removeAll { ids.contains($0.id) }
        } else {
            store.placed.removeAll { ids.contains($0.id) }
        }
        scene.selection = []
    }
}

/// 縦と横の回転軌道。矢じりの先を空けて小さいサイズでも向きを区別する。
private struct OrbitIcon: View {
    var body: some View {
        Canvas { context, size in
            context.translateBy(x: size.width / 2, y: size.height / 2)
            let scale = min(size.width, size.height) / 36
            context.scaleBy(x: scale, y: scale)
            let ink = GraphicsContext.Shading.color(Theme.accent)
            for _ in 0..<2 {
                var orbit = Path()
                orbit.addArc(center: .zero, radius: 15, startAngle: .degrees(44),
                             endAngle: .degrees(360), clockwise: false,
                             transform: CGAffineTransform(scaleX: 1, y: 0.49))
                context.stroke(orbit, with: ink, lineWidth: 1.9)
                var head = Path()
                head.move(to: CGPoint(x: 12, y: -1))
                head.addLine(to: CGPoint(x: 18, y: -1))
                head.addLine(to: CGPoint(x: 15, y: 3.6))
                head.closeSubpath()
                context.fill(head, with: ink)
                context.rotate(by: .degrees(-90))
            }
        }
        .frame(width: 34, height: 34)
    }
}

/// 押したままドラッグすると全体の角度が変わる丸いボタン
struct RotateButton: View {
    let onDrag: (CGFloat, CGFloat) -> Void
    @State private var last: CGSize = .zero
    @State private var active = false

    var body: some View {
        OrbitIcon()
            .frame(width: 48, height: 48)
            .background(Circle().fill(.white))
            .overlay(Circle().strokeBorder(active ? Theme.accent : Theme.line, lineWidth: 1.5))
            .scaleEffect(active ? 1.12 : 1)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        active = true
                        onDrag(v.translation.width - last.width, v.translation.height - last.height)
                        last = v.translation
                    }
                    .onEnded { _ in
                        last = .zero
                        active = false
                    }
            )
            .accessibilityLabel(tr("押したままドラッグで角度を変える", "Drag to change the angle"))
    }
}

/// 種類ごとに、全輸送機器の積載数を表示。表示の切替は保存・集計に影響しない。
private struct CargoLegend: View {
    @ObservedObject var store: PlanStore
    @Binding var filter: UUID?
    let height: CGFloat
    @State private var expanded = false

    private var counts: [UUID: Int] {
        var result: [UUID: Int] = [:]
        for p in store.placed where !p.outside { result[p.typeID, default: 0] += 1 }
        for unit in store.extras {
            for p in unit.placed where !p.outside { result[p.typeID, default: 0] += 1 }
        }
        return result
    }

    var body: some View {
        let totals = counts
        let items = store.cargo.filter { totals[$0.id] != nil }
        if !items.isEmpty || filter != nil {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    Button {
                        expanded.toggle()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "list.bullet")
                            Text(tr("荷物一覧", "Cargo list")).bold()
                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        }
                        .padding(.horizontal, 10).frame(height: 34).contentShape(Rectangle())
                    }
                    if filter != nil {
                        Button { filter = nil } label: {
                            Text(tr("すべて表示", "Show all"))
                                .frame(height: 32).padding(.horizontal, 10)
                                .foregroundStyle(Theme.accent)
                        }
                    }
                }
                if expanded {
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(items) { item in
                                Button {
                                    filter = filter == item.id ? nil : item.id
                                } label: {
                                    HStack(spacing: 5) {
                                        Circle().fill(item.color).frame(width: 10, height: 10)
                                        Text(item.displayName).lineLimit(2).multilineTextAlignment(.leading)
                                        Spacer(minLength: 0)
                                        Text("×" + String(totals[item.id] ?? 0)).monospacedDigit()
                                    }
                                    .padding(.horizontal, 8).frame(minHeight: 36)
                                    .background(filter == item.id ? item.color.opacity(0.3) : Color.clear)
                                    .contentShape(Rectangle())
                                }
                                .accessibilityAddTraits(filter == item.id ? .isSelected : [])
                            }
                        }
                    }
                    .frame(width: 184, height: min(CGFloat(items.count) * 38, 244, max(36, height - 34)))
                    .scrollBounceBehavior(.basedOnSize)
                }
            }
            .font(.caption.weight(.medium)).buttonStyle(.plain)
            .foregroundStyle(Theme.ink)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .onChange(of: totals, initial: true) { _, newCounts in
                if let filter, newCounts[filter] == nil { self.filter = nil }
            }
        }
    }
}


/// 同じ色の荷物が接する境目の補色を切り替える。
struct ContactShadowButton: View {
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            Canvas { context, _ in
                let ink = GraphicsContext.Shading.color(isOn ? .white : Theme.accent)
                let top = CGPoint(x: 13, y: 1)
                let left = CGPoint(x: 1, y: 8)
                let right = CGPoint(x: 25, y: 8)
                let center = CGPoint(x: 13, y: 15)
                let lowerLeft = CGPoint(x: 1, y: 22)
                let lowerRight = CGPoint(x: 25, y: 22)
                let bottom = CGPoint(x: 13, y: 29)
                var shade = Path()
                shade.addLines([center, right, lowerRight, bottom])
                shade.closeSubpath()
                context.fill(shade, with: ink)
                var cube = Path()
                cube.addLines([top, right, lowerRight, bottom, lowerLeft, left])
                cube.closeSubpath()
                cube.move(to: left)
                cube.addLine(to: center)
                cube.addLine(to: right)
                cube.move(to: center)
                cube.addLine(to: bottom)
                context.stroke(cube, with: ink, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
            }
            .frame(width: 26, height: 30)
            .frame(width: 48, height: 48)
            .background(Circle().fill(isOn ? Theme.accent : .white))
            .overlay(Circle().strokeBorder(isOn ? Theme.accent : Theme.line, lineWidth: 1.5))
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tr("荷物の境目の陰影", "Cargo contact shading"))
        .accessibilityValue(isOn ? tr("補色", "Complementary") : tr("通常", "Standard"))
    }
}

struct ResetViewButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Image(systemName: "viewfinder")
                    .font(.system(size: 30, weight: .medium))
                Image(systemName: "cube")
                    .font(.system(size: 16, weight: .semibold))
            }
            .foregroundStyle(Theme.accent)
            .frame(width: 48, height: 48)
            .background(Circle().fill(.white))
            .overlay(Circle().strokeBorder(Theme.line, lineWidth: 1.5))
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(tr("視点を戻して全体表示", "Reset view to fit transport"))
    }
}

/// 下の3つのボタンの文字。英語は長いので、途中で切れないよう字とアイコンの間隔を少し詰める
private struct BarLabel: ViewModifier {
    @ViewBuilder
    func body(content: Content) -> some View {
        if Lang.isJa {
            content.lineLimit(1).minimumScaleFactor(0.7)
        } else {
            content.labelStyle(Compact()).font(.subheadline).lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    private struct Compact: LabelStyle {
        func makeBody(configuration: Configuration) -> some View {
            HStack(spacing: 4) { configuration.icon; configuration.title }
        }
    }
}
