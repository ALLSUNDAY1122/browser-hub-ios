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
    /// デスクトップ表示（デスクトップ版User-Agent）が有効か。
    /// 旧データ（キーなし）も読めるよう任意項目にする。
    var desktopMode: Bool? = nil
    /// 埋め込みHTMLを表示するタブ（審査用デモ）の本文。
    /// 通常のタブでは nil。旧データ互換のため任意項目にする。
    var htmlContent: String? = nil

    var url: URL? { URLConversion.normalizedURL(from: urlString) }
    var displayTitle: String { title.isEmpty ? urlString : title }
    var isDesktopMode: Bool { desktopMode == true }
}

/// 外部リンク（http/https）で着地したことの通知。
/// 着地画面に「どのプロファイルで開いたか」を大きく表示するために使う。
/// 通常のタブ切替では作らない。
struct LandingNotice: Equatable {
    var profileID: UUID
    var tabID: UUID
    var shownAt: Date
}

/// 着地バナーの表示判定（純粋関数。テスト対象）。
enum LandingBanner {
    static let duration: TimeInterval = 2.5

    static func shouldShow(notice: LandingNotice?, currentTabID: UUID?, now: Date) -> Bool {
        guard let notice, let currentTabID, notice.tabID == currentTabID else {
            return false
        }
        let elapsed = now.timeIntervalSince(notice.shownAt)
        return elapsed >= 0 && elapsed < duration
    }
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
    /// 外部リンク着地の通知。BrowserScreenが購読して着地バナーを出す。
    @Published var landingNotice: LandingNotice?
    /// タブ一覧のサムネイル用ページ画像。メモリだけに置き、保存しない
    /// （アプリを閉じると消える）。
    @Published var snapshots: [UUID: UIImage] = [:]
    #if !PUBLIC_BUILD
    /// 広告ブロック（内部版試行）。既定はオフ。公開版には存在しない。
    @Published var adBlockEnabled = false
    /// 広告ブロックを止める例外サイトのホスト一覧（内部版試行）。
    @Published var adBlockExceptionHosts: [String] = []
    /// REA browser-core埋め込み試行（内部版のみ）。既定はオフで、
    /// オンでもshadow mode（記録とsuggestのログのみ、UI変更なし）。
    @Published var reaShadowEnabled = false
    private var reaCores: [UUID: REABrowserCore] = [:]
    #endif

    private static let tabsKey = "browserHub.tabs.v2"
    private static let selectedProfileKey = "browserHub.selectedProfileID.v2"
    private static let activeTabKey = "browserHub.activeTabID.v2"
    #if !PUBLIC_BUILD
    private static let adBlockEnabledKey = "browserHub.adBlock.enabled.v1"
    private static let adBlockExceptionsKey = "browserHub.adBlock.exceptions.v1"
    private static let reaShadowEnabledKey = "browserHub.rea.browserCoreShadow.enabled.v1"
    #endif

    /// 閲覧履歴。ナビゲーション完了時にここへ記録する。
    let historyStore = HistoryStore()

