import SwiftUI

/// 数字の上下の余白をタップしても入力を開始できるようにする。
private struct NumericTapArea: ViewModifier {
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .focused($focused)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .simultaneousGesture(TapGesture().onEnded { focused = true })
    }
}

/// 数値入力欄（単位つき）
struct NumberField: View {
    let label: String
    @Binding var value: Double
    var unit: InputUnit = .length
    var minValue: Double = 1
    var maxValue: Double = Limits.containerLength
    /// 指定すると −／＋ ボタンが付き、この幅で増減する（押し続けると連続で変わる）
    var step: Double? = nil
    /// まだ入力されていない（数字の代わりに「未入力」と出す）
    var blank = false

    private var shown: Binding<Double?> {
        Binding(get: { blank ? nil : clamped.wrappedValue }, set: { if let v = $0 { clamped.wrappedValue = v } })
    }

    private var clamped: Binding<Double> {
        Binding(get: { unit.display(value) }, set: { input in
            guard input.isFinite else { return }
            value = min(maxValue, max(minValue, unit.metric(input)))
        })
    }

    var body: some View {
        if let step {
            let increment = step
            HStack {
                Text(label)
                Spacer()
                field(width: 88).modifier(NumericTapArea())
                Text(unit.symbol).foregroundStyle(.secondary)
                    .lineLimit(1).fixedSize()   // 「mm」を縦に折り返さない
                FastStepper {
                    clamped.wrappedValue = (floor(unit.display(value) / increment + 1e-9) + 1) * increment
                } onDecrement: {
                    clamped.wrappedValue = (ceil(unit.display(value) / increment - 1e-9) - 1) * increment
                }
            }
        } else {
            HStack {
                Text(label)
                Spacer()
                field(width: 110)
                Text(unit.symbol).foregroundStyle(.secondary).fixedSize().frame(minWidth: 28, alignment: .leading)
            }
        }
    }

    private func field(width: CGFloat) -> some View {
        TextField(label, value: shown, format: .number.precision(.fractionLength(0...(unit.digits))),
                  prompt: blank ? Text(tr("未入力", "Blank")).foregroundStyle(.orange) : nil)
            .id(unit)
            .keyboardType(.decimalPad)
            .multilineTextAlignment(.trailing)
            .frame(width: width)
            .textFieldStyle(.roundedBorder)
    }
}

struct InputUnitMenu: View {
    let title: String
    @Binding var selection: InputUnit

    var body: some View {
        Menu {
            Picker(title, selection: $selection) {
                ForEach(selection.choices, id: \.self) { option in
                    Text(option.symbol).tag(option)
                }
            }
        } label: {
            HStack(spacing: 5) {
                Text(selection.symbol)
                Image(systemName: "chevron.down")
            }
            .font(.subheadline.bold())
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Theme.accent.opacity(0.1), in: Capsule())
        }
        .textCase(nil)
    }
}

private struct TransportUnitButtons: View {
    @Binding var length: InputUnit
    @Binding var weight: InputUnit

    var body: some View {
        HStack(spacing: 6) {
            InputUnitMenu(title: tr("長さ", "Length"), selection: $length)
            InputUnitMenu(title: tr("重量", "Weight"), selection: $weight)
        }
        .fixedSize()
    }
}

/// 入力できる値の上限（スマホの画面で全体を見られる大きさ・動かせる個数に抑える）
enum Limits {
    static let containerLength: Double = 20_000   // mm
    static let containerWidth: Double = 5_000     // mm
    static let containerHeight: Double = 5_000    // mm
    static let containerLoad: Double = 50_000     // kg
    static let cargoSize: Double = 20_000         // mm（長さ・幅・直径・高さ）
    static let cargoWeight: Double = 50_000       // kg
    static let cargoQuantity = 5_000              // 個（1種類あたり）

    static func note(length: InputUnit, mass: InputUnit) -> String {
        let l = length.formatted(containerLength), w = length.formatted(containerWidth)
        let h = length.formatted(containerHeight), load = mass.formatted(containerLoad)
        return tr("入力できる上限：長さ\(l)・幅\(w)・高さ\(h)・積載重量\(load)",
                  "Limits: length \(l), width \(w), height \(h), max load \(load)")
    }
    static func cargoNote(length: InputUnit, mass: InputUnit) -> String {
        let size = length.formatted(cargoSize), weight = mass.formatted(cargoWeight)
        return tr("入力できる上限：各寸法\(size)・重さ\(weight)・個数5,000個",
                  "Limits: each size \(size), weight \(weight), quantity 5,000")
    }
}

