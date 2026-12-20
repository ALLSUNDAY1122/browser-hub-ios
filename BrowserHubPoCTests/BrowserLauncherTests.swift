import XCTest
@testable import BrowserHubPoC

final class BrowserLauncherTests: XCTestCase {

    func testChromeHTTPS() {
        let input = URL(string: "https://www.google.com/search?q=hub&hl=ja")!
        let result = BrowserLauncher.launchURL(for: .chrome, input: input)
        XCTAssertEqual(result?.absoluteString, "googlechromes://www.google.com/search?q=hub&hl=ja")
    }

    func testChromeHTTP() {
        let input = URL(string: "http://example.com/path")!
        let result = BrowserLauncher.launchURL(for: .chrome, input: input)
        XCTAssertEqual(result?.absoluteString, "googlechrome://example.com/path")
    }

    func testBraveEncodesFullURL() {
        let input = URL(string: "https://www.google.com/search?q=hub&hl=ja")!
        let result = BrowserLauncher.launchURL(for: .brave, input: input)
        XCTAssertEqual(result?.scheme, "brave")
        XCTAssertEqual(result?.host, "open-url")
        let query = URLComponents(url: result!, resolvingAgainstBaseURL: false)?.queryItems
        XCTAssertEqual(query?.first(where: { $0.name == "url" })?.value, input.absoluteString)
    }

    func testFirefoxEncodesFullURL() {
        let input = URL(string: "https://github.com/")!
        let result = BrowserLauncher.launchURL(for: .firefox, input: input)
        XCTAssertEqual(result?.scheme, "firefox")
        XCTAssertEqual(result?.host, "open-url")
    }

    func testEdgeHTTPS() {
        let input = URL(string: "https://www.notion.so/")!
        let result = BrowserLauncher.launchURL(for: .edge, input: input)
        XCTAssertEqual(result?.absoluteString, "microsoft-edge-https://www.notion.so/")
    }

    func testDefaultBrowserKeepsURL() {
        let input = URL(string: "https://chatgpt.com/")!
        let result = BrowserLauncher.launchURL(for: .defaultBrowser, input: input)
        XCTAssertEqual(result, input)
    }

    func testJapaneseURLIsNormalized() {
        let url = BrowserLauncher.normalizedURL(from: "https://ja.wikipedia.org/wiki/ブックマーク")
        XCTAssertNotNil(url)
        XCTAssertTrue(url!.absoluteString.contains("%"))
        let chrome = BrowserLauncher.launchURL(for: .chrome, input: url!)
        XCTAssertEqual(chrome?.scheme, "googlechromes")
    }

    func testNonWebSchemeIsRejected() {
        let input = URL(string: "mailto:test@example.com")!
        XCTAssertNil(BrowserLauncher.launchURL(for: .chrome, input: input))
    }

    func testWidgetDeepLinkRoundTrip() {
        let bookmark = Bookmark(title: "GitHub", urlString: "https://github.com/", browser: .chrome, folder: "")
        let link = BrowserHubShared.deepLink(for: bookmark)
        XCTAssertEqual(link?.scheme, "browserhub")
        XCTAssertEqual(BrowserHubShared.bookmarkID(fromDeepLink: link!), bookmark.id)
    }

    func testForeignDeepLinkIsRejected() {
        let url = URL(string: "browserhub://other?id=123")!
        XCTAssertNil(BrowserHubShared.bookmarkID(fromDeepLink: url))
    }

    // MARK: - v2 プロファイル分離

    func testProfileDataStoreIdentifiersAreDistinct() {
        let profiles = BrowserProfile.defaults
        let identifiers = Set(profiles.map(\.dataStoreIdentifier))
        XCTAssertEqual(identifiers.count, profiles.count)
        XCTAssertEqual(profiles.count, 2)
        XCTAssertEqual(profiles.map(\.name), ["個人", "仕事"])
    }

