import SwiftUI
import UIKit

/// アプリ全体の色（水色と白）
enum Theme {
    /// 水色（ボタン・選択中の色）
    static let accentUI = UIColor(red: 0.13, green: 0.62, blue: 0.90, alpha: 1)
    /// 画面の背景（ごく薄い水色）
    static let backgroundUI = UIColor(red: 0.91, green: 0.96, blue: 1.0, alpha: 1)
    /// 文字の濃い青（タイトルなど）
    static let inkUI = UIColor(red: 0.05, green: 0.27, blue: 0.45, alpha: 1)

    static let accent = Color(accentUI)
    static let background = Color(backgroundUI)
    static let ink = Color(inkUI)
    static let card = Color.white
    /// カードの縁取り
    static let line = Color(red: 0.70, green: 0.86, blue: 0.97)
    /// 選んでいない小さなボタンの背景
    static let chip = Color(red: 0.84, green: 0.93, blue: 0.99)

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
    /// 一覧・入力画面の背景を薄い水色に（行は白）
    func themedList() -> some View {
        self.scrollContentBackground(.hidden).background(Theme.background)
    }
}
