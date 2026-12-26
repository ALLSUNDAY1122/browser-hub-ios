#if !PUBLIC_BUILD
import Foundation
import WebKit

/// 広告ブロック（内部版試行）。
///
/// - 既定はOFF。利用者が設定でONにした場合だけ効く。
/// - ルールはアプリ同梱の自前リストのみ。外部リストは自動取得しない。
/// - ログイン・認証系ドメインはブロック対象に入れない。
/// - 壊れるサイトは例外ホストとして登録でき、そのサイトだけ
///   ignore-previous-rules でブロックを止められる。
/// - 公開版（PUBLIC_BUILD）にはこのファイル自体が含まれない。
@MainActor
final class AdBlockStore: ObservableObject {
    /// ルールリストの版数。ルールを変更したら上げる。
    static let ruleVersion = 1

    private static let enabledKey = "browserHub.adBlock.enabled.v1"
    private static let exceptionHostsKey = "browserHub.adBlock.exceptionHosts.v1"

    /// 広告ブロックが有効か。既定はOFF。
    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
        }
    }

    /// ブロックを止める例外ホスト（小文字・ソート済み）。
    @Published private(set) var exceptionHosts: [String] {
        didSet {
            UserDefaults.standard.set(exceptionHosts, forKey: Self.exceptionHostsKey)
        }
    }

    /// コンパイル済みルールリスト。準備が終わるまでは nil。
    private(set) var compiledRuleList: WKContentRuleList?

    /// ルールリストの準備が終わったときに呼ばれる。
    /// TabStoreがキャッシュ済みWebViewへ反映するために使う。
    var onRuleListReady: (() -> Void)?

    /// 現在コンパイル中（または完了済み）の識別子。
    private var currentIdentifier: String?

    init() {
        isEnabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        let saved = UserDefaults.standard.stringArray(forKey: Self.exceptionHostsKey) ?? []
        exceptionHosts = Self.normalizedHosts(saved)
    }

    // MARK: - 例外ホスト

    func isException(host: String) -> Bool {
        guard let normalized = Self.normalizedHost(host) else { return false }
        return exceptionHosts.contains(normalized)
    }

    /// 例外ホストを追加・解除する。変更があったら true。
    @discardableResult
    func setException(host: String, enabled: Bool) -> Bool {
        guard let normalized = Self.normalizedHost(host) else { return false }
        if enabled {
            guard !exceptionHosts.contains(normalized) else { return false }
            exceptionHosts = Self.normalizedHosts(exceptionHosts + [normalized])
        } else {
            guard exceptionHosts.contains(normalized) else { return false }
            exceptionHosts = exceptionHosts.filter { $0 != normalized }
        }
        // 例外が変わったらルールリストを作り直す。
        compiledRuleList = nil
        currentIdentifier = nil
        return true
    }

    // MARK: - ルールリストの準備と適用

    /// 有効な場合にルールリストをコンパイルする。
    /// 完了したら onRuleListReady を呼ぶ。失敗してもアプリは止めない
    /// （ブロックが効かないだけで、表示は従来どおりになる）。
    func prepareRuleList() {
        guard isEnabled else { return }
        let identifier = Self.identifier(exceptionHosts: exceptionHosts)
        if compiledRuleList != nil, currentIdentifier == identifier {
            onRuleListReady?()
            return
        }
        currentIdentifier = identifier
        let json = Self.rulesJSON(exceptionHosts: exceptionHosts)
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: identifier,
            encodedContentRuleList: json
        ) { [weak self] ruleList, _ in
            Task { @MainActor in
                guard let self, self.currentIdentifier == identifier else { return }
                self.compiledRuleList = ruleList
                if ruleList != nil {
                    self.onRuleListReady?()
                }
            }
        }
    }

    /// WebViewのユーザーコンテンツへ現在の状態を反映する。
    func apply(to userContentController: WKUserContentController) {
        userContentController.removeAllContentRuleLists()
        guard isEnabled, let compiledRuleList else { return }
        userContentController.add(compiledRuleList)
    }

    // MARK: - ルール生成（テスト可能な純粋関数）

    /// ブロック対象の広告・トラッキングドメイン。
    /// 認証系ドメイン（accounts.google.com、chatgpt.com、claude.ai、
    /// x.com、youtube.com等）は入れない。
    static let blockedDomains: [String] = [
        "doubleclick.net",
        "googlesyndication.com",
        "googleadservices.com",
        "adservice.google.com",
        "amazon-adsystem.com",
        "criteo.com",
        "criteo.net",
        "taboola.com",
        "outbrain.com",
        "scorecardresearch.com",
        "quantserve.com",
        "moatads.com",
        "adsrvr.org",
        "rubiconproject.com",
        "pubmatic.com",
        "openx.net",
        "smartadserver.com",
        "adform.net",
        "yieldmo.com",
        "sharethrough.com",
        "triplelift.com",
        "casalemedia.com",
        "media.net",
        "i-mobile.co.jp",
        "fluct.jp",
        "microad.jp",
        "popin.cc",
        "logly.co.jp",
        "zucks.co.jp",
        "nend.net",
        "ad-stir.com",
        "yads.c.yimg.jp"
    ]

    /// 要素非表示（コスメティック）の限定セレクタ。
    /// 汎用セレクタの大量投入はせず、広告枠と分かるものだけにする。
    static let cosmeticSelectors: [String] = [
        "ins.adsbygoogle",
        "iframe[id^='google_ads']",
        "div[id^='div-gpt-ad']",
        "[id^='taboola-']",
        ".outbrain-widget"
    ]

    /// ルールリスト識別子。版数と例外ホストで決まる。
    static func identifier(exceptionHosts: [String]) -> String {
        let hosts = normalizedHosts(exceptionHosts)
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in hosts.joined(separator: ",").utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        return "browserhub-adblock-v\(ruleVersion)-\(String(hash, radix: 16))"
    }

    /// WKContentRuleList用のJSON文字列を作る。
    /// 例外ホストがある場合は、末尾にignore-previous-rulesを置き、
    /// そのサイトだけ先行ルールを無効化する。
    static func rulesJSON(exceptionHosts: [String]) -> String {
        var rules: [[String: Any]] = []

        for domain in blockedDomains {
            let escaped = domain.replacingOccurrences(of: ".", with: "\\.")
            rules.append([
                "trigger": [
                    "url-filter": "^https?://([^/]+\\.)?\(escaped)[:/]",
                    "load-type": ["third-party"]
                ],
                "action": ["type": "block"]
            ])
        }

        rules.append([
            "trigger": ["url-filter": ".*"],
            "action": [
                "type": "css-display-none",
                "selector": cosmeticSelectors.joined(separator: ", ")
            ]
        ])

        let hosts = normalizedHosts(exceptionHosts)
        if !hosts.isEmpty {
            rules.append([
                "trigger": [
                    "url-filter": ".*",
                    "if-domain": hosts.map { "*\($0)" }
                ],
                "action": ["type": "ignore-previous-rules"]
            ])
        }

        guard let data = try? JSONSerialization.data(withJSONObject: rules),
              let json = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return json
    }

    /// ホスト名を小文字化し、末尾のドットを取り除く。
    static func normalizedHost(_ host: String) -> String? {
        var value = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while value.hasSuffix(".") {
            value.removeLast()
        }
        guard !value.isEmpty, value.contains("."), !value.contains(" "),
              !value.contains("/"), !value.contains(":") else {
            return nil
        }
        return value
    }

    static func normalizedHosts(_ hosts: [String]) -> [String] {
        Array(Set(hosts.compactMap(normalizedHost))).sorted()
    }
}
#endif