extension View {
    /// 数字キーボードに「完了」ボタンを付ける
    func keyboardDone() -> some View {
        toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button(tr("完了", "Done")) {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
        }
    }
}

// MARK: - 入れ物を選ぶ

struct ContainerPicker: View {
    @State private var lengthUnit = InputUnit.length
    @State private var weightUnit = InputUnit.weight
    @EnvironmentObject var store: PlanStore
    @Environment(\.dismiss) private var dismiss
    /// 指定すると、そのグループの種類だけを出す（ホーム画面のカードから開いたとき）
    var group: TransportGroup? = nil
    /// 選んだあとに呼ぶ（ホームから開いたときは荷物の入力へ進む）
    var onPicked: (() -> Void)? = nil
    /// 指定すると、今の輸送機器は変えずに、選んだものをこれに渡す（追加積込み用）
    var onSelect: ((ContainerSpec) -> Void)? = nil
    /// true：ホームから画面遷移で開いた（戻るボタンでこの画面に戻れる）。false：シートで開いた
    var pushed = false
    var excludePallets = false
    @State private var category: ContainerCategory = .truck
    // フリーの登録
    @State private var savedTransports = SavedTransport.load()
    @State private var askName = false
    @State private var nameInput = ""
    @State private var confirmOverwrite = false
    @State private var savedMessage: String?

    private var categories: [ContainerCategory] {
        (group?.categories ?? ContainerCategory.allCases).filter { !excludePallets || $0 != .pallet }
    }

    var body: some View {
        if pushed {
            content
        } else {
            NavigationStack { content }
        }
    }

