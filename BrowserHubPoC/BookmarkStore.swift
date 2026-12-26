import Foundation
import WidgetKit

/// PoC-B: ブックマーク保存。
/// 保存先は App Groups の UserDefaults（Share Extension / Widget と共有）。
/// 変更のたびにウィジェットのタイムライン更新を要求する。
@MainActor
final class BookmarkStore: ObservableObject {
    @Published var bookmarks: [Bookmark] = [] {
        didSet {
            guard !isLoading else { return }
            BrowserHubShared.saveBookmarks(bookmarks)
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    private var isLoading = false

    init() {
        reload()
    }

    /// 共有メニュー等で追加された分を取り込むため、前面復帰時に呼ぶ。
    func reload() {
        isLoading = true
        bookmarks = BrowserHubShared.loadBookmarks()
        isLoading = false
    }

    func add(title: String, urlString: String, browser: TargetBrowser, folder: String, profileID: UUID? = nil) {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURL.isEmpty else { return }
        let bookmark = Bookmark(
            title: trimmedTitle.isEmpty ? trimmedURL : trimmedTitle,
            urlString: trimmedURL,
            browser: browser,
            folder: folder.trimmingCharacters(in: .whitespacesAndNewlines),
            profileID: profileID
        )
        bookmarks.insert(bookmark, at: 0)
    }

    func setProfile(_ profileID: UUID, for bookmark: Bookmark) {
        guard let index = bookmarks.firstIndex(where: { $0.id == bookmark.id }) else { return }
        bookmarks[index].profileID = profileID
    }

    /// プロファイル削除時の後始末。そのプロファイルのブックマークをすべて消す。
    func deleteAll(for profileID: UUID) {
        bookmarks.removeAll(where: { $0.profileID == profileID })
    }

    func delete(_ bookmark: Bookmark) {
        bookmarks.removeAll(where: { $0.id == bookmark.id })
    }

    func delete(at offsets: IndexSet) {
        bookmarks.remove(atOffsets: offsets)
    }

    func move(from source: IndexSet, to destination: Int) {
        bookmarks.move(fromOffsets: source, toOffset: destination)
    }

    /// タイトルとURLで絞り込む（大文字小文字を区別しない）。空の検索語では全件を返す。
    nonisolated static func filtered(_ bookmarks: [Bookmark], query: String) -> [Bookmark] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return bookmarks }
        return bookmarks.filter { bookmark in
            bookmark.title.localizedCaseInsensitiveContains(trimmed)
                || bookmark.urlString.localizedCaseInsensitiveContains(trimmed)
        }
    }
}
