import SwiftUI

/// 完成した配置から、下段優先・同じ高さでは奥から手前の順に再生する。
struct LoadPlayback: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var scene = SceneController()
    @State private var unitIndex = 0
    @State private var step = 0
    @State private var playing = true
    @State private var speed = 1.0
    private let units: [LoadUnit]
    private let types: [UUID: CargoType]

    @MainActor
    init(store: PlanStore) {
        types = Dictionary(uniqueKeysWithValues: store.cargo.map { ($0.id, $0) })
        let main = LoadUnit(container: store.container, placed: store.inside)
        units = ([main] + store.extras).map { unit in
            var result = unit
            result.placed = unit.placed.filter { !$0.outside }.sorted {
                if $0.z != $1.z { return $0.z < $1.z }
                if $0.x != $1.x { return $0.x < $1.x }
                return $0.y < $1.y
            }
            return result
        }
    }

    private var unit: LoadUnit { units[unitIndex] }
    private var count: Int { unit.placed.count }
    private var current: CargoType? {
        guard step > 0, step <= count else { return nil }
        return types[unit.placed[step - 1].typeID]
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
                    guard let next = units.indices.first(where: { $0 > unitIndex && !units[$0].placed.isEmpty }) else {
                        playing = false
                        return
                    }
                    selectUnit(next)
                    try await Task.sleep(for: .milliseconds(500))
                    continue
                }
                step += 1
                scene.showSteps(step, duration: reduceMotion ? 0 : 0.65 / speed)
                try await Task.sleep(for: .seconds(1 / speed))
            }
        } catch { return } // 一時停止または画面を閉じたとき
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button(tr("閉じる", "Close")) { dismiss() }
                Spacer()
                Text(tr("積付手順", "Loading sequence")).font(.headline)
                Spacer()
                Button { scene.resetCamera() } label: {
                    Image(systemName: "camera.metering.center.weighted").frame(width: 44, height: 44)
                }
                .accessibilityLabel(tr("視点を戻す", "Reset view"))
            }
            .padding(.horizontal)
            SceneContainerView(controller: scene)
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
            controls
        }
        .background(Theme.background)
        .tint(Theme.accent)
        .onAppear { selectUnit(units.indices.first { !units[$0].placed.isEmpty } ?? 0) }
        .onChange(of: phase) { _, newPhase in
            if newPhase != .active { seek(step) }
        }
        .task(id: playing) { await play() }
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
            Slider(value: Binding(get: { Double(step) }, set: { seek(Int($0.rounded())) }),
                   in: 0...Double(max(1, count)), step: 1)
                .disabled(count == 0)
                .accessibilityLabel(tr("積付位置", "Loading step"))
            HStack {
                Button { seek(0) } label: { Image(systemName: "backward.end.fill") }
                    .accessibilityLabel(tr("最初に戻る", "Start over"))
                Spacer()
                Button { seek(step - 1) } label: { Image(systemName: "backward.frame.fill") }
                    .disabled(step == 0)
                    .accessibilityLabel(tr("1個戻る", "Previous item"))
                Spacer()
                Button(action: toggle) {
                    Image(systemName: playing ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 46))
                }
                .accessibilityLabel(playing ? tr("一時停止", "Pause") : tr("再生", "Play"))
                Spacer()
                Button { seek(step + 1) } label: { Image(systemName: "forward.frame.fill") }
                    .disabled(step == count)
                    .accessibilityLabel(tr("1個進む", "Next item"))
                Spacer()
                Menu {
                    ForEach([0.5, 1, 2, 4, 8], id: \.self) { rate in
                        Button("\(rate.formatted())×") { speed = rate }
                    }
                } label: { Text("\(speed.formatted())×").font(.headline) }
            }
            .font(.title3)
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
    }
}