    private var content: some View {
            VStack(spacing: 0) {
                if categories.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(categories) { c in
                            Button { category = c } label: {
                                Label(c.label, systemImage: c.icon)
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 12).padding(.vertical, 7)
                                    .background(category == c ? Theme.accent : Theme.chip, in: Capsule())
                                    .foregroundStyle(category == c ? Color.white : Theme.ink)
                            }
                        }
                    }
                    .padding(.horizontal).padding(.vertical, 8)
                }
                }
                Form {
                    if category == .custom {
                        customForm
                    } else {
                        Section {
                            ForEach(Catalog.containers.filter { $0.category == category }) { c in
                                Button {
                                    use(c)
                                } label: {
                                    transportRow(c, selected: store.container.id == c.id, showAccuracy: true)
                                }
                                .listRowInsets(transportInsets)
                            }
                        } footer: {
                            Text(footer)
                        }
                    }
                }
                .themedList()
            }
            .navigationTitle(group?.label ?? tr("輸送機器を選ぶ", "Choose a container"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !pushed {
                    ToolbarItem(placement: .cancellationAction) { Button(tr("閉じる", "Close")) { dismiss() } }
                }
            }
            .keyboardDone()
            .onAppear {
                category = categories.contains(store.container.category) ? store.container.category : categories[0]
            }
    }

    /// 選んだあと：シートなら閉じてから、画面遷移ならそのまま次へ
    /// 選んだ輸送機器を使う（追加積込みのときは渡すだけ）
    private func use(_ c: ContainerSpec) {
        if let onSelect {
            dismiss()
            onSelect(c)
            return
        }
        store.container = c
        finishPick()
    }

    private func finishPick() {
        if !pushed { dismiss() }
        onPicked?()
    }

    private var transportInsets: EdgeInsets {
        EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8)
    }

    private func transportRow(_ spec: ContainerSpec, selected: Bool, showAccuracy: Bool) -> some View {
        let size = spec.sizeText.replacingOccurrences(of: " × ", with: "×")
        let details = size + "・" + Fmt.kg(spec.maxLoadKg)
        return HStack(spacing: 5) {
            VStack(spacing: 0) {
                TransportThumbnail(spec: spec)
                if showAccuracy {
                    Text(spec.accuracy.label).font(.caption2).foregroundStyle(spec.accuracy.color)
                }
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 3) {
                    Text(spec.name).font(.headline).foregroundStyle(Theme.ink)
                    Spacer(minLength: 0)
                    if selected {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                    }
                }
                ViewThatFits(in: .horizontal) {
                    Text(details).fixedSize(horizontal: true, vertical: false)
                    Text(details.replacingOccurrences(of: Locale.current.groupingSeparator ?? " ", with: ""))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            }
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    private var footer: String {
        switch category {
        case .truck:
            return tr("トラックの荷台は架装（ボディの作り）によって大きく異なるため、公開されている車両例から出した平均値です。実際の車両の車検証・諸元表で確認し、必要なら選んだあとに数値を調整してください。",
                      "Truck bodies vary widely, so these are averages from published vehicle examples. Check the actual vehicle and adjust the numbers after choosing if needed.")
        case .seaContainer, .overseasTrailer:
            return tr("内寸・積載重量は代表的な値です。メーカーや製造年によって異なります。",
                      "Inner sizes and payloads are typical values and vary by maker and year.")
        case .jrContainer:
            return tr("JR貨物の公表資料の内法寸法・積載重量です。", "Inner sizes and payloads from JR Freight published data.")
        case .pallet:
            return tr("平面寸法は規格値です。積み付け高さと積載重量は目安なので、選んだあとに調整してください。",
                      "Footprints are standard sizes. Stack height and load are estimates; adjust after choosing.")
        case .custom:
            return ""
        }
    }

    @ViewBuilder
    private var customForm: some View {
        Section {
            NumberField(label: tr("奥行き（長さ）", "Length"), value: $store.customContainer.lengthMM, unit: lengthUnit)
            NumberField(label: tr("幅", "Width"), value: $store.customContainer.widthMM, unit: lengthUnit, maxValue: Limits.containerWidth)
            NumberField(label: tr("高さ", "Height"), value: $store.customContainer.heightMM, unit: lengthUnit, maxValue: Limits.containerHeight)
            NumberField(label: tr("積載可能重量", "Max load"), value: $store.customContainer.maxLoadKg, unit: weightUnit, maxValue: Limits.containerLoad)
            Button(tr("この寸法を使う", "Use this size")) {
                // フリーはいつも壁ありの表示（以前オンにしたデータも戻す）
                store.customContainer.openTop = false
                store.customContainer.nameJa = Catalog.customDefault.nameJa
                store.customContainer.nameEn = Catalog.customDefault.nameEn
                use(store.customContainer)
            }
            Button {
                nameInput = ""
                askName = true
            } label: {
                Label(tr("この寸法を登録", "Save this size"), systemImage: "square.and.arrow.down")
            }
        } header: {
            ViewThatFits(in: .horizontal) {
                HStack {
                    TransportThumbnail(spec: store.customContainer)
                    Text(tr("内寸を入力", "Enter inner size")).fixedSize()
                    Spacer(minLength: 0)
                    TransportUnitButtons(length: $lengthUnit, weight: $weightUnit)
                }
                HStack {
                    Text(tr("内寸を入力", "Enter inner size"))
                    Spacer(minLength: 0)
                    TransportUnitButtons(length: $lengthUnit, weight: $weightUnit)
                }
            }
        } footer: {
            Text(Limits.note(length: lengthUnit, mass: weightUnit))
        }
        .alert(tr("名前をつけて登録", "Save with a name"), isPresented: $askName) {
            TextField(tr("例：4t 冷凍車", "e.g. 4t reefer"), text: $nameInput)
            Button(tr("登録", "Save")) { trySave() }
            Button(tr("キャンセル", "Cancel"), role: .cancel) {}
        }
        .alert(tr("同じ名称があります。上書きしますか？", "A transport with the same name exists. Overwrite it?"),
               isPresented: $confirmOverwrite) {
            Button(tr("上書きする", "Overwrite"), role: .destructive) { doSave(overwrite: true) }
            Button(tr("キャンセル", "Cancel"), role: .cancel) {}
        }
        .alert(savedMessage ?? "", isPresented: Binding(get: { savedMessage != nil }, set: { if !$0 { savedMessage = nil } })) {
            Button("OK", role: .cancel) {}
        }

        Section {
            if savedTransports.isEmpty {
                Text(tr("まだありません。上の「この寸法を登録」で追加できます。", "None yet. Add one with “Save this size” above."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(savedTransports) { t in
                Button {
                    // 登録した輸送機器を使う
                    var c = t
                    c.id = Catalog.customDefault.id
                    c.category = .custom
                    c.openTop = false
                    if onSelect == nil { store.customContainer = c }
                    use(c)
                } label: {
                    transportRow(t, selected: false, showAccuracy: false)
                }
                .listRowInsets(transportInsets)
            }
            .onDelete { idx in
                savedTransports.remove(atOffsets: idx)
                SavedTransport.save(savedTransports)
            }
        } header: {
            Text(tr("登録した輸送機器", "Saved transports"))
        } footer: {
            if !savedTransports.isEmpty {
                Text(tr("タップで使う・左にスワイプで削除", "Tap to use · swipe left to delete"))
            }
        }
    }

    private var trimmedName: String { nameInput.trimmingCharacters(in: .whitespaces) }

    private func trySave() {
        guard !trimmedName.isEmpty else {
            savedMessage = tr("名前を入力してください", "Please enter a name")
            return
        }
        if savedTransports.contains(where: { $0.name == trimmedName }) {
            confirmOverwrite = true
        } else {
            doSave(overwrite: false)
        }
    }

    private func doSave(overwrite: Bool) {
        var c = store.customContainer
        c.nameJa = trimmedName
        c.nameEn = trimmedName
        c.openTop = false
        SavedTransport.register(c)
        savedTransports = SavedTransport.load()
        savedMessage = overwrite ? tr("「\(trimmedName)」を上書き登録しました", "Updated “\(trimmedName)”")
                                 : tr("「\(trimmedName)」を登録しました", "Saved “\(trimmedName)”")
    }
}

/// 選んだ入れ物の数値を調整する
struct ContainerAdjustView: View {
    @State private var lengthUnit = InputUnit.length
    @State private var weightUnit = InputUnit.weight
    @Binding var spec: ContainerSpec

    var body: some View {
        Section {
            NumberField(label: spec.category == .pallet ? tr("長さ", "Length") : tr("奥行き（長さ）", "Length"),
                        value: edit(\.lengthMM), unit: lengthUnit)
            NumberField(label: tr("幅", "Width"), value: edit(\.widthMM), unit: lengthUnit, maxValue: Limits.containerWidth)
            NumberField(label: spec.category == .pallet ? tr("積み付け高さ", "Stack height") : tr("高さ", "Height"),
                        value: edit(\.heightMM), unit: lengthUnit, maxValue: Limits.containerHeight)
            NumberField(label: tr("積載可能重量", "Max load"), value: edit(\.maxLoadKg), unit: weightUnit, maxValue: Limits.containerLoad)
            Text(Limits.note(length: lengthUnit, mass: weightUnit)).font(.caption2).foregroundStyle(.secondary)
            if spec.edited, let orig = Catalog.containers.first(where: { $0.id == spec.id }) {
                Button(tr("元の数値に戻す", "Reset to preset")) { spec = orig }
            }
        } header: {
            HStack {
                Text(tr("数値を調整", "Adjust numbers"))
                Spacer()
                TransportUnitButtons(length: $lengthUnit, weight: $weightUnit)
            }
        }
    }

    private func edit(_ kp: WritableKeyPath<ContainerSpec, Double>) -> Binding<Double> {
        Binding(get: { spec[keyPath: kp] }, set: { v in
            guard v != spec[keyPath: kp] else { return }
            var s = spec
            s[keyPath: kp] = v
            if s.category != .custom { s.edited = true }
            spec = s
        })
    }
}

// MARK: - 登録した荷物（荷物を追加画面の「その他」に出す）

enum SavedCargo {
    private static let key = "savedCargo"

    static func load() -> [CargoType] {
        guard let d = UserDefaults.standard.data(forKey: key),
              let a = try? JSONDecoder().decode([CargoType].self, from: d) else { return [] }
        return a
    }

    static func save(_ a: [CargoType]) {
        if let d = try? JSONEncoder().encode(a) { UserDefaults.standard.set(d, forKey: key) }
    }

    /// 登録する。同じ名前があれば上書き。上書きしたら true
    @discardableResult
    static func register(_ c: CargoType) -> Bool {
        var a = load()
        var n = c
        n.id = UUID()
        if let i = a.firstIndex(where: { $0.displayName == c.displayName }) {
            a[i] = n; save(a); return true
        }
        a.append(n); save(a); return false
    }
}

// MARK: - 荷物を選ぶ・編集する

struct CargoPresetPicker: View {
    let allowPalletSets: Bool
    let hasCargo: Bool
    let onPickSet: (PalletSet, Bool) -> Void
    /// 「まとめて入力」で作った荷物
    let onPickMany: ([CargoType]) -> Void
    let onPick: (CargoType) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var saved = SavedCargo.load()
    @State private var sets: [PalletSet] = []
    @State private var archiveError = false

    var body: some View {
        NavigationStack {
            List {
                if allowPalletSets && !sets.isEmpty {
                    PalletSetSection(sets: $sets, archiveError: $archiveError, hasCargo: hasCargo) { set, replace in
                        onPickSet(set, replace)
                        dismiss()
                    }
                }
                Section(tr("自分で作る", "Make your own")) {
                    Button {
                        pick(CargoType(name: CargoLabel.box.localized, lengthMM: 500, widthMM: 400, heightMM: 300, weightKg: 10, quantity: 10, custom: true))
                    } label: { Label(tr("四角柱（フリー）", "Box (custom)"), systemImage: "cube") }
                    Button {
                        pick(CargoType(name: CargoLabel.cylinder.localized, shape: .cylinder, lengthMM: 400, widthMM: 400, heightMM: 600,
                                       weightKg: 20, quantity: 4, custom: true))
                    } label: { Label(tr("円柱（フリー）", "Cylinder (custom)"), systemImage: "cylinder") }
                    NavigationLink {
                        BulkEntryView { cargo in
                            onPickMany(cargo)
                            dismiss()
                        }
                    } label: { Label(tr("まとめて入力", "Quick entry"), systemImage: "tablecells").foregroundStyle(Theme.accent) }
                }
                let presets = Catalog.cargoPresets
                ForEach(Array(Set(presets.map(\.group))).sorted(by: { a, b in
                    presets.firstIndex { $0.group == a }! < presets.firstIndex { $0.group == b }!
                }), id: \.self) { g in
                    Section {
                        ForEach(presets.filter { $0.group == g }) { p in
                            row(p.cargo)
                        }
                        // 自分で登録した荷物は「その他」の後ろに並べる（左スワイプで削除）
                        if g == otherGroup {
                            ForEach(saved) { c in
                                row(c, mine: true)
                            }
                            .onDelete { idx in
                                saved.remove(atOffsets: idx)
                                SavedCargo.save(saved)
                            }
                        }
                    } header: {
                        Text(g)
                    } footer: {
                        if g == otherGroup {
                            Text(tr("荷物の編集画面の「その他に登録」で、ここに追加できます。左にスワイプで削除。",
                                    "Add your own here with “Save to Other” in the package editor. Swipe left to delete."))
                        }
                    }
                }
            }
            .themedList()
            .navigationTitle(tr("荷物を追加", "Add cargo"))
            .navigationBarTitleDisplayMode(.inline)
            .task {
                guard allowPalletSets else { return }
                do { sets = try PalletSetArchive.load() }
                catch { archiveError = true }
            }
            .alert(tr("パレットセットを読み書きできませんでした", "Could not access pallet sets."), isPresented: $archiveError) {
                Button("OK", role: .cancel) {}
            }
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(tr("閉じる", "Close")) { dismiss() } } }
        }
    }

    private var otherGroup: String { tr("その他", "Other") }

    private func row(_ c: CargoType, mine: Bool = false) -> some View {
        Button { pick(c) } label: {
            HStack(spacing: 10) {
                CargoIcon(cargo: c)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(c.displayName).font(.headline).foregroundStyle(Theme.ink)
                        if mine {
                            Text(tr("登録", "Saved")).font(.caption2.bold())
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Capsule().fill(Theme.accent.opacity(0.2)))
                        }
                    }
                    Text("\(c.sizeText)・\(Fmt.kg(c.weightKg))").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func pick(_ c: CargoType) {
        var n = c
        n.id = UUID()
        onPick(n)
        dismiss()
    }
}

private struct PalletSetSection: View {
    @Binding var sets: [PalletSet]
    @Binding var archiveError: Bool
    let hasCargo: Bool
    let onPick: (PalletSet, Bool) -> Void
    @State private var pending: PalletSet?

    var body: some View {
        Section {
            ForEach(sets) { set in
                Button {
                    if hasCargo { pending = set } else { onPick(set, false) }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: ContainerCategory.pallet.icon).foregroundStyle(Theme.accent)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(set.name).font(.headline).foregroundStyle(Theme.ink)
                            Text(set.summary).font(.caption).foregroundStyle(Theme.muted)
                        }
                    }
                }
            }
            .onDelete { indices in
                var updated = sets
                updated.remove(atOffsets: indices)
                do {
                    try PalletSetArchive.save(updated)
                    sets = updated
                } catch { archiveError = true }
            }
        } header: {
            Text(tr("パレットセット", "Pallet sets"))
        } footer: {
            Text(tr("積み付けたまま1枚ずつ積み込みます。左にスワイプで削除できます。",
                    "Each pallet stays intact. Swipe left to delete a set."))
        }
        .confirmationDialog(pending?.name ?? "", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), titleVisibility: .visible, presenting: pending) { set in
            Button(tr("今の荷物と入れ替える", "Replace current cargo"), role: .destructive) { onPick(set, true) }
            Button(tr("今の荷物に追加する", "Add to current cargo")) { onPick(set, false) }
            Button(tr("キャンセル", "Cancel"), role: .cancel) {}
        } message: { set in
            Text(tr("\(set.summary)\n元の荷物が入力済みの場合は、二重に積まないように入れ替えてください。",
                    "\(set.summary)\nIf the original items are already listed, replace them to avoid counting them twice."))
        }
    }
}

