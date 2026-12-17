# 積付シミュレーター（Load Simulator）引き継ぎメモ

## 1. 基本情報

| 項目 | 内容 |
|---|---|
| リポジトリ | https://github.com/NAHARA58/Load-Simulator（public、ブランチ `main` のみ） |
| アプリ名（表示名） | 積付シミュレーター（英語：Load Simulator） |
| Bundle ID | `com.nahara.loadsim` |
| 対応 | iPhone のみ（`TARGETED_DEVICE_FAMILY: 1`）、iOS 17.0 以上、縦向き＋横向き |
| 言語 | 日本語・英語（アプリ内で切り替え可。iPhone の言語に自動で合わせるのが既定） |
| 技術 | SwiftUI ＋ SceneKit（3D表示）。外部ライブラリなし |
| プロジェクト生成 | XcodeGen（`project.yml`）。`.xcodeproj` はリポジトリに入れていない |
| バージョン | `MARKETING_VERSION: 0.1`。ビルド番号は配信時に GitHub Actions の実行番号を自動で入れる |
| 最後の TestFlight 配信 | ビルド 22（コミット `55d9e00`、2026-12-16） |
| 未配信の変更 | なし（`7b38105` パレットの隙間なしまで配信済み） |

## 2. 開発環境（オーナー側）

- オーナーは **Windows のみで Mac を持っていない**。実機は iPhone 15。
- ビルドと配信は **すべて GitHub Actions（macos-15 ランナー、Xcode 26）** で行う。
  - ローカルでの Xcode ビルドはできない前提で進めること。
- 動作の確認は、オーナーが TestFlight で入れて実機で見る。

## 3. ビルドと配信（GitHub Actions）

### `.github/workflows/build-check.yml`
- push のたびに自動で動く。署名なしでビルドが通るかだけを確認する。
- 流れ：Xcode 26 を選ぶ → `brew install xcodegen` → `xcodegen generate` → `xcodebuild build`（署名なし）
- コンパイルエラーは Actions の注釈（annotations）に出るので、ログを開かなくても確認できる。

### `.github/workflows/release.yml`
- **手動実行**（`workflow_dispatch`）で、App Store Connect（TestFlight）へアップロードする。
  - 実行コマンドの例：`gh workflow run release.yml -R NAHARA58/Load-Simulator --ref main`
- 署名なしでアーカイブし、書き出しのときに Apple のクラウド署名を使う（`-allowProvisioningUpdates` ＋ App Store Connect API キー）。
  - アーカイブのときに署名すると、毎回開発用証明書が作られて上限に達し失敗するため、この形にしている。
- ビルド番号は `CURRENT_PROJECT_VERSION=${{ github.run_number }}`。
- 必要な Secrets（すでに登録済み）
  - `ASC_KEY_ID`
  - `ASC_ISSUER_ID`
  - `ASC_KEY_P8`（.p8 の中身）
  - `APPLE_TEAM_ID`
- TestFlight の内部テストは自動配信がオンになっている。アップロード後、テスターに自動で届く。

### 注意点
- **macOS ランナーが混んでいると、始まる前に止まる（cancelled、ステップ 0）ことがよくある。** その場合は `gh run rerun <id>` でやり直せば通る。
- .p8 キーなどの秘密情報は、チャットや Issue に貼らないこと。

## 4. オーナーとの約束ごと（大事）

- **説明はすべて日本語で**（修正内容の報告も日本語）。
- **頼まれていない修正は、先に確認を取ってからやる。**
- **配信（release.yml の実行）は、オーナーが「配信して」と言ったときだけ。** 修正したら push して build-check が通るところまで確かめて報告する。
- 「OK するまで実装しないで」と言われたら待つ。見た目の変更は、先にイメージを見せると話が早い。

## 5. ファイル構成（`LoadSim/`、Swift 約 5,000 行）