    func testProfileRoundTrip() throws {
        let profile = BrowserProfile(name: "アカウント2", colorName: "purple")
        let data = try JSONEncoder().encode([profile])
        let decoded = try JSONDecoder().decode([BrowserProfile].self, from: data)
        XCTAssertEqual(decoded, [profile])
        XCTAssertEqual(decoded.first?.dataStoreIdentifier, profile.id)
    }

    func testTabPersistenceRoundTrip() {
        let profileID = UUID()
        let tabs = [
            BrowserTab(profileID: profileID, urlString: "https://chatgpt.com/", title: "ChatGPT"),
            BrowserTab(profileID: profileID, urlString: "https://x.com/", title: "X")
        ]
        let decoded = TabStore.decodeTabs(TabStore.encodeTabs(tabs))
        XCTAssertEqual(decoded, tabs)
    }

    func testLegacyBookmarkWithoutProfileIDDecodes() throws {
        // v1で保存されたJSON（profileIDキーなし）も読めること
        let json = """
        [{"id":"\(UUID().uuidString)","title":"GitHub","urlString":"https://github.com/","browser":"Chrome","folder":"","createdAt":0}]
        """
        let decoded = try JSONDecoder().decode([Bookmark].self, from: Data(json.utf8))
        XCTAssertEqual(decoded.count, 1)
        XCTAssertNil(decoded.first?.profileID)
    }

    // MARK: - 全プロファイルの状況サマリー

