import SwiftUI

struct PrivacySheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section(tr("荷物と積付データ", "Cargo and load plans")) {
                    Text(tr("Cargo Fit 3Dは、入力した荷物や輸送機器、積付状態、設定を端末内に保存します。これらを開発者に送信しません。広告や行動追跡、独自のアクセス解析は行いません。",
                            "Cargo Fit 3D stores cargo, transport details, load plans and settings on your device. It does not send this information to the developer or use advertising, tracking or custom analytics."))
                }
                Section(tr("カメラと紙の読み取り", "Camera and paper scanning")) {
                    Text(tr("カメラと、写真ライブラリから選んだ写真は、荷物の一覧を読み取るときだけ使います。読み取りは端末内で行い、写真はアプリに保存せず、外部にも送信しません。",
                            "The camera and the photos you choose are used only to read cargo lists. Reading happens on your device, and the photos are not saved in the app or sent anywhere."))
                }
                Section(tr("削除と共有", "Deletion and sharing")) {
                    Text(tr("保存済みの項目は各一覧から削除できます。アプリを削除すると端末内のアプリデータも削除されます。端末のバックアップに含まれるデータは、端末の設定に従って管理されます。",
                            "Delete saved items from their lists. Deleting the app removes its local data. Device settings govern any backup copies."))
                    Text(tr("PDFやExcelファイルは、選択した保存先や共有先に渡されます。書き出したファイルはアプリを削除しても残るため、保存先で管理してください。",
                            "PDF and Excel files go to the destinations you choose. Manage those copies separately. Deleting the app does not remove them."))
                }
                Section(tr("購入と復元", "Purchases and restoration")) {
                    Text(tr("購入と復元はAppleが処理します。Cargo Fit 3Dは端末上で購入情報を確認し、Pro機能を有効にします。開発者はカード番号を取得しません。",
                            "Apple processes payments and restores purchases. Cargo Fit 3D verifies purchase information on your device to unlock Pro. The developer does not receive your card number."))
                    Link(tr("Appleのプライバシーポリシー", "Apple Privacy Policy"),
                         destination: URL(string: "https://www.apple.com/legal/privacy/")!)
                }
                Section(tr("お問い合わせ", "Contact")) {
                    Text(tr("プライバシーについてのお問い合わせは、App Storeのこのアプリのページにある「アプリサポート」からお願いします。",
                            "For privacy questions, use App Support on this app's page in the App Store."))
                }
            }
            .themedList()
            .navigationTitle(tr("プライバシーポリシー", "Privacy Policy"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(tr("閉じる", "Close")) { dismiss() }
                }
            }
        }
    }
}
