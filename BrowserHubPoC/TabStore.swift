import Foundation
import UIKit
import WebKit

/// ブラウザタブ1件。タブは必ず1つのプロファイルに属する。
struct BrowserTab: Identifiable, Codable, Equatable {
    var id = UUID()
    var profileID: UUID
    var urlString: String
    var title: String = ""
    var updatedAt: Date = Date()

    var url: URL? { URLConversion.normalizedURL(from: urlString) }
    var displayTitle: String { title.isEmpty ? urlString : title }
}

/// 検証ログ1件（プロファイル切替・タブ操作・外部起動の記録）
struct SessionLogEntry: Identifiable {
    var id = UUID()
    var date: Date
    var text: String

    var summaryLine: String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return "[\(formatter.string(from: date))] \(text)"
    }
}

/// v2: タブとWebViewの管理。
/// - タブ一覧・選択中プロファイル・アクティブタブは永続化する。
/// - WKWebView はタブごとにキャッシュし、タブを切り替えても再読み込みしない。
/// - WebView のデータストアはプロファイルごとに分離する（ログイン状態が混ざらない）。
@MainActor
final class TabStore: ObservableObject {
    @Published var tabs: [BrowserTab] = [] {
        didSet { persistTabs() }
    }
    @Published var selectedProfileID: UUID? {
        didSet {
            UserDefaults.standard.set(selectedProfileID?.uuidString, forKey: Self.selectedProfileKey)
        }
    }
    @Published var activeTabID: UUID? {
        didSet {
            UserDefaults.standard.set(activeTabID?.uuidString, forKey: Self.activeTabKey)
        }
    }
    @Published var logs: [SessionLogEntry] = []

    private static let tabsKey = "browserHub.tabs.v2"
    private static let selectedProfileKey = "browserHub.selectedProfileID.v2"
    private static let activeTabKey = "browserHub.activeTabID.v2"

    private var webViews: [UUID: WKWebView] = [:]
    private var coordinators: [UUID: WebViewCoordinator] = [:]

    init() {
        tabs = Self.decodeTabs(UserDefaults.standard.data(forKey: Self.tabsKey))
        if let raw = UserDefaults.standard.string(forKey: Self.selectedProfileKey) {
            selectedProfileID = UUID(uuidString: raw)
        }
        if let raw = UserDefaults.standard.string(forKey: Self.activeTabKey) {
            activeTabID = UUID(uuidString: raw)
        }
    }

    // MARK: - 永続化（テスト可能な純粋関数）

    nonisolated static func encodeTabs(_ tabs: [BrowserTab]) -> Data? {
        try? JSONEncoder().encode(tabs)
    }

    nonisolated static func decodeTabs(_ data: Data?) -> [BrowserTab] {
        guard let data, let decoded = try? JSONDecoder().decode([BrowserTab].self, from: data) else {
            return []
        }
        return decoded
    }

    private func persistTabs() {
        UserDefaults.standard.set(Self.encodeTabs(tabs), forKey: Self.tabsKey)
    }

    // MARK: - タブ操作

    func tabs(for profileID: UUID) -> [BrowserTab] {
        tabs.filter { $0.profileID == profileID }
    }

    func tab(for id: UUID?) -> BrowserTab? {
        guard let id else { return nil }
        return tabs.first(where: { $0.id == id })
    }

    /// 同じプロファイル・同じURLのタブがあればそれを前面化し、なければ新規作成する。
    @discardableResult
    func openOrActivate(profileID: UUID, urlString: String, title: String = "") -> BrowserTab? {
        guard let url = URLConversion.normalizedURL(from: urlString) else { return nil }
        if let existing = tabs.first(where: { $0.profileID == profileID && $0.urlString == url.absoluteString }) {
            selectedProfileID = profileID
            activeTabID = existing.id
            log("タブ前面化: \(existing.displayTitle)")
            return existing
        }
        let tab = BrowserTab(profileID: profileID, urlString: url.absoluteString, title: title)
        tabs.insert(tab, at: 0)
        selectedProfileID = profileID
        activeTabID = tab.id
        log("タブ作成: \(url.absoluteString)")
        return tab
    }

    func activate(_ tab: BrowserTab) {
        selectedProfileID = tab.profileID
        activeTabID = tab.id
        log("タブ切替: \(tab.displayTitle)")
    }

