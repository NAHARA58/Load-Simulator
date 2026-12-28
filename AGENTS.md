# Cargo Fit 3D（Load Simulator）引き継ぎメモ

2026年12月28日時点の内容。コードと食い違うときは、コードを正とすること。

## 1. 基本情報

| 項目 | 内容 |
|---|---|
| アプリ名 | Cargo Fit 3D（日本語・英語とも同じ） |
| 旧名 | 積付シミュレーター、Load Simulator、Cargo Fit、Cargo Fit Pro（画面には使わない） |
| 内容 | 荷物をトラック・コンテナ・パレットにどれだけ積めるかを、3Dで確認するiPhoneアプリ |
| 状態 | バージョン1.0をApp Storeで公開中（https://apps.apple.com/jp/app/id6845349275） |
| リポジトリ | https://github.com/NAHARA58/Load-Simulator （public、ブランチは `main`） |
| Bundle ID | `com.nahara.loadsim` |
| 課金 | 「Pro機能」（英語は Pro Features）。買い切り、製品IDは `com.nahara.loadsim.pro` |
| 対応 | iPhoneのみ（`TARGETED_DEVICE_FAMILY: 1`）、iOS 17.0以上、縦と横 |
| 言語 | 日本語・英語（アプリ内で切り替え可） |
| 技術 | SwiftUI ＋ SceneKit。外部ライブラリは libxlsxwriter（Excel出力）だけ |
| プロジェクト生成 | XcodeGen（`project.yml`）。`.xcodeproj` はリポジトリに入れていない |
| 公開した版 | ビルド67（コミット `0a6518f`） |

## 2. オーナーとの約束ごと（大事）

- **説明はすべて日本語で**（修正内容の報告も日本語）。
- **頼まれていない修正は、先に確認を取ってからやる。**
- **配信（`release.yml` の実行）は、オーナーが「配信して」と言ったときだけ。**
- **App Storeの審査への提出は、オーナーの了承を得てから。**
- 「OKするまで実装しないで」「イメージ見せて」と言われたら、見本だけ見せて待つ。
- `.p8` キーなどの秘密情報は、チャットやIssueに貼らないこと。

## 3. 開発環境

- オーナーは **Windowsのみで、Macを持っていない**。実機はiPhone 15。
- ビルドと配信は **すべてGitHub Actions**（`macos-15` ランナー、Xcode 26）で行う。
- 動作の確認は、オーナーがTestFlightで入れて実機で見る。

## 4. ビルドと配信（GitHub Actions）

1. 直したら `main` にpushする。
2. `build-check.yml` が自動で動く（署名なし）。通るまで確かめて、日本語で報告する。
3. 「配信して」と言われたら、`release.yml` を手動で実行する。
   - 例：`gh workflow run release.yml -R NAHARA58/Load-Simulator --ref main`
4. アップロードが終わると、内部テスターに自動で届く。

### 次に配信する前に

- **`project.yml` の `MARKETING_VERSION` を上げる。** 公開済みの「1.0」のままだと、新しいビルドを受け付けてもらえない。番号はオーナーに確認する。

### 注意点

- **macOSランナーが混んでいると、始まる前に止まる（ステップ0）ことがよくある。** コードの問題ではない。続けて再実行せず、時間を空けて `gh run rerun <id>` でやり直す。
- **GitHubの実行番号とTestFlightのビルド番号は一致しない**（実行72がビルド67だった）。番号はTestFlightの画面で確かめる。
- `release.yml` は署名なしでアーカイブし、書き出しのときにAppleのクラウド署名を使う。アーカイブで署名すると、毎回開発用証明書が作られて上限に達し、失敗するため。
- 必要なSecretsは登録済み：`ASC_KEY_ID`、`ASC_ISSUER_ID`、`ASC_KEY_P8`、`APPLE_TEAM_ID`
- 2027年4月からはiOS 27 SDKでのビルドが必要になる。それまでにXcodeの版を上げる。

## 5. ファイル構成（`LoadSim/`、Swift 約10,000行）