struct CargoEditor: View {
    // 1文字ごとに全配置を保存しないよう、編集中の荷物だけを保持する。
    @State private var cargo: CargoType
    private let commit: (CargoType) -> Void
    @Environment(\.scenePhase) private var phase

    init(cargo: CargoType, commit: @escaping (CargoType) -> Void) {
        _cargo = State(initialValue: cargo)
        self.commit = commit
    }

    @Environment(\.dismiss) private var dismiss
    @State private var registeredMessage: String?
    @State private var confirmOverwrite = false

    @State private var lengthUnit = InputUnit.length
    @State private var weightUnit = InputUnit.weight

    /// 入力したら「未入力」の印を外す
    private func filling(_ path: WritableKeyPath<CargoType, Double>, _ blank: CargoType.Blank) -> Binding<Double> {
        Binding(get: { cargo[keyPath: path] }, set: { cargo[keyPath: path] = $0; cargo.fill(blank) })
    }

    private func unitHeader(_ title: String, _ selection: Binding<InputUnit>) -> some View {
        HStack {
            Text(title)
            Spacer()
            InputUnitMenu(title: title, selection: selection)
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(tr("名前", "Name")) {
                    TextField(tr("名前", "Name"), text: $cargo.displayName)
                }
                Section {
                    // 形を選べるのはフリーの荷物だけ（プリセットは形が決まっている）
                    if cargo.custom == true {
                        Picker(tr("形", "Shape"), selection: $cargo.shape) {
                            ForEach(CargoShape.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                    }
                    if cargo.packingShape == .box {
                        NumberField(label: tr("長さ", "Length"), value: filling(\.lengthMM, .length), unit: lengthUnit, maxValue: Limits.cargoSize, step: lengthUnit.increment, blank: cargo.isBlank(.length))
                        NumberField(label: tr("幅", "Width"), value: filling(\.widthMM, .width), unit: lengthUnit, maxValue: Limits.cargoSize, step: lengthUnit.increment, blank: cargo.isBlank(.width))
                    } else {
                        NumberField(label: tr("直径", "Diameter"), value: Binding(
                            get: { cargo.lengthMM }, set: { cargo.lengthMM = $0; cargo.widthMM = $0; cargo.fill(.length, .width) }), unit: lengthUnit, maxValue: Limits.cargoSize, step: lengthUnit.increment, blank: cargo.isBlank(.length))
                    }
                    NumberField(label: tr("高さ", "Height"), value: filling(\.heightMM, .height), unit: lengthUnit, maxValue: Limits.cargoSize, step: lengthUnit.increment, blank: cargo.isBlank(.height))
                    ScaleButtons(cargo: $cargo).disabled(cargo.sizeBlank)
                } header: {
                    unitHeader(tr("形と大きさ", "Shape & size"), $lengthUnit)
                }
                Section {
                    NumberField(label: tr("1個の重さ", "Weight each"), value: filling(\.weightKg, .weight), unit: weightUnit, minValue: 0, maxValue: Limits.cargoWeight, step: weightUnit.increment, blank: cargo.isBlank(.weight))
                    HStack {
                        Text(tr("個数", "Quantity"))
                        Spacer()
                        TextField("", value: Binding<Int?>(
                                    get: { cargo.isBlank(.quantity) ? nil : cargo.quantity },
                                    set: { if let n = $0 { cargo.quantity = min(Limits.cargoQuantity, max(1, n)); cargo.fill(.quantity) } }),
                                  format: .number,
                                  prompt: cargo.isBlank(.quantity) ? Text(tr("未入力", "Blank")).foregroundStyle(.orange) : nil)
                            .keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 70)
                            .textFieldStyle(.roundedBorder)
                            .modifier(NumericTapArea())
                        FastStepper {
                            cargo.quantity = min(Limits.cargoQuantity, cargo.quantity + 1)
                            cargo.fill(.quantity)
                        } onDecrement: {
                            cargo.quantity = max(1, cargo.quantity - 1)
                            cargo.fill(.quantity)
                        }
                    }
                } header: {
                    unitHeader(tr("重さと数", "Weight & quantity"), $weightUnit)
                } footer: {
                    Text(Limits.cargoNote(length: lengthUnit, mass: weightUnit))
                }
                Section {
                    Toggle(tr("横倒しにしてよい", "Can be laid on its side"), isOn: $cargo.allowTipping)
                    Toggle(tr("上に積んでよい", "Can be stacked on"), isOn: $cargo.stackable)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(tr("色", "Color"))
                        HuePalette(hue: $cargo.hue)
                    }
                    .padding(.vertical, 4)
                    CargoPatternPicker(cargo: $cargo)
                } header: {
                    Text(tr("積み方", "Loading rules"))
                } footer: {
                    Text(tr("「横倒し」をオフにすると、高さの向きを変えずに積みます（向きの回転は常にします）。",
                            "With “laid on its side” off, the height direction is kept (turning is always allowed)."))
                }
                Section {
                    Button {
                        // 同じ名前があれば、上書きしてよいか先に聞く
                        if SavedCargo.load().contains(where: { $0.displayName == cargo.displayName }) {
                            confirmOverwrite = true
                        } else {
                            SavedCargo.register(cargo)
                            registeredMessage = tr("「\(cargo.displayName)」を「その他」に登録しました", "Saved “\(cargo.displayName)” to Other")
                        }
                    } label: {
                        Label(tr("その他に登録", "Save to Other"), systemImage: "square.and.arrow.down")
                    }
                    .disabled(cargo.displayName.trimmingCharacters(in: .whitespaces).isEmpty)
                } footer: {
                    Text(tr("この荷物（名前・形・大きさ・重さ・個数・積み方）を、荷物を追加画面の「その他」に登録します。同じ名前があれば上書きします。",
                            "Saves this package (name, shape, size, weight, quantity, rules) to “Other” in Add cargo. Same name is overwritten."))
                }
            }
            .themedList()
            .alert(registeredMessage ?? "", isPresented: Binding(get: { registeredMessage != nil },
                                                                  set: { if !$0 { registeredMessage = nil } })) {
                Button("OK", role: .cancel) {}
            }
            .alert(tr("同じ名称があります。上書きしますか？", "A package with the same name exists. Overwrite it?"),
                   isPresented: $confirmOverwrite) {
                Button(tr("上書きする", "Overwrite"), role: .destructive) {
                    SavedCargo.register(cargo)
                    registeredMessage = tr("「\(cargo.displayName)」を上書き登録しました", "Updated “\(cargo.displayName)”")
                }
                Button(tr("キャンセル", "Cancel"), role: .cancel) {}
            } message: {
                Text(tr("名前を変えると、別の荷物として登録できます。", "Change the name to save it as a separate package."))
            }
            .navigationTitle(cargo.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("完了", "Done")) { dismiss() } } }
            .keyboardDone()
        }
        .onDisappear { commit(cargo) }
        .onChange(of: phase) { _, phase in
            if phase == .background { commit(cargo) }
        }
    }
}

