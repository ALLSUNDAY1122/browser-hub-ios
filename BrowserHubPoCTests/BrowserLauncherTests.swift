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

    // MARK: - 相対時刻の表示

    func testRelativeTimeText() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertEqual(RelativeTime.text(from: now.addingTimeInterval(-30), to: now), "たった今")
        XCTAssertEqual(RelativeTime.text(from: now.addingTimeInterval(-300), to: now), "5分前")
        XCTAssertEqual(RelativeTime.text(from: now.addingTimeInterval(-7200), to: now), "2時間前")
        XCTAssertEqual(RelativeTime.text(from: now.addingTimeInterval(-172800), to: now), "2日前")
    }
}