| 分類 | ファイル | 中身 |
|---|---|---|
| 画面 | `PlanView.swift` | アプリの入口（`LoadSimApp`）、ホーム、荷物一覧、輸送機器の提案 |
| 画面 | `LoadView.swift` | 3Dの確認画面。ツールバー、個数・重量・容積率、追加積込み、保存と出力のメニュー |
| 画面 | `Editors.swift` | 荷物と輸送機器の入力、数値入力、色選び、自分で登録した荷物と輸送機器 |
| 画面 | `LoadPlayback.swift` | 積付手順の再生 |
| 画面 | `ProStore.swift` | 課金の処理（StoreKit 2）と購入画面 |
| 画面 | `PrivacySheet.swift` | プライバシーの説明 |
| 3D | `SceneController.swift` | 表示、ドラッグ、カメラ、寸法変更のハンドル |
| 3D | `CargoModel.swift`、`BulkBag.swift` | 荷物とフレコンの形 |
| 3D | `ContactShadows.swift` | 荷物の境目の陰影 |
| 3D | `CargoDrop.swift` | ドラッグ先の判定、2台目以降の荷台 |
| 計算 | `Packer.swift` | 自動積込 |
| 計算 | `PackOptions.swift` | 積む順番の条件と設定画面 |
| 計算 | `PalletPattern.swift` | レンガ積みと風車積み |
| パレット | `PalletSet.swift` | パレットのセット登録 |
| パレット | `PalletUnpack.swift` | 登録したパレットを荷物1個ずつにバラす |
| パレット | `PalletContents.swift` | パレット1枚ごとの内訳 |
| 帳票 | `LoadPDF.swift`、`LoadExcel.swift` | PDFとExcelの出力 |
| 帳票 | `LoadMap.swift`、`PalletMap.swift` | 荷重分布図、パレット配置図 |
| 帳票 | `XlsxPreview.swift` | iPhoneのプレビューで模様の見本を出すための処理 |
| データ | `Models.swift` | データの型、`PlanStore`、言語の切り替え（`Lang`、`tr`） |
| データ | `Catalog.swift` | 輸送機器と荷物のプリセット |
| データ | `SavedPlans.swift` | 名前を付けた積付状態の保存 |
| 単位 | `DisplayUnits.swift` | メートル法とヤード・ポンド法の換算 |
| 見た目 | `Theme.swift`、`CargoIcon.swift`、`CargoPattern.swift`、`TransportThumbnail.swift` | 色、荷物のアイコン、模様、輸送機器の図 |

`docs/` はGitHub Pagesで公開しているサポートとプライバシーポリシーのページ（日英）。**pushすると公開中のページも変わる。**

### 書き方の決まり

- 画面の文字は `tr("日本語", "English")` で両方を並べて書く。`Localizable.strings` は使っていない。
- 計算と保存は常にmmとkg。換算は表示と帳票のときだけ行う。
- 英語は長くなりやすいので、文字を足したら英語とヤード・ポンド法でも切れないか確かめる。

### 保存データ

- `UserDefaults`：言語、単位、積み方と条件、自分で登録した荷物と輸送機器など
- `Documents/plan.json`：作業中の状態（自動保存）
- `Documents/plans.json`：名前を付けて保存した積付状態
- **公開後なので、使っている人の古いデータも読めるようにする。** 型に項目を足すときは `decodeIfPresent` を使う（例：`PackOptions.swift`）。

## 6. 決まっている仕様（オーナーの希望で決まったもの）

### 積み方

- **抜き取り禁止**：上に荷物が載っている荷物は取り出せない。
- 積み方は「奥から詰める」（`.wall`）と「平らにバランスよく」（`.flat`）の2つ。種類ごとにまとめる設定は、積み方の条件にある。
- 「平らにバランスよく」は、左右と前後の重さもそろえる。
- パレットは荷物の間に隙間を作らず、レンガ積みと風車積みを優先する。
- 積みきれない荷物は、追加の輸送機器に積んで横に並べる。空の輸送機器は使い回す。
- 「積みきれない輸送機器」の並びは、容積の小さい順のままにする。

### 3D画面

- 複数選択がオフなら、荷物をそのままドラッグできる。オンなら、タップで選んでから動かす。
- 外に出した荷物は床に置く（空中に浮かせない）。
- 輸送機器をタップすると、2台目以降も寸法と荷重分布図を出す。
- フレコンどうしの境目には陰影を付けない。

### 荷物と輸送機器

- 同じ名前で登録するときは、上書きする前に確認する。
- 規定値がある輸送機器の寸法を変えたら、「規定値に戻す」ボタンを出す。

### 帳票

- PDFとExcelに、荷重分布図とパレット配置図（番号と色）を載せる。
- 登録したパレットは、1枚ごとの荷物の内訳を出す。
- 全部の荷物が無地なら、Excelの模様の列をなくす。模様の見本はセルの大きさに合わせて伸び縮みさせる。
- iPhoneのプレビューはセル内の画像を表示せず、図の位置も少しずれる。Excelの図を変えたら、iPhoneでも確かめる。

### 名前と課金

- アプリ名は「Cargo Fit 3D」、課金は「Pro機能 / Pro Features」。
- 購入画面を開くホーム下部のボタンは「Cargo Fit 3D」。審査メモとサポートページも、この名前で案内している。
- Pro機能は、積付状態の保存と読み込み、PDFとExcelの出力、パレットの登録。自動積込と3Dの編集は無料。
- TestFlightで一度買うと、アプリを入れ直しても購入前の画面には戻らない（購入記録がApple IDに残るため）。
- 中国本土では配信しない。
