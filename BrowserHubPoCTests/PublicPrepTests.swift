import XCTest
@testable import BrowserHubPoC

/// 公開準備（履歴・デモ・検索・タブ互換）のテスト。
final class PublicPrepTests: XCTestCase {

    // MARK: - 閲覧履歴

    func testHistoryRecordAndDedupeUpdatesDateAndTitle() {
        let profileID = UUID()
        let url = URL(string: "https://example.com/page")!
        var entries = HistoryStore.applyingRecord(
            to: [],
            profileID: profileID,
            url: url,
            title: "最初のタイトル",
            now: Date(timeIntervalSince1970: 100),
            maxPerProfile: 500
        )
        XCTAssertEqual(entries.count, 1)

        entries = HistoryStore.applyingRecord(
            to: entries,
            profileID: profileID,
            url: url,
            title: "更新後のタイトル",
            now: Date(timeIntervalSince1970: 200),
            maxPerProfile: 500
        )
        // 同じURLの再訪問は重複させず、日時とタイトルを更新する
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].visitedAt, Date(timeIntervalSince1970: 200))
        XCTAssertEqual(entries[0].title, "更新後のタイトル")

        // タイトルが空の再訪問では既存タイトルを消さない
        entries = HistoryStore.applyingRecord(
            to: entries,
            profileID: profileID,
            url: url,
            title: nil,
            now: Date(timeIntervalSince1970: 300),
            maxPerProfile: 500
        )
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].title, "更新後のタイトル")
        XCTAssertEqual(entries[0].visitedAt, Date(timeIntervalSince1970: 300))
    }

    func testHistoryIsSeparatedByProfile() {
        let personal = UUID()
        let work = UUID()
        let url = URL(string: "https://example.com/")!
        var entries = HistoryStore.applyingRecord(
            to: [], profileID: personal, url: url, title: "個人",
            now: Date(timeIntervalSince1970: 100), maxPerProfile: 500
        )
        entries = HistoryStore.applyingRecord(
            to: entries, profileID: work, url: url, title: "仕事",
            now: Date(timeIntervalSince1970: 200), maxPerProfile: 500
        )
        // 同じURLでもプロファイルが違えば別件になる
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries.filter { $0.profileID == personal }.count, 1)
        XCTAssertEqual(entries.filter { $0.profileID == work }.count, 1)
    }

    func testHistoryCapDropsOldestPerProfile() {
        let profileID = UUID()
        let otherID = UUID()
        var entries: [HistoryEntry] = []
        for index in 0..<5 {
            entries = HistoryStore.applyingRecord(
                to: entries,
                profileID: profileID,
                url: URL(string: "https://example.com/\(index)")!,
                title: "ページ\(index)",
                now: Date(timeIntervalSince1970: TimeInterval(index)),
                maxPerProfile: 3
            )
        }
        // 上限3件：新しい3件だけ残る
        let kept = entries.filter { $0.profileID == profileID }
        XCTAssertEqual(kept.count, 3)
        XCTAssertEqual(Set(kept.map(\.urlString)), [
            "https://example.com/2",
            "https://example.com/3",
            "https://example.com/4"
        ])

        // 別プロファイルの履歴は上限処理の影響を受けない
        entries = HistoryStore.applyingRecord(
            to: entries,
            profileID: otherID,
            url: URL(string: "https://example.com/other")!,
            title: "別プロファイル",
            now: Date(timeIntervalSince1970: 10),
            maxPerProfile: 3
        )
        XCTAssertEqual(entries.filter { $0.profileID == otherID }.count, 1)
        XCTAssertEqual(entries.filter { $0.profileID == profileID }.count, 3)
    }

    func testHistoryDefaultCapIs500() {
        XCTAssertEqual(HistoryStore.maxPerProfile, 500)
    }

    func testHistoryIgnoresNonWebAndDemoURLs() {
        let profileID = UUID()
        let fileEntries = HistoryStore.applyingRecord(
            to: [], profileID: profileID,
            url: URL(string: "file:///tmp/a.html")!, title: "ファイル",
            now: Date(), maxPerProfile: 500
        )
        XCTAssertTrue(fileEntries.isEmpty)

        let demoEntries = HistoryStore.applyingRecord(
            to: [], profileID: profileID,
            url: DemoPage.baseURL, title: "分離デモ",
            now: Date(), maxPerProfile: 500
        )
        XCTAssertTrue(demoEntries.isEmpty)
    }

    func testHistorySearchMatchesTitleAndURL() {
        let profileID = UUID()
        let entries = [
            HistoryEntry(
                profileID: profileID,
                urlString: "https://www.notion.so/workspace",
                title: "Notion ワークスペース",
                visitedAt: Date(timeIntervalSince1970: 100)
            ),
            HistoryEntry(
                profileID: profileID,
                urlString: "https://github.com/",
                title: "GitHub",
                visitedAt: Date(timeIntervalSince1970: 200)
            )
        ]
        XCTAssertEqual(HistoryStore.filtered(entries, query: "notion").count, 1)
        XCTAssertEqual(HistoryStore.filtered(entries, query: "GITHUB").count, 1)
        XCTAssertEqual(HistoryStore.filtered(entries, query: "ワーク").count, 1)
        XCTAssertEqual(HistoryStore.filtered(entries, query: "").count, 2)
        XCTAssertTrue(HistoryStore.filtered(entries, query: "存在しない").isEmpty)
    }

    func testHistoryPersistenceRoundTrip() {
        let entry = HistoryEntry(
            profileID: UUID(),
            urlString: "https://example.com/",
            title: "Example",
            visitedAt: Date(timeIntervalSince1970: 1_000)
        )
        let decoded = HistoryStore.decode(HistoryStore.encode([entry]))
        XCTAssertEqual(decoded, [entry])
    }

    @MainActor
    func testHistoryStoreDeleteAndDeleteAll() {
        let suite = "browserHub.historyTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = HistoryStore(defaults: defaults)
        let personal = UUID()
        let work = UUID()
        store.record(profileID: personal, url: URL(string: "https://a.example.com/")!, title: "A")
        store.record(profileID: personal, url: URL(string: "https://b.example.com/")!, title: "B")
        store.record(profileID: work, url: URL(string: "https://c.example.com/")!, title: "C")
        XCTAssertEqual(store.entries(for: personal).count, 2)
        XCTAssertEqual(store.entries(for: work).count, 1)

        let first = store.entries(for: personal)[0]
        store.delete(first)
        XCTAssertEqual(store.entries(for: personal).count, 1)

        store.deleteAll(for: personal)
        XCTAssertTrue(store.entries(for: personal).isEmpty)
        XCTAssertEqual(store.entries(for: work).count, 1)

        // 保存され、読み直しても残る
        let reloaded = HistoryStore(defaults: defaults)
        XCTAssertEqual(reloaded.entries(for: work).count, 1)
    }

    // MARK: - 審査用デモ

    func testDemoPageContainsAccountsAndStorageOperations() {
        XCTAssertEqual(DemoPage.baseURLString, "https://example.invalid/demo")
        XCTAssertTrue(DemoPage.html.contains("demo-a"))
        XCTAssertTrue(DemoPage.html.contains("demo-b"))
        XCTAssertTrue(DemoPage.html.contains("localStorage.setItem"))
        XCTAssertTrue(DemoPage.html.contains("localStorage.getItem"))
        XCTAssertTrue(DemoPage.html.contains("document.cookie"))
    }

    // MARK: - ブックマーク検索

    func testBookmarkSearchMatchesTitleAndURL() {
        let bookmarks = [
            Bookmark(title: "GitHub", urlString: "https://github.com/", browser: .chrome, folder: ""),
            Bookmark(title: "ニュース", urlString: "https://news.example.com/", browser: .chrome, folder: "")
        ]
        XCTAssertEqual(BookmarkStore.filtered(bookmarks, query: "git").count, 1)
        XCTAssertEqual(BookmarkStore.filtered(bookmarks, query: "NEWS").count, 1)
        XCTAssertEqual(BookmarkStore.filtered(bookmarks, query: "ニュース").count, 1)
        XCTAssertEqual(BookmarkStore.filtered(bookmarks, query: "").count, 2)
        XCTAssertTrue(BookmarkStore.filtered(bookmarks, query: "なし").isEmpty)
    }

    // MARK: - タブの互換性（デスクトップ表示・デモHTML追加後も旧データが読める）

    func testLegacyTabJSONWithoutNewKeysDecodes() throws {
        // desktopMode / htmlContent が無い旧JSONも読め、既定はオフ・なしになる
        let profileID = UUID()
        let json = """
        [{"id":"\(UUID().uuidString)","profileID":"\(profileID.uuidString)","urlString":"https://example.com/","title":"Example","updatedAt":0}]
        """
        let decoded = TabStore.decodeTabs(Data(json.utf8))
        XCTAssertEqual(decoded.count, 1)
        XCTAssertFalse(decoded[0].isDesktopMode)
        XCTAssertNil(decoded[0].htmlContent)
    }

    func testTabDesktopModeAndHTMLRoundTrip() {
        var tab = BrowserTab(
            profileID: UUID(),
            urlString: DemoPage.baseURLString,
            title: "分離デモ"
        )
        tab.desktopMode = true
        tab.htmlContent = DemoPage.html
        let decoded = TabStore.decodeTabs(TabStore.encodeTabs([tab]))
        XCTAssertEqual(decoded, [tab])
        XCTAssertTrue(decoded[0].isDesktopMode)
        XCTAssertEqual(decoded[0].htmlContent, DemoPage.html)
    }
}
