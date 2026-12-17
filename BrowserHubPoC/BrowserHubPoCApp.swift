import SwiftUI

@main
struct BrowserHubPoCApp: App {
    @StateObject private var store = BookmarkStore()

    var body: some Scene {
        WindowGroup {
            ContentView(store: store)
                .onOpenURL { url in
                    handleDeepLink(url)
                }
        }
    }

    /// PoC-D: ウィジェットのタップ（browserhub://open?id=...）を受けて、
    /// 対象ブックマークを指定ブラウザで開く。
    /// ウィジェットは他アプリのスキームを直接開けないため本体経由になる。
    /// 本体画面が一瞬見えるかどうかも検証項目に含める。
    private func handleDeepLink(_ url: URL) {
        store.reload()
        guard let id = BrowserHubShared.bookmarkID(fromDeepLink: url),
              let bookmark = store.bookmarks.first(where: { $0.id == id }),
              let target = bookmark.url else {
            return
        }
        BrowserLauncher.open(target, in: bookmark.browser) { _ in }
    }
}
