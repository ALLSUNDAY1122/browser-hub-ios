import XCTest
@testable import BrowserHubPoC

#if !PUBLIC_BUILD
/// 広告ブロック（内部版試行）のルール定義テスト。
/// 実機での効き具合ではなく、JSONの妥当性と安全側の制約を固定する。
final class AdBlockTests: XCTestCase {

    private func parsedRules(exceptionHosts: [String] = []) throws -> [[String: Any]] {
        let json = AdBlockRules.ruleJSON(exceptionHosts: exceptionHosts)
        let object = try JSONSerialization.jsonObject(with: Data(json.utf8))
        return try XCTUnwrap(object as? [[String: Any]])
    }

    func testRuleJSONIsValidAndHasTwoLayers() throws {
        let rules = try parsedRules()
        XCTAssertEqual(rules.count, 2)
        let types = rules.compactMap { ($0["action"] as? [String: Any])?["type"] as? String }
        XCTAssertEqual(types, ["block", "css-display-none"])
    }

    func testBlockRuleIsThirdPartyOnly() throws {
        let rules = try parsedRules()
        let trigger = try XCTUnwrap(rules.first?["trigger"] as? [String: Any])
        XCTAssertEqual(trigger["load-type"] as? [String], ["third-party"])
        let filter = try XCTUnwrap(trigger["url-filter"] as? String)
        XCTAssertTrue(filter.contains("doubleclick\\.net"))
        XCTAssertTrue(filter.contains("googlesyndication\\.com"))
    }

    func testNoAuthOrFirstPartyDomainsBlocked() {
        let forbidden = [
            "accounts.google.com", "google.com", "appleid.apple.com", "apple.com",
            "chatgpt.com", "openai.com", "claude.ai", "anthropic.com",
            "x.com", "twitter.com", "youtube.com", "yahoo.co.jp",
            "github.com", "notion.so",
        ]
        for domain in forbidden {
            XCTAssertFalse(
                AdBlockRules.blockedDomains.contains(domain),
                "認証・本体ドメインを遮断対象にしない: \(domain)"
            )
        }
        let json = AdBlockRules.ruleJSON(exceptionHosts: [])
        for domain in ["accounts.google.com", "appleid.apple.com", "chatgpt.com", "claude.ai"] {
            XCTAssertFalse(json.contains(domain), "ルールJSONに含めない: \(domain)")
        }
    }

    func testExceptionHostsAppendIgnorePreviousRules() throws {
        let rules = try parsedRules(exceptionHosts: ["News.Example.com", "example.org"])
        XCTAssertEqual(rules.count, 3)
        let last = try XCTUnwrap(rules.last)
        XCTAssertEqual((last["action"] as? [String: Any])?["type"] as? String, "ignore-previous-rules")
        let trigger = try XCTUnwrap(last["trigger"] as? [String: Any])
        XCTAssertEqual(trigger["if-domain"] as? [String], ["*example.org", "*news.example.com"])
    }

    func testIdentifierIsVersionedAndDependsOnExceptions() {
        let base = AdBlockRules.identifier(exceptionHosts: [])
        XCTAssertTrue(base.hasPrefix("browserhub.adblock.v\(AdBlockRules.version)."))
        // 順序・大文字小文字が違っても同じ例外リストなら同じ識別子
        XCTAssertEqual(
            AdBlockRules.identifier(exceptionHosts: ["b.example.com", "A.example.com"]),
            AdBlockRules.identifier(exceptionHosts: ["a.example.com", "b.example.com"])
        )
        // 例外が変われば識別子も変わる
        XCTAssertNotEqual(base, AdBlockRules.identifier(exceptionHosts: ["example.com"]))
    }
}
#endif
