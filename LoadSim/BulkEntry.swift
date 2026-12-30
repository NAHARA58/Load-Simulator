import SwiftUI

/// まとめて入力：表に直接打ち込んで、何種類もの荷物をまとめて作る。四角柱と円柱で表を分ける
struct BulkEntryView: View {
    let onCreate: ([CargoType]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var shape: CargoShape = .box
    @State private var boxes = Self.rows(10, .box)
    @State private var cylinders = Self.rows(10, .cylinder)
    @State private var lengthUnit: InputUnit = DisplayUnits.imperial ? .inch : .cm
    @State private var weightUnit: InputUnit = .weight
    @State private var confirmLeave = false
    @FocusState private var focus: Cell?

    enum Column: Hashable {
        case name, length, width, height, weight, quantity
    }
    struct Cell: Hashable {
        let row: UUID
        let column: Column
    }

    private static func rows(_ n: Int, _ shape: CargoShape) -> [ScanDraft] {
        (0..<n).map { _ in
            var record = ScanRecord()
            record.cylinder = shape == .cylinder
            return ScanDraft(record: record, guessed: .cm, strip: nil)
        }
    }

    private var columns: [Column] {
        shape == .box ? [.name, .length, .width, .height, .weight, .quantity] : [.name, .length, .height, .weight, .quantity]
    }
    private var current: Binding<[ScanDraft]> { shape == .box ? $boxes : $cylinders }

    /// 入力のある行。単位は表の上で選んだものを使う
    private func filled(_ rows: [ScanDraft]) -> [ScanDraft] {
        rows.filter(\.hasContent).map {
            var d = $0
            d.lengthUnit = lengthUnit
            d.weightUnit = weightUnit
            return d
        }
    }
    private var entries: [ScanDraft] { filled(boxes) + filled(cylinders) }

    var body: some View {
        let entries = entries
        let invalid = entries.filter { !$0.ready }.count
        let sizeBlank = entries.filter { !$0.sizeOK }.count
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Picker(tr("形", "Shape"), selection: $shape) {
                        Text(title(.box, boxes)).tag(CargoShape.box)
                        Text(title(.cylinder, cylinders)).tag(CargoShape.cylinder)
                    }
                    .pickerStyle(.segmented)
                    HStack(spacing: 8) {
                        Text(tr("単位", "Units")).font(.subheadline).foregroundStyle(Theme.muted)
                        InputUnitMenu(title: tr("長さ", "Length"), selection: $lengthUnit)
                        InputUnitMenu(title: tr("重さ", "Weight"), selection: $weightUnit)
                        Spacer(minLength: 0)
                    }
                    table
                    Button { addRow(proxy) } label: {
                        Label(tr("行を追加", "Add row"), systemImage: "plus.circle.fill")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .background(.white, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .id("add")
                    Text(tr("入力した行だけを作成します。空欄のままでも作成できます（重さは0kg、個数は1個として扱います）。",
                            "Only rows with something entered are created. You can leave cells blank (weight counts as 0 and quantity as 1)."))
                        .font(.footnote).foregroundStyle(Theme.muted)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.background)
        .navigationTitle(tr("まとめて入力", "Quick entry"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden()
        .interactiveDismissDisabled(!entries.isEmpty)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button { if entries.isEmpty { dismiss() } else { confirmLeave = true } } label: {
                    Image(systemName: "chevron.backward").fontWeight(.semibold)
                }
                .accessibilityLabel(tr("戻る", "Back"))
            }
            ToolbarItemGroup(placement: .keyboard) {
                Button(tr("次へ", "Next")) { move() }
                Spacer()
                Button(tr("完了", "Done")) { focus = nil }
            }
        }
        .alert(tr("入力した内容を破棄しますか？", "Discard what you entered?"), isPresented: $confirmLeave) {
            Button(tr("破棄する", "Discard"), role: .destructive) { dismiss() }
            Button(tr("キャンセル", "Cancel"), role: .cancel) {}
        }
        .safeAreaInset(edge: .bottom) {
            // 入力中は表を広く見せる
            if focus == nil {
                VStack(spacing: 6) {
                    if invalid > 0 {
                        note(tr("入力できない数字（赤い欄）がある行が\(invalid)行あります。", "Rows with invalid numbers (red): \(invalid)."), .red)
                    } else if sizeBlank > 0 {
                        note(tr("サイズが空欄の荷物（\(sizeBlank)種類）は、作成後に入力するまで積込みの計算に入りません。",
                                "Items with blank sizes (\(sizeBlank)) are left out of loading until you enter the size."), Theme.muted)
                    }
                    Button { create(entries) } label: {
                        Label(tr("\(entries.count)種類の荷物を作成", entries.count == 1 ? "Create 1 item" : "Create \(entries.count) items"),
                              systemImage: "shippingbox")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .font(.headline).buttonBorderShape(.roundedRectangle(radius: 14))
                    .disabled(entries.isEmpty || invalid > 0)
                }
                .padding(.horizontal)
                .padding(.vertical, 8)
                .background(Theme.background)
            }
        }
    }

    private func note(_ text: String, _ color: Color) -> some View {
        Text(text).font(.footnote).foregroundStyle(color)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func title(_ shape: CargoShape, _ rows: [ScanDraft]) -> String {
        let n = rows.filter(\.hasContent).count
        return n == 0 ? shape.label : "\(shape.label) (\(n))"
    }

    // MARK: 表

    private var table: some View {
        LazyVStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(columns, id: \.self) { column in
                    VStack(spacing: 1) {
                        Text(label(column)).font(.caption.weight(.semibold))
                        if let unit = unit(column) { Text("(\(unit))").font(.caption2) }
                    }
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .modifier(GridCell(column: column, last: column == columns.last, height: 40))
                }
            }
            .background(Theme.chip)
            ForEach(current) { $row in
                Rectangle().fill(Theme.line).frame(height: 1)
                HStack(spacing: 0) {
                    ForEach(columns, id: \.self) { column in
                        cell($row, column)
                            .modifier(GridCell(column: column, last: column == columns.last, height: 44))
                    }
                }
                .id(row.id)
            }
        }
        .background(.white)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
    }

    @ViewBuilder private func cell(_ row: Binding<ScanDraft>, _ column: Column) -> some View {
        let id = Cell(row: row.wrappedValue.id, column: column)
        if column == .name {
            TextField("", text: row.name)
                .font(.subheadline)
                .focused($focus, equals: id)
                .submitLabel(.next)
                .onSubmit { move(from: id) }
                .padding(.horizontal, 8)
                .frame(maxHeight: .infinity)
                .background(focus == id ? Theme.accent.opacity(0.1) : .clear)
                .contentShape(Rectangle())
                .onTapGesture { focus = id }
                .accessibilityLabel(label(column))
        } else {
            BulkNumberCell(label: label(column), value: value(row, column), whole: column == .quantity,
                           valid: valid(row.wrappedValue, column), id: id, focus: $focus)
        }
    }

    private func value(_ row: Binding<ScanDraft>, _ column: Column) -> Binding<Double?> {
        switch column {
        case .width: return row.width
        case .height: return row.height
        case .weight: return row.weight
        case .quantity: return row.quantity
        case .name, .length: return row.length
        }
    }

    private func valid(_ row: ScanDraft, _ column: Column) -> Bool {
        var d = row
        d.lengthUnit = lengthUnit
        d.weightUnit = weightUnit
        switch column {
        case .name: return true
        case .length: return d.lengthOK(d.length)
        case .width: return d.lengthOK(d.width)
        case .height: return d.lengthOK(d.height)
        case .weight: return d.weightOK
        case .quantity: return d.quantityOK
        }
    }

    private func label(_ column: Column) -> String {
        switch column {
        case .name: return tr("品名", "Name")
        case .length: return shape == .box ? tr("長さ", "Length") : tr("直径", "Dia.")
        case .width: return tr("幅", "Width")
        case .height: return tr("高さ", "Height")
        case .weight: return tr("重さ", "Weight")
        case .quantity: return tr("個数", "Qty")
        }
    }

    private func unit(_ column: Column) -> String? {
        switch column {
        case .length, .width, .height: return lengthUnit.symbol
        case .weight: return weightUnit.symbol
        case .name, .quantity: return nil
        }
    }

    // MARK: 操作

    /// 右の欄へ。行の最後なら次の行の品名へ
    private func move(from cell: Cell? = nil) {
        let rows = current.wrappedValue
        guard let now = cell ?? focus, let r = rows.firstIndex(where: { $0.id == now.row }),
              let c = columns.firstIndex(of: now.column) else { return }
        if c + 1 < columns.count {
            focus = Cell(row: now.row, column: columns[c + 1])
        } else if r + 1 < rows.count {
            focus = Cell(row: rows[r + 1].id, column: columns[0])
        } else {
            focus = nil
        }
    }

    private func addRow(_ proxy: ScrollViewProxy) {
        current.wrappedValue += Self.rows(1, shape)
        withAnimation { proxy.scrollTo("add", anchor: .bottom) }
    }

    private func create(_ entries: [ScanDraft]) {
        // 隣り合う荷物を見分けやすいよう、色見本を順に使う
        let hues = HuePalette.presets
        let start = Int.random(in: 0..<hues.count)
        let cargo = entries.enumerated().compactMap { i, d in d.cargo(number: i + 1, hue: hues[(start + i * 3) % hues.count]) }
        guard !cargo.isEmpty else { return }
        onCreate(cargo)
    }
}

/// 表のます目。品名だけを広く取る
private struct GridCell: ViewModifier {
    let column: BulkEntryView.Column
    let last: Bool
    let height: CGFloat

    func body(content: Content) -> some View {
        Group {
            if column == .name {
                content.frame(maxWidth: .infinity)
            } else {
                content.frame(maxWidth: 58)
            }
        }
        .frame(height: height)
        .overlay(alignment: .trailing) {
            if !last { Rectangle().fill(Theme.line).frame(width: 1) }
        }
    }
}

/// 数字のます目。1文字ごとに反映する
private struct BulkNumberCell: View {
    let label: String
    @Binding var value: Double?
    let whole: Bool
    let valid: Bool
    let id: BulkEntryView.Cell
    var focus: FocusState<BulkEntryView.Cell?>.Binding
    @State private var text = ""

    var body: some View {
        TextField("", text: $text)
            .keyboardType(whole ? .numberPad : .decimalPad)
            .font(.subheadline.monospacedDigit())
            .multilineTextAlignment(.trailing)
            .minimumScaleFactor(0.7)
            .focused(focus, equals: id)
            .foregroundStyle(valid ? Theme.ink : .red)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(!valid ? Color.red.opacity(0.12) : focus.wrappedValue == id ? Theme.accent.opacity(0.1) : .clear)
            .contentShape(Rectangle())
            .onTapGesture { focus.wrappedValue = id }
            .accessibilityLabel(label)
            .onAppear { text = value?.formatted(.number.grouping(.never).precision(.fractionLength(0...3))) ?? "" }
            .onChange(of: text) { _, new in
                guard focus.wrappedValue == id else { return }
                value = Double(new.replacingOccurrences(of: ",", with: "."))
            }
    }
}
