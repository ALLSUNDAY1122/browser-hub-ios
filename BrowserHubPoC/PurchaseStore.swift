import Foundation

/// プロファイル数の課金ゲート判定（純粋関数。テスト対象）。
/// 公開版（PUBLIC_BUILD）は無料2プロファイルまでで、買い切り購入で無制限になる。
/// 内部版は常時無制限。既存プロファイルが上限を超えていても使用は止めず、
/// 新規作成だけを止める。
enum ProfileLimitGate {
    static let freeProfileLimit = 2

    static func canAddProfile(currentCount: Int, isUnlocked: Bool, isPublicBuild: Bool) -> Bool {
        guard isPublicBuild else { return true }
        if isUnlocked { return true }
        return currentCount < freeProfileLimit
    }

    /// 現在のビルドが公開版か。判定の分岐はここに集約する。
    static var isPublicBuild: Bool {
        #if PUBLIC_BUILD
        return true
        #else
        return false
        #endif
    }
}

#if PUBLIC_BUILD
import StoreKit
import SwiftUI

/// 買い切り（非消費型IAP）の購入状態管理。公開版のみに含まれる。
/// 製品：プロファイル数制限の解除（¥980、一度の購入で無制限）。
@MainActor
final class PurchaseStore: ObservableObject {
    static let productID = "jp.allsunday1122.browserhub.profiles.unlock"

    @Published private(set) var isUnlocked = false
    @Published private(set) var product: Product?
    @Published private(set) var isPurchasing = false
    @Published var purchaseError: String?

    // Transaction.updates の監視。self は弱参照で掴むため保持循環はない。
    private var updatesTask: Task<Void, Never>?

    /// 価格表示。製品情報が取れるまでは確定価格の¥980を表示する。
    var displayPrice: String {
        product?.displayPrice ?? "¥980"
    }

    init() {
        updatesTask = Task { [weak self] in
            for await update in Transaction.updates {
                guard let self else { return }
                if case .verified(let transaction) = update {
                    await transaction.finish()
                }
                await self.refreshEntitlements()
            }
        }
        Task { [weak self] in
            await self?.loadProduct()
            await self?.refreshEntitlements()
        }
    }

    func loadProduct() async {
        do {
            let products = try await Product.products(for: [Self.productID])
            product = products.first
        } catch {
            purchaseError = "価格情報を取得できませんでした。通信状態を確認してください。"
        }
    }

    /// 現在の権利（購入済みかどうか）をStoreKitから読み直す。
    func refreshEntitlements() async {
        var unlocked = false
        for await result in Transaction.currentEntitlements {
            if case .verified(let transaction) = result,
               transaction.productID == Self.productID,
               transaction.revocationDate == nil {
                unlocked = true
            }
        }
        isUnlocked = unlocked
    }

    func purchase() async {
        guard !isPurchasing else { return }
        if product == nil {
            await loadProduct()
        }
        guard let product else {
            purchaseError = "価格情報を取得できませんでした。通信状態を確認してください。"
            return
        }
        isPurchasing = true
        purchaseError = nil
        defer { isPurchasing = false }
        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                if case .verified(let transaction) = verification {
                    await transaction.finish()
                }
                await refreshEntitlements()
            case .userCancelled:
                break
            case .pending:
                purchaseError = "購入の承認待ちです。承認されると自動で反映されます。"
            @unknown default:
                break
            }
        } catch {
            purchaseError = "購入を完了できませんでした。もう一度お試しください。"
        }
    }

    /// 購入の復元（機種変更・再インストール時）。
    func restore() async {
        purchaseError = nil
        do {
            try await AppStore.sync()
        } catch {
            purchaseError = "購入の復元を完了できませんでした。もう一度お試しください。"
        }
        await refreshEntitlements()
        if !isUnlocked, purchaseError == nil {
            purchaseError = "復元できる購入が見つかりませんでした。"
        }
    }
}

/// プロファイル上限に達したときの購入案内シート。
struct PaywallView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var purchaseStore: PurchaseStore

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("プロファイルを無制限に", systemImage: "person.2.badge.plus")
                            .font(.headline)
                        Text("無料版ではプロファイルは\(ProfileLimitGate.freeProfileLimit)件までです。一度の購入でプロファイル数が無制限になります（月額ではありません）。")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Text("購入済みのプロファイルとログイン状態はそのまま使えます。購入しなくても、既存のプロファイルは引き続き利用できます。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                }
                Section {
                    if purchaseStore.isUnlocked {
                        Label("購入済み：プロファイル数は無制限です", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Button {
                            Task { await purchaseStore.purchase() }
                        } label: {
                            HStack {
                                Text("買い切りで解除する")
                                Spacer()
                                if purchaseStore.isPurchasing {
                                    ProgressView()
                                } else {
                                    Text(purchaseStore.displayPrice)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .disabled(purchaseStore.isPurchasing)
                        Button("購入を復元") {
                            Task { await purchaseStore.restore() }
                        }
                        .disabled(purchaseStore.isPurchasing)
                    }
                    if let purchaseError = purchaseStore.purchaseError {
                        Text(purchaseError)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("プロファイルの上限")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
            .onChange(of: purchaseStore.isUnlocked) { _, unlocked in
                if unlocked { dismiss() }
            }
        }
    }
}
#endif
