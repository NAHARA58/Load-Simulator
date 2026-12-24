import SwiftUI

/// 完成した配置から、奥から扉側へ、同じ奥行きでは下から上の順に再生する。
struct LoadPlayback: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @StateObject private var scene = SceneController()
    @State private var unitIndex = 0
    @State private var step = 0
    @State private var playing = true
    private static let baseItemsPerSecond = 8.0
    @State private var speed = 1.0
    @State private var showingSpeeds = false
    /// 確認画面の陰影の設定。再生中に切り替えたら、閉じた後の表示もそろえる。
    @Binding private var highlightContacts: Bool
    private let units: [LoadUnit]
    private let types: [UUID: CargoType]

    @MainActor
    init(store: PlanStore, highlightContacts: Binding<Bool>) {
        _highlightContacts = highlightContacts
        types = Dictionary(uniqueKeysWithValues: store.cargo.map { ($0.id, $0) })
        let main = LoadUnit(container: store.container, placed: store.inside)
        units = ([main] + store.extras).map { unit in
            var result = unit
            result.placed = Self.loadingOrder(unit.placed)
            return result
        }
    }

    private static func loadingOrder(_ items: [Placed]) -> [Placed] {
        let boxes = items.filter { !$0.outside }.sorted { $0.z < $1.z }
        var depth = boxes.map(\.x)
        var tops: [Int: [Int]] = [:]
        for (i, box) in boxes.enumerated() {
            // 複数の箱をまたぐ荷物は、一番手前の支えが積まれるまで待つ。
            let level = Int(box.z)
            for key in (level - 1)...(level + 1) {
                guard let candidates = tops[key] else { continue }
                for j in candidates {
                    let base = boxes[j]
                    if abs(base.maxZ - box.z) < 1,
                       base.x < box.maxX - 0.5, box.x < base.maxX - 0.5,
                       base.y < box.maxY - 0.5, box.y < base.maxY - 0.5 {
                        depth[i] = max(depth[i], depth[j])
                    }
                }
            }
            tops[Int(box.maxZ), default: []].append(i)
        }
        return boxes.indices.sorted { i, j in
            if depth[i] != depth[j] { return depth[i] < depth[j] }
            if boxes[i].z != boxes[j].z { return boxes[i].z < boxes[j].z }
            return boxes[i].y < boxes[j].y
        }.map { boxes[$0] }
    }

    private var unit: LoadUnit { units[unitIndex] }
    private var count: Int { unit.placed.count }
    private var current: CargoType? {
        guard step > 0, step <= count else { return nil }
        return types[unit.placed[step - 1].typeID]
    }

    private var previousUnit: Int? {
        units.indices[..<unitIndex].last { !units[$0].placed.isEmpty }
    }

    private var nextUnit: Int? {
        units.indices[(unitIndex + 1)...].first { !units[$0].placed.isEmpty }
    }

    private func selectUnit(_ index: Int) {
        unitIndex = index
        step = 0
        scene.preparePlayback(units[index], types: types)
    }

    private func seek(_ value: Int) {
        playing = false
        step = min(count, max(0, value))
        scene.showSteps(step)
    }

    private func toggle() {
        if playing {
            seek(step)
        } else {
            if step == count {
                selectUnit(units.indices.first { !units[$0].placed.isEmpty } ?? 0)
            }
            playing = true
        }
    }

    private func play() async {
        guard playing else { return }
        do {
            try await Task.sleep(for: .milliseconds(350))
            while playing && !Task.isCancelled {
                if step == count {
                    guard let next = nextUnit else {
                        playing = false
                        return
                    }
                    selectUnit(next)
                    try await Task.sleep(for: .milliseconds(500))
                    continue
                }
                step += 1
                scene.showSteps(step)
                try await Task.sleep(for: .seconds(1 / (Self.baseItemsPerSecond * speed)))
            }
        } catch { return } // 一時停止または画面を閉じたとき
    }

    var body: some View {
        VStack(spacing: 0) {
            Text(tr("積付手順", "Loading sequence"))
                .font(.headline)
                .padding(.horizontal, 68)
                .frame(maxWidth: .infinity, minHeight: 44)
                .overlay(alignment: .leading) {
                    Button(tr("閉じる", "Close")) { dismiss() }
                        .frame(minHeight: 44)
                }
                .padding(.horizontal)
            SceneContainerView(controller: scene)
                .background {
                    GeometryReader { area in
                        Color.clear.onChange(of: area.size, initial: true) { _, size in
                            scene.updatePlaybackSize(size)
                        }
                    }
                }
                .overlay(alignment: .top) {
                    Menu {
                        ForEach(units.indices, id: \.self) { i in
                            Button("\(i + 1) · \(units[i].container.name)") {
                                playing = false
                                selectUnit(i)
                            }
                        }
                    } label: {
                        HStack {
                            Text("\(unitIndex + 1)/\(units.count)  \(unit.container.name)").lineLimit(1)
                            if units.count > 1 { Image(systemName: "chevron.down") }
                        }
                        .font(.subheadline.bold()).padding(10).background(.thinMaterial, in: Capsule())
                    }
                    .disabled(units.count == 1)
                    .padding(8)
                }
                .overlay(alignment: .bottom) {
                    HStack {
                        ResetViewButton { scene.resetCamera() }
                        RotateButton { dx, dy in scene.orbit(dx: dx, dy: dy) }
                        ContactShadowButton(isOn: $scene.highlightContacts)
                    }
                    .padding(.bottom, 12)
                }
                .overlay(alignment: .bottomTrailing) {
                    if showingSpeeds { speedChoices }
                }
            controls
        }
        .background(Theme.background)
        .tint(Theme.accent)
        .onAppear { selectUnit(units.indices.first { !units[$0].placed.isEmpty } ?? 0) }
        .onChange(of: phase) { _, newPhase in
            if newPhase != .active { seek(step) }
        }
        .onChange(of: scene.highlightContacts) { _, isOn in highlightContacts = isOn }
        .task(id: playing) { await play() }
    }

    // 再生位置が更新され続けても選択できるよう、画面内のボタンで直接変更する。
    private var speedChoices: some View {
        HStack(spacing: 2) {
            ForEach([0.5, 1, 2, 4, 8], id: \.self) { rate in
                Button {
                    speed = rate
                    showingSpeeds = false
                } label: {
                    Text("\(rate.formatted())×")
                        .font(.subheadline.bold())
                        .foregroundStyle(speed == rate ? Color.white : Theme.accent)
                        .frame(width: 48, height: 44)
                        .background(speed == rate ? Theme.accent : Color.clear, in: Capsule())
                }
                .accessibilityAddTraits(speed == rate ? .isSelected : [])
            }
        }
        .buttonStyle(.plain)
        .padding(4)
        .background(.regularMaterial, in: Capsule())
        .padding(.trailing, 16)
        .padding(.bottom, 66)
    }

    private var controls: some View {
        VStack(spacing: 4) {
            HStack {
                if let item = current {
                    Circle().fill(item.color).frame(width: 12, height: 12)
                    Text(item.displayName).lineLimit(1)
                } else {
                    Text(tr("積込み開始前", "Before loading"))
                }
                Spacer()
                Text("\(step) / \(count)").monospacedDigit()
            }
            .font(.subheadline.bold())
            HStack(spacing: 4) {
                Button { seek(0) } label: {
                    Image(systemName: "arrow.counterclockwise").frame(width: 44, height: 44)
                }
                .accessibilityLabel(tr("最初に戻る", "Start over"))
                Slider(value: Binding(get: { Double(step) }, set: { seek(Int($0.rounded())) }),
                       in: 0...Double(max(1, count)), step: 1)
                    .disabled(count == 0)
                    .accessibilityLabel(tr("積付位置", "Loading step"))
                Button { showingSpeeds.toggle() } label: {
                    Text("\(speed.formatted())×").font(.headline)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel(tr("再生速度", "Playback speed"))
                .accessibilityValue("\(speed.formatted())×")
            }
            HStack(spacing: 0) {
                Button { if let previousUnit { selectUnit(previousUnit) } } label: {
                    Image(systemName: "backward.end.fill").frame(width: 44, height: 44)
                }
                .disabled(previousUnit == nil)
                .accessibilityLabel(tr("前の積み付け", "Previous load"))
                Spacer()
                Button { seek(step - 1) } label: { Image(systemName: "backward.frame.fill").frame(width: 44, height: 44) }
                    .disabled(step == 0)
                    .accessibilityLabel(tr("1個戻る", "Previous item"))
                Spacer()
                Button(action: toggle) {
                    Image(systemName: playing ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 46))
                }
                .accessibilityLabel(playing ? tr("一時停止", "Pause") : tr("再生", "Play"))
                Spacer()
                Button { seek(step + 1) } label: { Image(systemName: "forward.frame.fill").frame(width: 44, height: 44) }
                    .disabled(step == count)
                    .accessibilityLabel(tr("1個進む", "Next item"))
                Spacer()
                Button { if let nextUnit { selectUnit(nextUnit) } } label: {
                    Image(systemName: "forward.end.fill").frame(width: 44, height: 44)
                }
                .disabled(nextUnit == nil)
                .accessibilityLabel(tr("次の積み付け", "Next load"))
            }
            .font(.title3)
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
    }
}