/// 形を保ったまま拡大・縮小するボタン
struct ScaleButtons: View {
    @Binding var cargo: CargoType
    var body: some View {
        HStack {
            Text(tr("拡大・縮小", "Scale")).foregroundStyle(.secondary)
            Spacer()
            ForEach([0.5, 0.9, 1.1, 2.0], id: \.self) { f in
                Button("×\(f == 0.5 ? "0.5" : f == 2 ? "2" : String(format: "%.1f", f))") {
                    // 上限を超えない倍率にそろえる（形を保つ）
                    let biggest = max(cargo.lengthMM, cargo.widthMM, cargo.heightMM)
                    let g = min(f, Limits.cargoSize / biggest)
                    cargo.lengthMM = max(1, (cargo.lengthMM * g).rounded())
                    cargo.widthMM = max(1, (cargo.widthMM * g).rounded())
                    cargo.heightMM = max(1, (cargo.heightMM * g).rounded())
                }
                .buttonStyle(.bordered)
                .font(.caption)
            }
        }
    }
}

/// 荷物の色：丸い色見本から選ぶ。最後の虹色の丸で好きな色（色相）を細かく選べる
struct HuePalette: View {
    @Binding var hue: Double
    @State private var showCustom = false

    /// 赤・オレンジ・黄・黄緑・緑・青緑・水色・青・紫・ピンク
    static let presets: [Double] = [0.0, 0.08, 0.15, 0.25, 0.35, 0.47, 0.55, 0.63, 0.75, 0.88]