| ファイル | 中身 |
|---|---|
| `PlanView.swift` | アプリの入口（`LoadSimApp`）、初期画面（`HomeView`：「輸送機器から選ぶ」「荷物から選ぶ」「保存した状態を開く」）、荷物一覧（`CargoListView`）、積み方の提案（`ProposalView`）、輸送機器の詳細シート |
| `LoadView.swift` | 3D の確認画面。上のツールバー（保存・輸送機器の切り替え・元に戻す・やり直し・カメラ）、個数／重量／容積率、追加積込みのバー、複数選択、荷物として登録、回転ボタン、全部出す・未積載・自動積込 |
| `SceneController.swift` | SceneKit の 3D 表示と操作。荷物のドラッグ（置き場所の影：水色＝置ける、赤＝置けない）、スロットへの吸着、輸送機器のサイズ変更ハンドル、追加積込み分の表示、格闘ゲーム風の白いマス目の背景 |
| `Packer.swift` | 自動積込みの計算。エクストリームポイント法、`SpatialGrid`（重なり判定を速くする）、置けない点を覚えておく工夫、`PackMode`（`.wall` 壁から積む／`.flat` 平らに積む）、種類ごとにまとめる、重心のバランス |
| `PackOptions.swift` | 積み方の条件（重量順・容積順・数量順の昇順／降順、種類ごとに積む）と、その設定画面 |
| `PalletPattern.swift` | パレットに 1 種類の段ボールを積むときのハイ組（レンガ積み・風車積み。多く積める方を使い、同数なら風車積み。段ごとに向きを反転） |
| `Models.swift` | データ（`ContainerSpec`・`CargoType`・`CargoPart`・`Placed`・`LoadUnit`）、`PlanStore`（状態の保存・読み込み）、言語切り替え（`Lang`、`tr(日本語, 英語)`） |
| `Catalog.swift` | 輸送機器のプリセット（コンテナ・トラック・パレットなどの寸法） |
| `Editors.swift` | 輸送機器・荷物の入力画面。数値入力（`NumberField`、長押しで加速する `FastStepper`）、色選び（`HuePalette`）、自分で作った荷物（`SavedCargo`）、自分で作った輸送機器（`SavedTransport`） |
| `SavedPlans.swift` | 積付状態の保存・一覧・開く・削除（`Documents/plans.json`） |
| `Theme.swift` | 色（水色と白） |
| `Assets.xcassets` | アプリアイコン、初期画面のアイコン（トラック・コンテナ・パレット・荷物など） |

### 文字の出し方
- 画面の文字は `tr("日本語", "English")` で両方を並べて書く。
- `Localizable.strings` は使っていない（`InfoPlist.strings` だけある）。

### 保存先
- `UserDefaults`
  - 言語：`lang`
  - 複数選択：`multiSelect`
  - 積み方：`packMode`
  - 積み方の条件
  - 自分で作った荷物・輸送機器
  - 今の状態（`PlanStore`）
- `Documents/plans.json`：名前を付けて保存した積付状態

## 6. いまの主な仕様（オーナーの希望で決まったもの）

### 積み方
- **抜き取り禁止**：上に荷物が載っている荷物は取り出せない。物流的にあり得ない動きはさせない。
- **平に積む**：高さをそろえるのが最優先。その中で、種類ごとにまとめる。
- **種類ごとに積む**：同じ種類がひと塊になり、面で接する置き方を優先する。隙間も埋める。
- **パレット**：荷物どうしの間に隙間を作らない。全部置いてから、荷物全体をパレットの真ん中に寄せる。
- **追加積込み**：積みきれない荷物を、同じ輸送機器か別の輸送機器に入れる。確認画面で横に並べて表示する。
- 積み方の条件を変えたら、確認画面に戻ったときに積み直す。

### 3D 画面の操作
- 複数選択がオフのときは、荷物をタップせずにそのままドラッグして動かせる。
- 複数選択がオンのときは、タップで選んでから動かす。
- 外に出した荷物は、床に落とす（空中に浮かせない）。元の場所に戻すこともできる。

### 荷物・輸送機器
- 自分で作った荷物と輸送機器を登録できる。荷物は荷物選択画面の「その他」に入る。輸送機器は削除もできる。
- 同じ名前があるときは、上書きする前に確認する。
- パレットに積んだ状態を名前を付けて「荷物」として登録できる。中の荷物の形も保存する。
- 規定値がある輸送機器のサイズを変えたら、「規定値に戻す」ボタンを出す。

### 見た目
- アプリ全体の色は水色と白。

## 7. Codex に最初に渡す指示の例

> リポジトリ NAHARA58/Load-Simulator の iOS アプリ「積付シミュレーター」の開発を引き継いでください。
> オーナーは Windows のみで Mac がないため、ビルドと配信は GitHub Actions（build-check.yml／release.yml）だけで行います。
> 修正したら main に push し、build-check が通ることを確認してから、日本語で報告してください。
> release.yml（TestFlight 配信）は、私が「配信して」と言ったときだけ実行してください。頼んでいない修正は、先に確認してください。
> 詳しくはリポジトリ直下の AGENTS.md を読んでください。
