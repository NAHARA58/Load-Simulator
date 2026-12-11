import SwiftUI

/// 3D で積載状態を見る・手で動かす画面
struct LoadView: View {
    @EnvironmentObject var store: PlanStore
    @StateObject private var scene = SceneController()
    @State private var editMode = false
    @State private var showUnplaced = false
    @State private var busy = false

    private var types: [UUID: CargoType] { Dictionary(uniqueKeysWithValues: store.cargo.map { ($0.id, $0) }) }

    var body: some View {
        ZStack(alignment: .top) {
            SceneContainerView(controller: scene)
                .ignoresSafeArea(edges: .bottom)
            VStack(spacing: 8) {
                statsBar
                if let m = scene.message {
                    Text(m).font(.footnote).padding(6)
                        .background(.red.opacity(0.85), in: Capsule()).foregroundStyle(.white)
                }
                Spacer()
                if busy { ProgressView(tr("計算中…", "Calculating…")).padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12)) }
                Spacer()
                HStack {
                    Spacer()
                    RotateButton { dx, dy in scene.orbit(dx: dx, dy: dy) }
                }
                bottomBar
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .navigationTitle(store.container.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { scene.resetCamera() } label: { Image(systemName: "camera.metering.center.weighted") }
            }
        }
        .onAppear {
            scene.store = store
            scene.sync(force: true)
        }
        .onChange(of: store.placed) { _, _ in scene.sync() }
        .onChange(of: store.container) { _, _ in scene.sync() }
        .onChange(of: editMode) { _, v in scene.editMode = v }
        .sheet(isPresented: $showUnplaced) { unplacedSheet }
    }

    // MARK: - 上：集計

    private var statsBar: some View {
        let c = store.container
        let wRatio = c.maxLoadKg > 0 ? store.placedWeight / c.maxLoadKg : 0
        let vRatio = c.volumeM3 > 0 ? store.placedVolume / c.volumeM3 : 0
        let left = store.cargo.reduce(0) { $0 + store.remaining(of: $1) }
        return HStack(spacing: 12) {
            stat(tr("個数", "Items"), "\(store.placed.count) / \(store.totalCount)", left > 0 ? .orange : .primary)
            stat(tr("重量", "Weight"), "\(Fmt.kg(store.placedWeight))\n\(Fmt.pct(wRatio))", wRatio > 1 ? .red : .primary)
            stat(tr("容積率", "Volume"), Fmt.pct(vRatio), .primary)
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private func stat(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.callout.monospacedDigit()).bold().foregroundStyle(color).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - 下：操作

    @ViewBuilder
    private var bottomBar: some View {
        VStack(spacing: 8) {
            if scene.containerSelected {
                containerPanel
            }
            if let sid = scene.selected, let p = store.placed.first(where: { $0.id == sid }), let t = store.type(p.typeID) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.name).font(.subheadline).bold()
                        Text("\(Fmt.mm(p.dx)) × \(Fmt.mm(p.dy)) × \(Fmt.mm(p.dz)) mm・\(Fmt.kg(t.weightKg))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if editMode {
                        Button { rotateSelected() } label: { Image(systemName: "rotate.right") }
                        Button(role: .destructive) { removeSelected() } label: { Image(systemName: "trash") }
                    }
                }
                .buttonStyle(.bordered)
                .padding(10)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
            HStack(spacing: 8) {
                Picker("", selection: $editMode) {
                    Text(tr("見る", "View")).tag(false)
                    Text(tr("動かす", "Move")).tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 150)
                Spacer()
                Button { showUnplaced = true } label: {
                    Label(tr("未積載", "Not loaded"), systemImage: "tray")
                }
                .buttonStyle(.bordered)
                Menu {
                    ForEach(PackMode.allCases) { m in
                        Button { autoPack(m) } label: { Label(m.label, systemImage: m.icon) }
                    }
                } label: {
                    Label(tr("自動", "Auto"), systemImage: "wand.and.stars")
                }
                .menuStyle(.button)
                .buttonStyle(.borderedProminent)
                .disabled(busy)
            }
            .padding(8)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            if editMode && scene.selected == nil && !scene.containerSelected {
                Text(tr("荷物をタップで選択、ドラッグで移動。空いている所は自動で下に落ちます。輸送機器をタップするとサイズを変えられます。", "Tap a package to select it, drag to move. It drops onto whatever is below. Tap the container to resize it."))
                    .font(.caption).foregroundStyle(.secondary)
                    .padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    /// 入れ物を選んでいるときの寸法表示（白い丸をドラッグ中も更新）
    private var containerPanel: some View {
        let c = scene.liveSize ?? store.container
        let dragging = scene.liveSize != nil
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(c.name).font(.subheadline).bold().lineLimit(1)
                Spacer()
                Button { scene.containerSelected = false } label: { Image(systemName: "xmark.circle.fill") }
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                sizeValue(c.category == .pallet ? tr("長さ", "Length") : tr("奥行き", "Length"), c.lengthMM, dragging)
                sizeValue(tr("幅", "Width"), c.widthMM, dragging)
                sizeValue(c.category == .pallet ? tr("積み高さ", "Height") : tr("高さ", "Height"), c.heightMM, dragging)
            }
            Text(tr("白い丸をドラッグしてサイズを変更（下の角：奥行き・幅／上の角：高さ）",
                    "Drag a white dot to resize (bottom corners: length & width, top corners: height)"))
                .font(.caption2).foregroundStyle(.secondary)
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }

    private func sizeValue(_ title: String, _ v: Double, _ active: Bool) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text("\(Fmt.mm(v)) mm").font(.callout.monospacedDigit()).bold()
                .foregroundStyle(active ? Color.accentColor : .primary)
        }
        .frame(maxWidth: .infinity)
    }

    private var unplacedSheet: some View {
        NavigationStack {
            List {
                let rows = store.cargo.filter { store.remaining(of: $0) > 0 }
                if rows.isEmpty {
                    Text(tr("すべて積めています", "Everything is loaded")).foregroundStyle(.secondary)
                }
                ForEach(rows) { t in
                    HStack {
                        Circle().fill(t.color).frame(width: 14, height: 14)
                        VStack(alignment: .leading) {
                            Text(t.name)
                            Text("\(t.sizeText)・\(tr("残り", "left")) \(store.remaining(of: t))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(tr("1個積む", "Add 1")) { addOne(t) }.buttonStyle(.bordered)
                    }
                }
            }
            .navigationTitle(tr("積めていない荷物", "Not loaded"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(tr("閉じる", "Close")) { showUnplaced = false } } }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - 処理

    private func autoPack(_ mode: PackMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: "packMode")
        busy = true
        let container = store.container
        let cargo = store.cargo
        let types = self.types
        Task.detached(priority: .userInitiated) {
            let result = Packer(container: container, types: types, mode: mode).pack(cargo)
            await MainActor.run {
                store.placed = result.placed
                scene.selected = nil
                busy = false
            }
        }
    }

    private func addOne(_ t: CargoType) {
        if store.placedWeight + t.weightKg > store.container.maxLoadKg {
            scene.message = tr("積載可能重量を超えます", "Exceeds the max load")
            return
        }
        if let p = Packer(container: store.container, types: types).placeOne(t, placed: store.placed) {
            store.placed.append(p)
            scene.selected = p.id
            scene.message = nil
        } else {
            scene.message = tr("空いている場所がありません", "No free space")
        }
    }

    private func rotateSelected() {
        guard let sid = scene.selected, let i = store.placed.firstIndex(where: { $0.id == sid }) else { return }
        var c = store.placed[i]
        swap(&c.dx, &c.dy)
        let packer = Packer(container: store.container, types: types)
        // はみ出す場合は入れ物の内側に寄せる
        c.x = min(c.x, store.container.lengthMM - c.dx)
        c.y = min(c.y, store.container.widthMM - c.dy)
        c.z = packer.restingZ(for: c, placed: store.placed, ignoring: sid)
        if c.x >= 0, c.y >= 0, packer.fits(c, placed: store.placed, ignoring: sid) {
            store.placed[i] = c
            scene.message = nil
        } else {
            scene.message = tr("ここでは回転できません", "Can't rotate here")
        }
    }

    private func removeSelected() {
        guard let sid = scene.selected else { return }
        store.placed.removeAll { $0.id == sid }
        scene.selected = nil
    }
}

/// 押したままドラッグすると全体の角度が変わる丸いボタン（3D AR Paint と同じ見た目）
struct RotateButton: View {
    let onDrag: (CGFloat, CGFloat) -> Void
    @State private var last: CGSize = .zero
    @State private var active = false

    var body: some View {
        Image(systemName: "rotate.3d")
            .font(.system(size: 24, weight: .bold))
            .foregroundStyle(Color(white: 0.3))
            .frame(width: 58, height: 58)
            .background(Circle().fill(.white))
            .overlay(Circle().stroke(Color(white: 0.35), lineWidth: 4))
            .scaleEffect(active ? 1.12 : 1)
            .shadow(radius: 3)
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