    private func color(_ h: Double) -> Color { Color(hue: h, saturation: 0.5, brightness: 0.9) }
    private var isPreset: Bool { Self.presets.contains { abs($0 - hue) < 0.003 } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Self.presets, id: \.self) { h in
                        let selected = abs(h - hue) < 0.003
                        Circle()
                            .fill(color(h))
                            .frame(width: 36, height: 36)
                            .overlay(Circle().stroke(Theme.accent, lineWidth: selected ? 3 : 0).padding(-4))
                            .contentShape(Circle())
                            .onTapGesture { hue = h; showCustom = false }
                            .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                    // 虹色の丸：好きな色
                    Circle()
                        .fill(color(hue))
                        .frame(width: 26, height: 26)
                        .padding(5)
                        .overlay(Circle().strokeBorder(
                            AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center),
                            lineWidth: 5))
                        .overlay(Circle().stroke(Theme.accent, lineWidth: (!isPreset || showCustom) ? 3 : 0).padding(-4))
                        .contentShape(Circle())
                        .onTapGesture { showCustom.toggle() }
                        .accessibilityLabel(tr("好きな色", "Custom color"))
                }
                .padding(6)
            }
            if showCustom {
                Slider(value: $hue, in: 0...1)
                    .tint(color(hue))
            }
        }
    }
}

