import SwiftUI
import StoreKit

/// 購入状態は端末の設定値に保存せず、StoreKit が検証した買い切りの権利から復元する。
@MainActor
final class ProStore: ObservableObject {
    static let productID = "com.nahara.loadsim.pro"

    @Published private(set) var unlocked = false
    @Published private(set) var checked = false
    @Published private(set) var product: Product?
    @Published private(set) var busy = false
    @Published private(set) var message: String?

    private var revision = 0
    private var listener: Task<Void, Never>?

    init() {
        listener = Task { [weak self] in
            for await result in StoreKit.Transaction.updates {
                guard let self, !Task.isCancelled else { break }
                await self.process(result)
            }
        }
    }

    deinit { listener?.cancel() }

    private static func grantsAccess(_ transaction: StoreKit.Transaction) -> Bool {
        transaction.productID == productID && transaction.productType == .nonConsumable &&
            transaction.revocationDate == nil && !transaction.isUpgraded
    }

    func refresh() async {
        revision += 1
        let current = revision
        var valid = false
        for await result in StoreKit.Transaction.currentEntitlements {
            if case let .verified(transaction) = result, Self.grantsAccess(transaction) {
                valid = true
                break
            }
        }
        guard current == revision, !Task.isCancelled else { return }
        unlocked = valid
        checked = true
    }

    private func process(_ result: VerificationResult<StoreKit.Transaction>) async {
        guard case let .verified(transaction) = result else {
            message = tr("購入を確認できませんでした。購入の復元をお試しください。",
                         "Couldn't verify the purchase. Try Restore Purchases.")
            return
        }
        guard transaction.productID == Self.productID, transaction.productType == .nonConsumable else { return }
        revision += 1
        unlocked = Self.grantsAccess(transaction)
        checked = true
        message = nil
        await transaction.finish()
    }

    func loadPrice() async {
        guard !busy, !unlocked else { return }
        busy = true
        defer { busy = false }
        product = nil
        message = nil
        do {
            let products = try await Product.products(for: [Self.productID])
            product = products.first { $0.id == Self.productID && $0.type == .nonConsumable }
        } catch { }
        if product == nil {
            message = tr("App Storeから価格を取得できませんでした。通信環境とストアの設定をご確認ください。",
                         "Price unavailable. Check your connection and App Store settings.")
        }
    }

    func buy() async {
        guard checked, !unlocked, !busy, let product else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            switch try await product.purchase() {
            case .success(let result): await process(result)
            case .pending:
                message = tr("購入は承認待ちです。承認後に自動で使えるようになります。",
                             "Purchase pending. Features will unlock automatically after approval.")
            case .userCancelled: break
            @unknown default: await refresh()
            }
        } catch StoreKitError.userCancelled {
            return
        } catch {
            message = tr("購入できませんでした。時間をおいてもう一度お試しください。",
                         "Purchase failed. Please try again later.")
        }
    }

    func restore() async {
        guard !busy else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            try await AppStore.sync()
            await refresh()
            if !unlocked {
                message = tr("このApple Accountに購入履歴が見つかりませんでした。",
                             "No purchase was found for this Apple Account.")
            }
        } catch StoreKitError.userCancelled {
            return
        } catch {
            message = tr("購入を復元できませんでした。時間をおいてもう一度お試しください。",
                         "Couldn't restore purchases. Please try again later.")
        }
    }
}

struct ProSheet: View {
    @EnvironmentObject private var pro: ProStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Image(systemName: pro.unlocked ? "checkmark.seal.fill" : "shippingbox.fill")
                        .font(.system(size: 44)).foregroundStyle(Theme.accent)
                    Text(pro.unlocked ? tr("購入済み", "Unlocked") :
                         tr("積付図を保存して、現場で共有", "Save and share your load plans"))
                        .font(.title2.bold())
                    VStack(alignment: .leading, spacing: 18) {
                        Label(tr("積付状態の保存と読み込み", "Save and reopen load plans"), systemImage: "tray.and.arrow.down")
                        Label(tr("PDF・Excelの共有と書き出し", "Share and export PDF and Excel files"), systemImage: "doc.richtext")
                        Label(tr("積載済みパレットを荷物やセットとして登録", "Save loaded pallets as cargo or sets"), systemImage: "shippingbox")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding().surfacePanel()
                    Text(tr("1回の購入ですべて使えます。月額料金はかかりません。",
                            "One purchase unlocks all three features. No subscription."))
                        .font(.subheadline)
                    if pro.unlocked {
                        Button(tr("完了", "Done")) { dismiss() }
                            .buttonStyle(.borderedProminent)
                    } else {
                        purchaseOptions
                    }
                }
                .foregroundStyle(Theme.ink)
                .padding(22)
            }
            .background(Theme.background)
            .navigationTitle(tr("Pro機能", "Pro Features"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("閉じる", "Close")) { dismiss() }
                }
            }
            .task { await pro.loadPrice() }
        }
    }

    @ViewBuilder private var purchaseOptions: some View {
        if let message = pro.message {
            Text(message).font(.footnote).foregroundStyle(.secondary)
        }
        if !pro.checked || pro.busy {
            ProgressView().frame(maxWidth: .infinity)
        } else if let product = pro.product {
            Button { Task { await pro.buy() } } label: {
                Text(tr("\(product.displayPrice)で購入", "Buy for \(product.displayPrice)"))
                    .font(.headline).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
        } else {
            Button(tr("価格を再読み込み", "Reload price")) { Task { await pro.loadPrice() } }
                .buttonStyle(.bordered)
        }
        Button(tr("購入を復元", "Restore Purchases")) { Task { await pro.restore() } }
            .foregroundStyle(Theme.accent)
            .frame(maxWidth: .infinity, minHeight: 44)
            .disabled(pro.busy)
    }
}