    /// デスクトップ表示で使うUser-Agent（デスクトップ版Safari相当）。
    /// 利用者がタブごとに切り替える通常のブラウザ機能として使う。
    static let desktopUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.4 Safari/605.1.15"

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
        #if !PUBLIC_BUILD
        adBlockEnabled = UserDefaults.standard.bool(forKey: Self.adBlockEnabledKey)
        if let data = UserDefaults.standard.data(forKey: Self.adBlockExceptionsKey),
           let hosts = try? JSONDecoder().decode([String].self, from: data) {
            adBlockExceptionHosts = AdBlockRules.normalizedExceptionHosts(hosts)
        }
        if adBlockEnabled {
            // 最初のページ読み込み前にルールを用意しておく
            Task { await refreshAdBlockRules() }
        }
        reaShadowEnabled = UserDefaults.standard.bool(forKey: Self.reaShadowEnabledKey)
        #endif
    }

    // MARK: - タブのサムネイル（メモリのみ）

    func captureSnapshot(for tabID: UUID) {
        guard let webView = webViews[tabID] else { return }
        let configuration = WKSnapshotConfiguration()
        configuration.snapshotWidth = NSNumber(value: 480)
        webView.takeSnapshot(with: configuration) { [weak self] image, _ in
            guard let self, let image else { return }
            Task { @MainActor in
                self.snapshots[tabID] = image
            }
        }
    }

    private func removeSnapshot(for tabID: UUID) {
        snapshots[tabID] = nil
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
        // ログは共有され得るため、URL全体ではなくホスト名だけを残す
        log("タブ作成: \(url.host ?? "")")
        return tab
    }

    func activate(_ tab: BrowserTab) {
        selectedProfileID = tab.profileID
        activeTabID = tab.id
        log("タブ切替: \(tab.displayTitle)")
    }

    /// 外部リンク（http/https）で開いた着地を記録する。
    /// 通常のタブ切替（activate）では呼ばない。
    func noteDeepLinkLanding(profileID: UUID, tabID: UUID, now: Date = Date()) {
        landingNotice = LandingNotice(profileID: profileID, tabID: tabID, shownAt: now)
    }

    func clearLandingNotice() {
        landingNotice = nil
    }

    func close(_ tab: BrowserTab) {
        webViews[tab.id]?.stopLoading()
        webViews[tab.id] = nil
        coordinators[tab.id] = nil
        removeSnapshot(for: tab.id)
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
        if let url {
            tabs[index].urlString = url.absoluteString
            // デモページから通常のページへ移ったら埋め込みHTMLを外す
            if url.absoluteString != DemoPage.baseURLString {
                tabs[index].htmlContent = nil
            }
        }
        if let title, !title.isEmpty { tabs[index].title = title }
        tabs[index].updatedAt = Date()
    }

    /// ナビゲーション完了時の履歴記録（WebViewCoordinator から呼ぶ）。
    func recordHistory(profileID: UUID, url: URL?, title: String?) {
        guard let url else { return }
        historyStore.record(profileID: profileID, url: url, title: title)
        #if !PUBLIC_BUILD
        reaShadowRecordVisit(profileID: profileID, url: url)
        #endif
    }

    #if !PUBLIC_BUILD
    // MARK: - REA browser-core埋め込み試行（内部版のみ・shadow mode）

    func setREAShadowEnabled(_ enabled: Bool) {
        guard reaShadowEnabled != enabled else { return }
        reaShadowEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.reaShadowEnabledKey)
        if !enabled { reaCores.removeAll() }
        log("REA browser-core shadow \(enabled ? "オン" : "オフ")")
    }

    private func reaCore(for profileID: UUID) -> REABrowserCore? {
        if let core = reaCores[profileID] { return core }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let directory = base.appendingPathComponent("rea-browser-core/\(profileID.uuidString)")
        let core = REABrowserCore(profileID: profileID.uuidString, directory: directory)
        reaCores[profileID] = core
        return core
    }

    private func reaShadowRecordVisit(profileID: UUID, url: URL) {
        guard reaShadowEnabled, let core = reaCore(for: profileID) else { return }
        let day = Date().timeIntervalSince1970 / 86400
        guard core.recordVisit(url: url.absoluteString, day: day) else { return }
        core.snapshot()
        let top = core.suggest(limit: 3).map(\.url).joined(separator: ", ")
        log("REA shadow suggest: \(top)")
    }
    #endif

    /// 審査用デモページを現在のプロファイルのタブで開く。
    /// 同じプロファイルにデモタブがあればそれを前面化する。
    @discardableResult
    func openDemo(profileID: UUID) -> BrowserTab {
        if let existing = tabs.first(where: { $0.profileID == profileID && $0.htmlContent != nil }) {
            selectedProfileID = profileID
            activeTabID = existing.id
            return existing
        }
        var tab = BrowserTab(profileID: profileID, urlString: DemoPage.baseURLString, title: "分離デモ")
        tab.htmlContent = DemoPage.html
        tabs.insert(tab, at: 0)
        selectedProfileID = profileID
        activeTabID = tab.id
        log("分離デモを開いた")
        return tab
    }

    /// タブのデスクトップ表示を切り替えて再読み込みする。
    func setDesktopMode(_ tab: BrowserTab, enabled: Bool) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tabs[index].desktopMode = enabled
        if let webView = webViews[tab.id] {
            webView.customUserAgent = enabled ? Self.desktopUserAgent : nil
        }
        log("デスクトップ表示\(enabled ? "オン" : "オフ"): \(tabs[index].displayTitle)")
        reload(tabs[index])
    }

    /// タブを再読み込みする。埋め込みHTMLのタブはHTMLを読み直す
    /// （実在しないホストのため通常の再読み込みでは表示できない）。
    func reload(_ tab: BrowserTab) {
        guard let webView = webViews[tab.id] else { return }
        if let html = tab.htmlContent {
            webView.loadHTMLString(html, baseURL: DemoPage.baseURL)
        } else {
            webView.reload()
        }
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
        // UAは既定ではWebKit標準のまま変更しない（2026-12-19決定：標準UA原則。
        // Safari相当トークンの付加は認証制限の回避と読まれるため採用しない）。
        // 例外は利用者がタブごとに切り替えるデスクトップ表示のみ。

        let coordinator = WebViewCoordinator(tabID: tab.id, profileID: tab.profileID, store: self)
        webView.navigationDelegate = coordinator
        webView.uiDelegate = coordinator
        coordinators[tab.id] = coordinator
        webViews[tab.id] = webView

        if tab.isDesktopMode {
            webView.customUserAgent = Self.desktopUserAgent
        }
        let loadInitial = {
            if let html = tab.htmlContent {
                // 審査用デモ：固定のbaseURLで読み込み、保存先はプロファイルのデータストアになる
                webView.loadHTMLString(html, baseURL: DemoPage.baseURL)
            } else if let url = tab.url {
                webView.load(URLRequest(url: url))
            }
        }
        #if !PUBLIC_BUILD
        if adBlockEnabled && AdBlockRuleCompiler.shared.compiledIdentifier != adBlockIdentifier {
            // ルールのコンパイルが終わってから読み込み、初回から効かせる。
            // 失敗しても読み込み自体は止めない（refresh側でログに残す）。
            Task { @MainActor [weak self] in
                await self?.refreshAdBlockRules()
                loadInitial()
            }
        } else {
            applyAdBlock(to: webView)
            loadInitial()
        }
        #else
        loadInitial()
        #endif
        return webView
    }

    func load(url: URL, in tab: BrowserTab) {
        webViews[tab.id]?.load(URLRequest(url: url))
        updateTab(id: tab.id, url: url, title: nil)
    }

    #if !PUBLIC_BUILD
    // MARK: - 広告ブロック（内部版試行）

    var adBlockIdentifier: String {
        AdBlockRules.identifier(exceptionHosts: adBlockExceptionHosts)
    }

    func isAdBlockExcepted(host: String) -> Bool {
        let host = host.lowercased()
        return adBlockExceptionHosts.contains { host == $0 || host.hasSuffix(".\($0)") }
    }

    /// オン／オフを切り替え、キャッシュ済みWebViewへ即時反映する。
    /// 読み込み済みページへの反映は次回の読み込みから（再読み込みは強制しない）。
    func setAdBlockEnabled(_ enabled: Bool) {
        guard adBlockEnabled != enabled else { return }
        adBlockEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.adBlockEnabledKey)
        log("広告ブロック（内部版試行）\(enabled ? "オン" : "オフ")")
        if enabled {
            Task { await refreshAdBlockRules() }
        } else {
            webViews.values.forEach { applyAdBlock(to: $0) }
        }
    }

    /// サイトごとの例外を切り替える。戻り値は切り替え後に例外かどうか。
    @discardableResult
    func toggleAdBlockException(host: String) -> Bool {
        let host = host.lowercased()
        if isAdBlockExcepted(host: host) {
            adBlockExceptionHosts.removeAll { host == $0 || host.hasSuffix(".\($0)") }
            persistAdBlockExceptions()
            log("広告ブロック例外を解除: \(host)")
            if adBlockEnabled { Task { await refreshAdBlockRules() } }
            return false
        }
        adBlockExceptionHosts = AdBlockRules.normalizedExceptionHosts(adBlockExceptionHosts + [host])
        persistAdBlockExceptions()
        log("広告ブロック例外に追加: \(host)")
        if adBlockEnabled { Task { await refreshAdBlockRules() } }
        return true
    }

    func removeAdBlockException(host: String) {
        adBlockExceptionHosts.removeAll { $0 == host.lowercased() }
        persistAdBlockExceptions()
        if adBlockEnabled { Task { await refreshAdBlockRules() } }
    }

    private func persistAdBlockExceptions() {
        UserDefaults.standard.set(
            try? JSONEncoder().encode(adBlockExceptionHosts),
            forKey: Self.adBlockExceptionsKey
        )
    }

    /// 現在の例外リストでルールをコンパイルし、キャッシュ済みWebViewの
    /// ルールリストを差し替える。途中で設定が変わったら古い結果は捨てる。
    func refreshAdBlockRules() async {
        guard adBlockEnabled else {
            webViews.values.forEach { applyAdBlock(to: $0) }
            return
        }
        let identifier = adBlockIdentifier
        do {
            try await AdBlockRuleCompiler.shared.compile(
                identifier: identifier,
                json: AdBlockRules.ruleJSON(exceptionHosts: adBlockExceptionHosts)
            )
        } catch {
            log("広告ブロックのルール作成に失敗: \(error.localizedDescription)")
            return
        }
        guard adBlockEnabled, adBlockIdentifier == identifier else { return }
        webViews.values.forEach { applyAdBlock(to: $0) }
    }

    private func applyAdBlock(to webView: WKWebView) {
        let controller = webView.configuration.userContentController
        controller.removeAllContentRuleLists()
        if adBlockEnabled,
           AdBlockRuleCompiler.shared.compiledIdentifier == adBlockIdentifier,
           let list = AdBlockRuleCompiler.shared.compiledList {
            controller.add(list)
        }
    }
    #endif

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
        let profileID = self.profileID
        Task { @MainActor [weak store] in
            store?.updateTab(id: tabID, url: url, title: title)
            store?.recordHistory(profileID: profileID, url: url, title: title)
            store?.captureSnapshot(for: tabID)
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
            // tel: やアプリ連携リンクは、利用者がリンクをタップしたときだけ外部アプリへ渡す。
            // ページ側の自動遷移（リダイレクトやスクリプト）では他アプリを起動させない。
            if navigationAction.navigationType == .linkActivated {
                UIApplication.shared.open(url)
            }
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

// MARK: - 相対時刻の表示

enum RelativeTime {

    static func text(from date: Date, to now: Date) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        if seconds < 60 { return "たった今" }
        if seconds < 3600 { return "\(seconds / 60)分前" }
        if seconds < 86400 { return "\(seconds / 3600)時間前" }
        return "\(seconds / 86400)日前"
    }
}