/// 登録したフリーの輸送機器（名前つき）
enum SavedTransport {
    private static let key = "savedTransports"

    static func load() -> [ContainerSpec] {
        guard let d = UserDefaults.standard.data(forKey: key),
              let a = try? JSONDecoder().decode([ContainerSpec].self, from: d) else { return [] }
        return a
    }

    static func save(_ a: [ContainerSpec]) {
        if let d = try? JSONEncoder().encode(a) { UserDefaults.standard.set(d, forKey: key) }
    }

    /// 登録する。同じ名前があれば上書き。一覧では id を名前ごとに分ける
    static func register(_ c: ContainerSpec) {
        var a = load()
        var n = c
        n.id = "saved-" + UUID().uuidString
        if let i = a.firstIndex(where: { $0.name == c.name }) { a[i] = n } else { a.append(n) }
        save(a)
    }
}

/// −／＋ボタン。押し続けると、すぐに連続で変わり、短い時間でどんどん速くなる
/// （iPhone 標準のものより早く加速する）
struct FastStepper: View {
    var onIncrement: () -> Void
    var onDecrement: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            RepeatButton(systemImage: "minus", action: onDecrement)
            Divider().frame(height: 18)
            RepeatButton(systemImage: "plus", action: onIncrement)
        }
        .background(Color(.tertiarySystemFill), in: Capsule())
        .fixedSize()
    }
}

private struct RepeatButton: View {
    let systemImage: String
    let action: () -> Void
    @State private var timer: Timer?
    @State private var start = Date()
    @State private var pressed = false

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 17, weight: .semibold))
            .frame(width: 46, height: 32)
            .contentShape(Rectangle())
            .opacity(pressed ? 0.4 : 1)
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in if !pressed { begin() } }
                    .onEnded { _ in end() }
            )
            .accessibilityElement()
            .accessibilityLabel(systemImage == "plus" ? tr("増やす", "Increase") : tr("減らす", "Decrease"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }

    private func begin() {
        pressed = true
        start = Date()
        action()   // 押した瞬間に1回
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        timer?.invalidate()
        let t = Timer(timeInterval: 0.08, repeats: true) { _ in
            let held = Date().timeIntervalSince(start)
            guard held > 0.35 else { return }          // 0.35秒押し続けたら連続で変わり始める
            let times = held > 1.6 ? 10 : held > 0.9 ? 3 : 1   // 0.9秒で3倍、1.6秒で10倍の速さ
            for _ in 0..<times { action() }
        }
        // 指で押している間（スクロールの追跡中）も止まらないように
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func end() {
        pressed = false
        timer?.invalidate()
        timer = nil
    }
}
