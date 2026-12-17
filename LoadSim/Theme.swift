import SwiftUI
import UIKit

/// アプリ全体の色（水色と白）
enum Theme {
    /// 水色（ボタン・選択中の色）
    static let accentUI = UIColor(red: 0.13, green: 0.62, blue: 0.90, alpha: 1)
    /// 画面の背景（ごく薄い水色）
    static let backgroundUI = UIColor(red: 0.944, green: 0.962, blue: 0.981, alpha: 1)
    /// 文字の濃い青（タイトルなど）
    static let inkUI = UIColor(red: 0.065, green: 0.16, blue: 0.26, alpha: 1)

    // 3D の配置ガイドは元の水色。白地の操作には濃い青を使う。
    static let accent = Color(red: 0.015, green: 0.385, blue: 0.705)
    static let muted = Color(red: 0.32, green: 0.395, blue: 0.48)
    static let background = Color(backgroundUI)
    static let ink = Color(inkUI)
    static let card = Color.white
    /// カードの縁取り
    static let line = Color(red: 0.82, green: 0.865, blue: 0.91)
    /// 選んでいない小さなボタンの背景
    static let chip = Color(red: 0.88, green: 0.943, blue: 1)

    /// ナビゲーションバーなどの見た目をそろえる（起動時に1回）
    static func applyAppearance() {
        let nav = UINavigationBarAppearance()
        nav.configureWithOpaqueBackground()
        nav.backgroundColor = backgroundUI
        nav.shadowColor = .clear
        nav.titleTextAttributes = [.foregroundColor: inkUI]
        nav.largeTitleTextAttributes = [.foregroundColor: inkUI]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        UINavigationBar.appearance().compactAppearance = nav
    }
}

extension View {
    func surfacePanel(radius: CGFloat = 14) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(Theme.card, in: shape)
            .overlay(shape.strokeBorder(Theme.line, lineWidth: 0.75).allowsHitTesting(false))
    }

    /// 一覧・入力画面の背景を薄い水色に（行は白）
    func themedList() -> some View {
        self.scrollContentBackground(.hidden)
            .background(Theme.background)
            .environment(\.defaultMinListRowHeight, 48)
            .listSectionSpacing(18)
            .tint(Theme.accent)
    }
}