    func close(_ tab: BrowserTab) {
        webViews[tab.id]?.stopLoading()
        webViews[tab.id] = nil
        coordinators[tab.id] = nil
        tabs.removeAll(where: { $0.id == tab.id })
        if activeTabID == tab.id {
            activeTabID = nil
        }
        log("タブを閉じた: \(tab.displayTitle)")
    }

    func closeAllTabs(of profileID: UUID) {
        for tab in tabs(for: profileID) {
            close(tab)
        }
    }

    func updateTab(id: UUID, url: URL?, title: String?) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        if let url { tabs[index].urlString = url.absoluteString }
        if let title, !title.isEmpty { tabs[index].title = title }
        tabs[index].updatedAt = Date()
    }

    // MARK: - WebView

    func webView(for tab: BrowserTab, profile: BrowserProfile) -> WKWebView {
        if let existing = webViews[tab.id] {
            return existing
        }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: profile.dataStoreIdentifier)
        configuration.allowsInlineMediaPlayback = true
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.allowsBackForwardNavigationGestures = true
        // 実機のiOS版に合わせたSafari相当のUAにする（固定の旧版UAは
        // ログイン時の安全チェックで弾かれる要因になるため）
        let systemVersion = UIDevice.current.systemVersion
        let osToken = systemVersion.replacingOccurrences(of: ".", with: "_")
        let majorVersion = systemVersion.split(separator: ".").first.map(String.init) ?? "17"
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS \(osToken) like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(majorVersion).0 Mobile/15E148 Safari/604.1"

        let coordinator = WebViewCoordinator(tabID: tab.id, profileID: tab.profileID, store: self)
        webView.navigationDelegate = coordinator
        webView.uiDelegate = coordinator
        coordinators[tab.id] = coordinator
        webViews[tab.id] = webView

        if let url = tab.url {
            webView.load(URLRequest(url: url))
        }
        return webView
    }

    func load(url: URL, in tab: BrowserTab) {
        webViews[tab.id]?.load(URLRequest(url: url))
        updateTab(id: tab.id, url: url, title: nil)
    }

    // MARK: - ログ

    func log(_ text: String) {
        logs.insert(SessionLogEntry(date: Date(), text: text), at: 0)
        if logs.count > 100 {
            logs.removeLast(logs.count - 100)
        }
    }

    func clearLogs() {
        logs.removeAll()
    }
}

/// WKWebView の委譲。タブのURL・タイトル更新と、新規ウィンドウ要求のタブ化を行う。
/// 委譲メソッドは同期判定が必要なため非分離で受け、TabStore への反映は MainActor へ渡す。
final class WebViewCoordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
    private let tabID: UUID
    private let profileID: UUID
    private weak var store: TabStore?

    init(tabID: UUID, profileID: UUID, store: TabStore) {
        self.tabID = tabID
        self.profileID = profileID
        self.store = store
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let url = webView.url
        let title = webView.title
        let tabID = self.tabID
        Task { @MainActor [weak store] in
            store?.updateTab(id: tabID, url: url, title: title)
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        let url = webView.url
        let tabID = self.tabID
        Task { @MainActor [weak store] in
            store?.updateTab(id: tabID, url: url, title: nil)
        }
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }
        let scheme = url.scheme?.lowercased() ?? ""
        if scheme != "http" && scheme != "https" && scheme != "about" && scheme != "data" && scheme != "blob" {
            // tel: やアプリ連携リンクは外部アプリへ渡す
            UIApplication.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        if navigationAction.targetFrame == nil {
            // target=_blank 等は同じプロファイルの新規タブで開く
            let profileID = self.profileID
            Task { @MainActor [weak store] in
                store?.openOrActivate(profileID: profileID, urlString: url.absoluteString)
            }
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if let url = navigationAction.request.url {
            let profileID = self.profileID
            Task { @MainActor [weak store] in
                store?.openOrActivate(profileID: profileID, urlString: url.absoluteString)
            }
        }
        return nil
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        guard let root = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first?.windows.first(where: { $0.isKeyWindow })?.rootViewController else {
            completionHandler()
            return
        }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        root.present(alert, animated: true)
    }
}
