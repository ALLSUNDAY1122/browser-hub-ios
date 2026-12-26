#if !PUBLIC_BUILD
import XCTest
@testable import BrowserHubPoC

/// 広告ブロック（内部版試行）のルール生成テスト。
final class AdBlockTests: XCTestCase {

    private func parsedRules(exceptionHosts: [String]) throws -> [[String: Any]] {
        let json = AdBlockStore.rulesJSON(exceptionHosts: exceptionHosts)
        let data = try XCTUnwrap(json.data(using: .utf8))
        return try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [[String: Any]]
        )
    }

    func testRulesJSONIsValidAndCoversBlockedDomains() throws {
        let rules = try parsedRules(exceptionHosts: [])
        // ブロック対象ドメイン分 + コスメティック1件
        XCTAssertEqual(rules.count, AdBlockStore.blockedDomains.count + 1)
        let lastAction = try XCTUnwrap(rules.last?["action"] as? [String: Any])
        XCTAssertEqual(lastAction["type"] as? String, "css-display-none")
    }

    func testBlockedDomainsExcludeAuthAndFirstPartySites() {
        let excluded = [
            "google.com", "accounts.google.com", "youtube.com",
            "x.com", "twitter.com", "chatgpt.com", "claude.ai",
            "github.com", "notion.so", "yahoo.co.jp"
        ]
        for domain in excluded {
            XCTAssertFalse(
                AdBlockStore.blockedDomains.contains(domain),
                "\(domain) はブロック対象に入れてはいけない"
            )
        }
    }

    func testExceptionHostsAddIgnorePreviousRulesLast() throws {
        let rules = try parsedRules(exceptionHosts: ["News.Example.co.jp"])
        let last = try XCTUnwrap(rules.last)
        let action = try XCTUnwrap(last["action"] as? [String: Any])
        XCTAssertEqual(action["type"] as? String, "ignore-previous-rules")
        let trigger = try XCTUnwrap(last["trigger"] as? [String: Any])
        XCTAssertEqual(trigger["if-domain"] as? [String], ["*news.example.co.jp"])
    }

    func testIdentifierChangesWithExceptionHosts() {
        let base = AdBlockStore.identifier(exceptionHosts: [])
        let withException = AdBlockStore.identifier(exceptionHosts: ["example.com"])
        XCTAssertNotEqual(base, withException)
        // 並び順や大文字小文字では変わらない
        XCTAssertEqual(
            AdBlockStore.identifier(exceptionHosts: ["b.example.com", "a.example.com"]),
            AdBlockStore.identifier(exceptionHosts: ["A.EXAMPLE.COM", "b.example.com"])
        )
    }

    func testNormalizedHost() {
        XCTAssertEqual(AdBlockStore.normalizedHost("News.Example.CO.JP."), "news.example.co.jp")
        XCTAssertNil(AdBlockStore.normalizedHost(""))
        XCTAssertNil(AdBlockStore.normalizedHost("localhost"))
        XCTAssertNil(AdBlockStore.normalizedHost("example.com/path"))
    }
}
#endif