    func testActivitySummaryRelativeTime() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(ActivitySummary.relativeTimeText(from: now.addingTimeInterval(-30), to: now), "たった今")
        XCTAssertEqual(ActivitySummary.relativeTimeText(from: now.addingTimeInterval(-300), to: now), "5分前")
        XCTAssertEqual(ActivitySummary.relativeTimeText(from: now.addingTimeInterval(-7200), to: now), "2時間前")
        XCTAssertEqual(ActivitySummary.relativeTimeText(from: now.addingTimeInterval(-172800), to: now), "2日前")
    }

    func testActivitySummaryTextCoversAllProfiles() {
        let personal = BrowserProfile(name: "個人", colorName: "blue")
        let work = BrowserProfile(name: "仕事", colorName: "green")
        let now = Date(timeIntervalSince1970: 1_000_000)
        let active = BrowserTab(
            profileID: personal.id,
            urlString: "https://chatgpt.com/",
            title: "ChatGPT",
            updatedAt: now.addingTimeInterval(-120)
        )
        let other = BrowserTab(
            profileID: work.id,
            urlString: "https://www.notion.so/",
            title: "Notion",
            updatedAt: now.addingTimeInterval(-3600)
        )
        let text = ActivitySummary.text(
            profiles: [personal, work],
            tabs: [active, other],
            activeTabID: active.id,
            now: now
        )
        XCTAssertTrue(text.contains("■ 個人（タブ1件）"))
        XCTAssertTrue(text.contains("■ 仕事（タブ1件）"))
        XCTAssertTrue(text.contains("【表示中】ChatGPT — chatgpt.com（2分前）"))
        XCTAssertTrue(text.contains("Notion — www.notion.so（1時間前）"))
    }

    func testActivitySummaryEmptyProfile() {
        let profile = BrowserProfile(name: "個人", colorName: "blue")
        let text = ActivitySummary.text(profiles: [profile], tabs: [], activeTabID: nil)
        XCTAssertTrue(text.contains("■ 個人（タブ0件）"))
        XCTAssertTrue(text.contains("タブがありません"))
    }

    // MARK: - エージェント連携の送信内容
    // 公開ビルド（PUBLIC_BUILD）では連携コード自体が無いため、対象外にする。

    #if !PUBLIC_BUILD
    func testAgentSyncPayloadStripsQueryAndFragment() {
        let hostPath = AgentSyncPayload.sanitizedHostAndPath(
            from: "https://example.com/inbox?token=secret123#section"
        )
        XCTAssertEqual(hostPath.host, "example.com")
        XCTAssertEqual(hostPath.path, "/inbox")
    }

    func testAgentSyncPayloadTruncatesTitle() {
        let longTitle = String(repeating: "あ", count: 120)
        XCTAssertEqual(AgentSyncPayload.sanitizedTitle(longTitle).count, 80)
    }

    func testAgentSyncPayloadCoversProfilesAndActiveFlag() {
        let personal = BrowserProfile(name: "個人", colorName: "blue")
        let work = BrowserProfile(name: "仕事", colorName: "green")
        let now = Date(timeIntervalSince1970: 1_000_000)
        let active = BrowserTab(
            profileID: work.id,
            urlString: "https://chatgpt.com/c/abc?x=1",
            title: "相談中",
            updatedAt: now
        )
        // 送信を有効にしたプロファイルだけが出る。許可ホストなしではホスト名のみ。
        let payload = AgentSyncPayload.make(
            profiles: [personal, work],
            tabs: [active],
            selectedProfileID: work.id,
            activeTabID: active.id,
            syncEnabledProfileIDs: [work.id],
            allowlistedHosts: [],
            seq: 7,
            appBuild: "6",
            tokenExpiresAt: "2027-03-19",
            lastAppActiveAt: now,
            now: now
        )
        XCTAssertEqual(payload.schemaVersion, 2)
        XCTAssertEqual(payload.seq, 7)
        XCTAssertEqual(payload.appBuild, "6")
        XCTAssertEqual(payload.profiles.count, 1)
        XCTAssertEqual(payload.profiles[0].name, "仕事")
        XCTAssertEqual(payload.profiles[0].tabs.count, 1)
        XCTAssertTrue(payload.profiles[0].isSelected)
        XCTAssertTrue(payload.profiles[0].tabs[0].isActive)
        XCTAssertEqual(payload.profiles[0].tabs[0].host, "chatgpt.com")
        XCTAssertEqual(payload.profiles[0].tabs[0].title, "")
        XCTAssertEqual(payload.profiles[0].tabs[0].path, "")

        // 許可ホストに登録するとタイトルとパスも出る
        let allowed = AgentSyncPayload.make(
            profiles: [personal, work],
            tabs: [active],
            selectedProfileID: work.id,
            activeTabID: active.id,
            syncEnabledProfileIDs: [personal.id, work.id],
            allowlistedHosts: ["chatgpt.com"],
            seq: 8,
            appBuild: "6",
            tokenExpiresAt: "",
            lastAppActiveAt: now,
            now: now
        )
        XCTAssertEqual(allowed.profiles.count, 2)
        XCTAssertEqual(allowed.profiles[1].tabs[0].title, "相談中")
        XCTAssertEqual(allowed.profiles[1].tabs[0].path, "/c/abc")
    }

    func testAllowlistParsingAndMatching() {
        let allowlist = AgentSyncPayload.parseAllowlist("chatgpt.com, Claude.ai\nnotion.so")
        XCTAssertEqual(allowlist, ["chatgpt.com", "claude.ai", "notion.so"])
        XCTAssertTrue(AgentSyncPayload.isAllowlisted(host: "chatgpt.com", allowlist: allowlist))
        XCTAssertTrue(AgentSyncPayload.isAllowlisted(host: "www.notion.so", allowlist: allowlist))
        XCTAssertFalse(AgentSyncPayload.isAllowlisted(host: "example.com", allowlist: allowlist))
        XCTAssertFalse(AgentSyncPayload.isAllowlisted(host: "fakechatgpt.com", allowlist: allowlist))
    }

    func testSecretScanBlocksSecretLikeText() {
        XCTAssertTrue(SecretScan.containsSecret("連絡先は test@example.com です"))
        XCTAssertTrue(SecretScan.containsSecret("token: ghp_1234567890abcdefghij"))
        XCTAssertTrue(SecretScan.containsSecret("https://example.com/?token=abc123"))
        XCTAssertTrue(SecretScan.containsSecret("カード 4111 1111 1111 1111"))
        XCTAssertFalse(SecretScan.containsSecret("相談の続きを確認して"))
        XCTAssertFalse(SecretScan.containsSecret("ChatGPT"))
        XCTAssertEqual(SecretScan.redacted("test@example.com"), "")
        XCTAssertEqual(SecretScan.redacted("普通のメモ"), "普通のメモ")
    }

    func testPrivateRepoParsing() throws {
        let privateData = try JSONSerialization.data(withJSONObject: ["private": true])
        XCTAssertEqual(AgentSyncStore.isPrivateRepo(from: privateData), true)
        let publicData = try JSONSerialization.data(withJSONObject: ["private": false])
        XCTAssertEqual(AgentSyncStore.isPrivateRepo(from: publicData), false)
        XCTAssertNil(AgentSyncStore.isPrivateRepo(from: Data("not json".utf8)))
    }
    #endif

    // MARK: - 共有ボードと競合しない同期

    func testBoardTextIsSanitizedAndTruncated() {
        XCTAssertEqual(BoardEntry.sanitizedText("  メモ  "), "メモ")
        let long = String(repeating: "あ", count: 600)
        XCTAssertEqual(BoardEntry.sanitizedText(long).count, 500)
    }

    func testBoardMergeDedupesByIDAndSortsNewestFirst() {
        let older = BoardEntry(
            text: "古い",
            authorName: "個人",
            createdAt: Date(timeIntervalSince1970: 100)
        )
        let newer = BoardEntry(
            text: "新しい",
            authorName: "仕事",
            createdAt: Date(timeIntervalSince1970: 200)
        )
        let merged = BoardEntry.merged(existing: [older], incoming: [newer, older])
        XCTAssertEqual(merged.count, 2)
        XCTAssertEqual(merged[0].id, newer.id)
        XCTAssertEqual(merged[1].id, older.id)
    }

    func testBoardPersistenceRoundTrip() {
        let entry = BoardEntry(
            kind: .instruction,
            text: "このタブを確認して",
            authorName: "rakumail",
            createdAt: Date(timeIntervalSince1970: 1_000),
            source: "rakumail"
        )
        let decoded = BoardStore.decode(BoardStore.encode([entry]))
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded[0].id, entry.id)
        XCTAssertEqual(decoded[0].kind, .instruction)
        XCTAssertEqual(decoded[0].source, "rakumail")
    }

    #if !PUBLIC_BUILD
    func testBoardPathDerivation() {
        XCTAssertEqual(
            AgentSyncStore.boardPath(fromActivityPath: "browser-hub/activity.json"),
            "browser-hub/board.json"
        )
        XCTAssertEqual(AgentSyncStore.boardPath(fromActivityPath: "activity.json"), "board.json")
    }

    func testSyncRetryOnlyForShaConflicts() {
        XCTAssertTrue(AgentSyncStore.shouldRetry(statusCode: 409, attempt: 0))
        XCTAssertTrue(AgentSyncStore.shouldRetry(statusCode: 422, attempt: 1))
        XCTAssertFalse(AgentSyncStore.shouldRetry(statusCode: 409, attempt: 2))
        XCTAssertFalse(AgentSyncStore.shouldRetry(statusCode: 403, attempt: 0))
        XCTAssertFalse(AgentSyncStore.shouldRetry(statusCode: 500, attempt: 0))
    }

    func testBoardSyncPayloadResolvesProfileNames() {
        let work = BrowserProfile(name: "仕事", colorName: "green")
        let entry = BoardEntry(
            kind: .status,
            text: "作業中\n詳細は本文",
            authorName: "個人",
            targetProfileID: work.id,
            createdAt: Date(timeIntervalSince1970: 1_000)
        )
        let payload = BoardSyncPayload.make(entries: [entry], profiles: [work])
        XCTAssertEqual(payload.entries.count, 1)
        XCTAssertEqual(payload.entries[0].targetProfileName, "仕事")
        XCTAssertEqual(payload.entries[0].kind, "状況")
        // 既定はメタデータのみ：件名は出るが本文は出ない
        XCTAssertEqual(payload.entries[0].subject, "作業中")
        XCTAssertEqual(payload.entries[0].text, "")
        XCTAssertFalse(payload.entries[0].bodyShared)
        XCTAssertEqual(payload.entries[0].writerKind, "app")
    }

    func testBoardSyncPayloadSharesBodyOnlyWhenMarked() {
        let shared = BoardEntry(
            kind: .note,
            text: "共有してよいメモ",
            authorName: "個人",
            createdAt: Date(timeIntervalSince1970: 1_000),
            isExternallyShared: true
        )
        let secret = BoardEntry(
            kind: .note,
            text: "連絡先 test@example.com",
            authorName: "個人",
            createdAt: Date(timeIntervalSince1970: 2_000),
            isExternallyShared: true
        )
        let payload = BoardSyncPayload.make(entries: [shared, secret], profiles: [])
        XCTAssertEqual(payload.entries.count, 2)
        XCTAssertEqual(payload.entries[0].text, "共有してよいメモ")
        XCTAssertTrue(payload.entries[0].bodyShared)
        // 秘密情報らしい本文と件名は落とされる
        XCTAssertEqual(payload.entries[1].text, "")
        XCTAssertEqual(payload.entries[1].subject, "")
        XCTAssertFalse(payload.entries[1].bodyShared)
        XCTAssertGreaterThanOrEqual(payload.blockedCount, 1)
    }

    func testBoardSyncPayloadExcludesSyncDisabledProfiles() {
        let personal = BrowserProfile(name: "個人", colorName: "blue")
        let work = BrowserProfile(name: "仕事", colorName: "green")
        // 送信オフ（仕事）が書いた項目は出ない
        let byDisabled = BoardEntry(
            kind: .status,
            text: "仕事の状況",
            authorProfileID: work.id,
            authorName: "仕事",
            createdAt: Date(timeIntervalSince1970: 1_000)
        )
        // 送信オフ（仕事）宛ての項目も出ない
        let toDisabled = BoardEntry(
            kind: .instruction,
            text: "仕事への指示",
            authorProfileID: personal.id,
            authorName: "個人",
            targetProfileID: work.id,
            createdAt: Date(timeIntervalSince1970: 2_000)
        )
        // 送信オン（個人）が全体宛てに書いた項目は出る
        let visible = BoardEntry(
            kind: .note,
            text: "全体へのメモ",
            authorProfileID: personal.id,
            authorName: "個人",
            createdAt: Date(timeIntervalSince1970: 3_000)
        )
        let payload = BoardSyncPayload.make(
            entries: [byDisabled, toDisabled, visible],
            profiles: [personal, work],
            syncEnabledProfileIDs: [personal.id]
        )
        XCTAssertEqual(payload.entries.count, 1)
        XCTAssertEqual(payload.entries[0].subject, "全体へのメモ")
        XCTAssertEqual(payload.entries[0].targetProfileName, "全体")
    }

    func testBoardSubjectExtraction() {
        XCTAssertEqual(BoardSyncPayload.subjectText(from: "1行目\n2行目"), "1行目")
        XCTAssertEqual(BoardSyncPayload.subjectText(from: "  空白あり  "), "空白あり")
        let long = String(repeating: "あ", count: 80)
        XCTAssertEqual(BoardSyncPayload.subjectText(from: long).count, 60)
    }
    #endif

    func testBoardEntryLegacyJSONDecodesWithoutExternalShareFlag() throws {
        // isExternallyShared が無い旧JSONも読め、既定は false になる
        let json = """
        [{"id":"\(UUID().uuidString)","kind":"メモ","text":"旧メモ","authorName":"個人","createdAt":"1970-01-01T00:16:40Z","isDone":false,"source":"app"}]
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode([BoardEntry].self, from: Data(json.utf8))
        XCTAssertEqual(decoded.count, 1)
        XCTAssertFalse(decoded[0].isExternallyShared)
    }
}
