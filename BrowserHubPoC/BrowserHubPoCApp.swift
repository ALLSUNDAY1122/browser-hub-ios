import SwiftUI

@main
struct BrowserHubPoCApp: App {
    @StateObject private var store = BookmarkStore()
    @StateObject private var profileStore = ProfileStore()
    @StateObject private var tabStore = TabStore()
    @StateObject private var agentSyncStore = AgentSyncStore()

    var body: some Scene {
        WindowGroup {
            ContentView(
                store: store,
                profileStore: profileStore,
                tabStore: tabStore,
                agentSyncStore: agentSyncStore
            )
                .onOpenURL { url in
                    handleDeepLink(url)
                }
        }
    }

    /// ウィジェットのタップ（browserhub://open?id=...）を受けて、
    /// 対象ブックマークをそのプロファイルのタブで開く（v2）。
    /// 他アプリからのHTTP/HTTPSリンクは、最後に使ったプロファイルで
    /// 直接開く（デフォルトブラウザ要件：指定先へ直接遷移）。
    private func handleDeepLink(_ url: URL) {
        if let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            let profileID = profileStore.profile(for: tabStore.selectedProfileID)?.id
                ?? profileStore.profiles.first?.id
            guard let profileID else { return }
            tabStore.openOrActivate(
                profileID: profileID,
                urlString: url.absoluteString
            )
            return
        }
        store.reload()
        guard let id = BrowserHubShared.bookmarkID(fromDeepLink: url),
              let bookmark = store.bookmarks.first(where: { $0.id == id }) else {
            return
        }
        let profileID = bookmark.profileID ?? profileStore.profiles.first?.id
        guard let profileID else { return }
        tabStore.openOrActivate(
            profileID: profileID,
            urlString: bookmark.urlString,
            title: bookmark.title
        )
    }
}
