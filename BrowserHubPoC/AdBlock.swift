#if !PUBLIC_BUILD
import Foundation
import WebKit

/// 広告ブロック（内部版試行）のルール定義。
///
/// 方針（2026-12-26 rakumail承認、APP-20261226-08）:
/// - 保守的な2層のみ。既知の広告・トラッキングドメインの遮断と、
///   限定したCSSセレクタの非表示。Brave並みの網羅は目指さない。
/// - 認証・ログイン系ドメインは対象にしない。ファーストパーティは止めない
///   （遮断は third-party 読み込みのみ。例外サイトでは ignore-previous-rules）。
/// - 外部リストの取得はしない。ルールはアプリ内蔵のJSONをコンパイルする。
/// - 公開版（PUBLIC_BUILD）ではこのファイル自体が空になり、UIも機能もない。
enum AdBlockRules {

    /// ルールの版。ドメインやセレクタを変えたら上げる。
    /// コンパイル済みリストの識別子に含めるため、古いリストと混ざらない。
    static let version = 1

    /// 遮断する既知の広告・トラッキングドメイン。
    /// 認証・ログイン・決済・動画配信・SNS本体のドメインは入れない。
    static let blockedDomains: [String] = [
        // Google広告系（本体・認証系は含めない）
        "doubleclick.net",
        "googlesyndication.com",
        "googleadservices.com",
        "googletagservices.com",
        // 主要アドネットワーク・SSP/DSP
        "amazon-adsystem.com",
        "criteo.com",
        "criteo.net",
        "taboola.com",
        "outbrain.com",
        "adnxs.com",
        "rubiconproject.com",
        "pubmatic.com",
        "openx.net",
        "smartadserver.com",
        "adsrvr.org",
        "adform.net",
        "bidswitch.net",
        "casalemedia.com",
        "33across.com",
        "sharethrough.com",
        "teads.tv",
        "moatads.com",
        // 計測系
        "scorecardresearch.com",
        "quantserve.com",
        // 国内アドネットワーク
        "i-mobile.co.jp",
        "adlantis.jp",
        "microad.jp",
        "fluct.jp",
        "adm.shinobi.jp",
    ]

    /// 非表示にする要素のセレクタ（限定）。汎用すぎる指定はサイトを壊すため避ける。
    static let cssDisplayNoneSelector = [
        "ins.adsbygoogle",
        "iframe[src*='doubleclick']",
        "iframe[src*='googlesyndication']",
        "[id^='google_ads_']",
        ".ad-banner",
        ".ad-container",
        ".ad-slot",
    ].joined(separator: ", ")

    /// 例外ホストを正規化する（小文字化・重複除去・整列）。
    static func normalizedExceptionHosts(_ hosts: [String]) -> [String] {
        Array(Set(hosts.map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty })).sorted()
    }

    /// コンパイル済みリストの識別子。版と例外リストのハッシュを含む。
    /// 例外が変われば識別子も変わるため、古いリストを取り違えない。
    static func identifier(exceptionHosts: [String]) -> String {
        let joined = normalizedExceptionHosts(exceptionHosts).joined(separator: ",")
        // FNV-1a（Swift標準のHasherは実行ごとに変わるため使わない）
        var hash: UInt64 = 14695981039346656037
        for byte in joined.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return "browserhub.adblock.v\(version).\(String(hash, radix: 16))"
    }

    /// WKContentRuleList 用のルールJSONを組み立てる。
    /// 例外ホストがある場合は最後に ignore-previous-rules を置き、
    /// そのサイト（ファーストパーティ）では前のルールをすべて無効化する。
    static func ruleJSON(exceptionHosts: [String]) -> String {
        let alternation = blockedDomains
            .map { $0.replacingOccurrences(of: ".", with: "\\.") }
            .joined(separator: "|")
        var rules: [[String: Any]] = [
            [
                "trigger": [
                    "url-filter": "^https?://([^/@]+\\.)?(\(alternation))([:/?#]|$)",
                    "load-type": ["third-party"],
                    "resource-type": ["script", "image", "style-sheet", "raw", "media", "document", "ping"],
                ],
                "action": ["type": "block"],
            ],
            [
                "trigger": ["url-filter": ".*"],
                "action": ["type": "css-display-none", "selector": cssDisplayNoneSelector],
            ],
        ]
        let exceptions = normalizedExceptionHosts(exceptionHosts)
        if !exceptions.isEmpty {
            rules.append([
                "trigger": [
                    "url-filter": ".*",
                    "if-domain": exceptions.map { "*\($0)" },
                ],
                "action": ["type": "ignore-previous-rules"],
            ])
        }
        guard let data = try? JSONSerialization.data(withJSONObject: rules, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return json
    }
}

/// ルールJSONをコンパイルして保持する。識別子が一致する間は再利用する。
@MainActor
final class AdBlockRuleCompiler {
    static let shared = AdBlockRuleCompiler()

    private(set) var compiledList: WKContentRuleList?
    private(set) var compiledIdentifier: String?

    private init() {}

    @discardableResult
    func compile(identifier: String, json: String) async throws -> WKContentRuleList {
        if let compiledList, compiledIdentifier == identifier {
            return compiledList
        }
        guard let list = try await WKContentRuleListStore.default()
            .compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json) else {
            throw NSError(domain: "AdBlock", code: 1, userInfo: [NSLocalizedDescriptionKey: "content rule list compilation returned nil"])
        }
        compiledList = list
        compiledIdentifier = identifier
        return list
    }
}
#endif
