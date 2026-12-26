import Security
import SwiftUI

@main
struct BrowserHubPoCApp: App {
    @StateObject private var store = BookmarkStore()
    @StateObject private var profileStore = ProfileStore()
    @StateObject private var tabStore = TabStore()
    #if PUBLIC_BUILD
    @StateObject private var purchaseStore = PurchaseStore()
    #endif
    @Environment(\.scenePhase) private var scenePhase
    #if !PUBLIC_BUILD
    @State private var pendingShareOpen: PendingShareOpen?
    #endif

    init() {
        LegacyFeatureCleanup.run()
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                #if !PUBLIC_BUILD
                ContentView(
                    store: store,
                    profileStore: profileStore,
                    tabStore: tabStore,
                    historyStore: tabStore.historyStore
                )
                #else
                ContentView(
                    store: store,
                    profileStore: profileStore,
                    tabStore: tabStore,
                    historyStore: tabStore.historyStore,
                    purchaseStore: purchaseStore
                )
                #endif
                // Appスイッチャーや画面切り替え時にログイン済みページが見えないよう覆う
                if scenePhase != .active {
                    coverView
                }
            }
            .onOpenURL { url in
                handleDeepLink(url)
            }
            #if !PUBLIC_BUILD
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { presentPendingShareOpenIfNeeded() }
            }
            .sheet(item: $pendingShareOpen) { pending in
                ShareOpenProfilePicker(
                    urlString: pending.urlString,
                    profiles: profileStore.profiles,
                    onSelect: { profile in
                        BrowserHubShared.clearPendingShareOpen()
                        pendingShareOpen = nil
                        if let tab = tabStore.openOrActivate(
                            profileID: profile.id,
                            urlString: pending.urlString
                        ) {
                            tabStore.noteDeepLinkLanding(profileID: profile.id, tabID: tab.id)
                        }
                    },
                    onCancel: {
                        BrowserHubShared.clearPendingShareOpen()
                        pendingShareOpen = nil
                    }
                )
            }
            #endif
        }
    }

    private var coverView: some View {
        ZStack {
            Color(.systemBackground)
            VStack(spacing: 12) {
                Image(systemName: "safari")
                    .font(.system(size: 44))
                    .foregroundStyle(.secondary)
                Text("マルチアカウント")
                    .font(.headline)
                    .foregroundStyle(.secondary)
            }
        }
        .ignoresSafeArea()
    }

    /// ウィジェットのタップ（browserhub://open?id=...）を受けて、
    /// 対象ブックマークをそのプロファイルのタブで開く（v2）。
    /// 他アプリからのHTTP/HTTPSリンクは、最後に使ったプロファイルで
    /// 直接開く（デフォルトブラウザ要件：指定先へ直接遷移）。
    #if !PUBLIC_BUILD
    /// 共有シートから渡されたURLがあれば、プロファイル選択画面を出す。
    private func presentPendingShareOpenIfNeeded() {
        guard pendingShareOpen == nil,
              let pending = BrowserHubShared.loadPendingShareOpen() else { return }
        pendingShareOpen = pending
    }
    #endif

    private func handleDeepLink(_ url: URL) {
        #if !PUBLIC_BUILD
        if BrowserHubShared.isShareOpenDeepLink(url) {
            presentPendingShareOpenIfNeeded()
            return
        }
        #endif
        if let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            let profileID = profileStore.profile(for: tabStore.selectedProfileID)?.id
                ?? profileStore.profiles.first?.id
            guard let profileID else { return }
            if let tab = tabStore.openOrActivate(
                profileID: profileID,
                urlString: url.absoluteString
            ) {
                // 着地画面に「どのプロファイルで開いたか」を大きく表示する
                tabStore.noteDeepLinkLanding(profileID: profileID, tabID: tab.id)
            }
            return
        }
        store.reload()
        guard let id = BrowserHubShared.bookmarkID(fromDeepLink: url),
              let bookmark = store.bookmarks.first(where: { $0.id == id }) else {
            return
        }
        // 紐付け先プロファイルが削除済みの場合は先頭プロファイルで開く
        // （存在しないプロファイルのタブを作ると画面が開けなくなるため）
        let profileID = profileStore.profile(for: bookmark.profileID)?.id
            ?? profileStore.profiles.first?.id
        guard let profileID else { return }
        tabStore.openOrActivate(
            profileID: profileID,
            urlString: bookmark.urlString,
            title: bookmark.title
        )
    }
}

/// 2026-12-22に削除した機能（状況画面・外部送信・共通メモ・画面画像の保存）の
/// 旧データを、起動時に端末から消す。機能自体はもう存在しない。
enum LegacyFeatureCleanup {
    static func run() {
        let defaults = UserDefaults.standard
        for key in [
            "browserHub.agentSync.enabled",
            "browserHub.agentSync.owner",
            "browserHub.agentSync.repo",
            "browserHub.agentSync.path",
            "browserHub.agentSync.allowlist",
            "browserHub.agentSync.tokenExpiresAt",
            "browserHub.agentSync.syncProfileIDs",
            "browserHub.agentSync.seq",
            "browserHub.agentSync.lastAppActiveAt",
            "browserHub.snapshotPersistence.v1"
        ] {
            defaults.removeObject(forKey: key)
        }
        BrowserHubShared.defaults.removeObject(forKey: "browserHub.sharedBoard.v1")
        if let directory = FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: BrowserHubShared.appGroupID)?
            .appendingPathComponent("tab-snapshots", isDirectory: true) {
            try? FileManager.default.removeItem(at: directory)
        }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "jp.allsunday1122.browserhubpoc.agentsync",
            kSecAttrAccount as String: "github-token"
        ]
        _ = SecItemDelete(query as CFDictionary)
    }
}


#if !PUBLIC_BUILD
extension PendingShareOpen: Identifiable {
    var id: String { urlString }
}

/// 共有シートから受け取ったURLを、どのプロファイルで開くか選ぶ画面（内部版のみ）。
/// 色＋名前で取り違えを防ぐ。選ぶまでURLは開かない。
struct ShareOpenProfilePicker: View {
    let urlString: String
    let profiles: [BrowserProfile]
    let onSelect: (BrowserProfile) -> Void
    let onCancel: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(urlString)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                } header: {
                    Text("共有URLを開くプロファイル")
                }
                Section {
                    ForEach(profiles) { profile in
                        Button {
                            onSelect(profile)
                        } label: {
                            HStack(spacing: 12) {
                                Circle()
                                    .fill(profile.color)
                                    .frame(width: 18, height: 18)
                                Text(profile.name)
                                    .foregroundStyle(.primary)
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("プロファイルを選んで開く")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { onCancel() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
#endif
