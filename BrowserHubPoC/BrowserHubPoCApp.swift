import SwiftUI

@main
struct BrowserHubPoCApp: App {
    @StateObject private var store = BookmarkStore()
    @StateObject private var profileStore = ProfileStore()
    @StateObject private var tabStore = TabStore()

    var body: some Scene {
        WindowGroup {
            ContentView(store: store, profileStore: profileStore, tabStore: tabStore)
                .onOpenURL { url in
                    handleDeepLink(url)
                }
        }
    }

    /// ウィジェットのタップ（browserhub://open?id=...）を受けて、
    /// 対象ブックマークをそのプロファイルのタブで開く（v2）。
    private func handleDeepLink(_ url: URL) {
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
