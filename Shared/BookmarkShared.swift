import Foundation

/// 本体アプリ / Share Extension / Widget で共有する定義と保存処理。
/// データ共有は App Groups の UserDefaults を使う。
/// App Group ID は3ターゲットの entitlements と一致させること。
enum BrowserHubShared {
    /// App Group ID。Info.plist の BrowserHubAppGroupID（ビルド設定
    /// BROWSERHUB_APP_GROUP_ID から展開）で構成ごとに切り替える。
    /// 内部用：group.jp.allsunday1122.browserhubpoc
    /// 公開用（Public構成）：group.jp.allsunday1122.browserhub
    /// 3ターゲット（本体・Share・Widget）すべてに同じキーを置く。
    static var appGroupID: String {
        if let value = Bundle.main.object(forInfoDictionaryKey: "BrowserHubAppGroupID") as? String,
           !value.isEmpty, !value.hasPrefix("$(") {
            return value
        }
        return "group.jp.allsunday1122.browserhubpoc"
    }
    static let bookmarksKey = "browserHubPoC.bookmarks.v1"
    static let profilesKey = "browserHubPoC.profiles.v1"
    static let profileFoldersKey = "browserHubPoC.profileFolders.v1"
    #if !PUBLIC_BUILD
    /// 共有シートから「プロファイルを選んで開く」で渡すURL（内部版のみ使用）。
    static let pendingShareOpenKey = "browserHubPoC.pendingShareOpen.v1"
    #endif
    static let urlScheme = "browserhub"

    static var defaults: UserDefaults {
        UserDefaults(suiteName: appGroupID) ?? .standard
    }

    static func loadBookmarks() -> [Bookmark] {
        guard let data = defaults.data(forKey: bookmarksKey),
              let decoded = try? JSONDecoder().decode([Bookmark].self, from: data) else {
            return []
        }
        return decoded
    }

    static func saveBookmarks(_ bookmarks: [Bookmark]) {
        guard let data = try? JSONEncoder().encode(bookmarks) else { return }
        defaults.set(data, forKey: bookmarksKey)
    }

    static func loadProfiles() -> [BrowserProfile] {
        guard let data = defaults.data(forKey: profilesKey),
              let decoded = try? JSONDecoder().decode([BrowserProfile].self, from: data),
              !decoded.isEmpty else {
            return BrowserProfile.defaults
        }
        return decoded
    }

    static func saveProfiles(_ profiles: [BrowserProfile]) {
        guard let data = try? JSONEncoder().encode(profiles) else { return }
        defaults.set(data, forKey: profilesKey)
    }

    static func loadProfileFolders() -> [ProfileFolder] {
        guard let data = defaults.data(forKey: profileFoldersKey),
              let decoded = try? JSONDecoder().decode([ProfileFolder].self, from: data) else {
            return []
        }
        return decoded
    }

    static func saveProfileFolders(_ folders: [ProfileFolder]) {
        guard let data = try? JSONEncoder().encode(folders) else { return }
        defaults.set(data, forKey: profileFoldersKey)
    }

    /// 共有メニュー等から1件追加する。URLが空なら追加しない。
    @discardableResult
    static func addBookmark(title: String, urlString: String, browser: TargetBrowser, folder: String, profileID: UUID? = nil) -> Bool {
        let trimmedURL = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedURL.isEmpty, URLConversion.normalizedURL(from: trimmedURL) != nil else {
            return false
        }
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var bookmarks = loadBookmarks()
        bookmarks.insert(
            Bookmark(
                title: trimmedTitle.isEmpty ? trimmedURL : trimmedTitle,
                urlString: trimmedURL,
                browser: browser,
                folder: folder.trimmingCharacters(in: .whitespacesAndNewlines),
                profileID: profileID
            ),
            at: 0
        )
        saveBookmarks(bookmarks)
        return true
    }

    /// ウィジェットから本体アプリを開くためのディープリンク。
    /// ウィジェットは他アプリのURLスキームを直接開けないため、
    /// 本体アプリ経由で指定ブラウザを起動する（PoC-Dで体感を確認する）。
    static func deepLink(for bookmark: Bookmark) -> URL? {
        var components = URLComponents()
        components.scheme = urlScheme
        components.host = "open"
        components.queryItems = [URLQueryItem(name: "id", value: bookmark.id.uuidString)]
        return components.url
    }

    #if !PUBLIC_BUILD
    // MARK: - 共有シートから開く（内部版のみ）

    /// 共有されたURLを本体へ渡すためApp Groupへ保存する。
    /// http/https以外は受け付けない。保存できたらtrue。
    @discardableResult
    static func savePendingShareOpen(urlString: String) -> Bool {
        guard let url = URLConversion.webURL(from: urlString) else { return false }
        let pending = PendingShareOpen(urlString: url.absoluteString)
        guard let data = try? JSONEncoder().encode(pending) else { return false }
        defaults.set(data, forKey: pendingShareOpenKey)
        return true
    }

    static func loadPendingShareOpen() -> PendingShareOpen? {
        guard let data = defaults.data(forKey: pendingShareOpenKey),
              let decoded = try? JSONDecoder().decode(PendingShareOpen.self, from: data),
              URLConversion.webURL(from: decoded.urlString) != nil else {
            return nil
        }
        return decoded
    }

    static func clearPendingShareOpen() {
        defaults.removeObject(forKey: pendingShareOpenKey)
    }

    /// 本体アプリを起動してプロファイル選択画面を出すためのディープリンク。
    static var shareOpenDeepLink: URL? {
        var components = URLComponents()
        components.scheme = urlScheme
        components.host = "share-open"
        return components.url
    }

    static func isShareOpenDeepLink(_ url: URL) -> Bool {
        url.scheme == urlScheme && url.host == "share-open"
    }

    #endif

    static func bookmarkID(fromDeepLink url: URL) -> UUID? {
        guard url.scheme == urlScheme, url.host == "open" else { return nil }
        let idString = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first(where: { $0.name == "id" })?.value
        return idString.flatMap(UUID.init(uuidString:))
    }
}

#if !PUBLIC_BUILD
/// 共有シートから本体へ渡す「開く予定のURL」。URL以外は保持しない。
struct PendingShareOpen: Codable, Equatable {
    var urlString: String
    var createdAt: Date = Date()
}
#endif

/// 起動先ブラウザ。rawValue は画面表示と保存データの両方に使うため変更しないこと。
enum TargetBrowser: String, CaseIterable, Codable, Identifiable {
    case defaultBrowser = "標準ブラウザ"
    case chrome = "Chrome"
    case brave = "Brave"
    case firefox = "Firefox"
    case edge = "Edge"

    var id: String { rawValue }

    /// canOpenURL で事前確認するためのスキーム（Info.plist の LSApplicationQueriesSchemes に宣言が必要）
    var probeScheme: String? {
        switch self {
        case .defaultBrowser: return nil
        case .chrome: return "googlechromes"
        case .brave: return "brave"
        case .firefox: return "firefox"
        case .edge: return "microsoft-edge-https"
        }
    }
}

/// ブックマーク1件（タイトル / URL / 指定ブラウザ / フォルダ / プロファイル）
/// profileID が nil の旧データは、開くときに選択中プロファイルで開く。
struct Bookmark: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var urlString: String
    var browser: TargetBrowser
    var folder: String
    var createdAt: Date = Date()
    var profileID: UUID? = nil

    var url: URL? { URLConversion.normalizedURL(from: urlString) }
}

/// ブラウザプロファイル。プロファイルごとに WKWebsiteDataStore を分けることで、
/// Cookie・ログイン状態が完全に分離される（複数アカウントを同時に保持できる）。
/// id はデータストアの識別子として使うため、作成後に変更しないこと。
struct BrowserProfile: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var colorName: String
    /// 所属フォルダ。nil はフォルダなし。
    /// 旧データ（キーなし）でも nil として読めるよう Optional にしている。
    var folderID: UUID? = nil

    /// WKWebsiteDataStore(forIdentifier:) に渡す識別子。
    var dataStoreIdentifier: UUID { id }

    static let colorNames = ["blue", "orange", "green", "purple", "pink", "gray"]

    static var defaults: [BrowserProfile] {
        [
            BrowserProfile(name: "個人", colorName: "blue"),
            BrowserProfile(name: "仕事", colorName: "green")
        ]
    }
}

/// プロファイルをまとめるフォルダ。プロファイル自体やログイン状態には影響しない
/// （表示上の分類だけ）。フォルダを削除しても中のプロファイルは残る。
struct ProfileFolder: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var isCollapsed: Bool = false
}

/// フォルダ分けの純粋関数群（テスト可能にするため切り出し）
enum ProfileGrouping {
    static func profiles(_ profiles: [BrowserProfile], in folder: ProfileFolder) -> [BrowserProfile] {
        profiles.filter { $0.folderID == folder.id }
    }

    /// フォルダなし、または存在しないフォルダを指しているプロファイル。
    static func ungrouped(_ profiles: [BrowserProfile], folders: [ProfileFolder]) -> [BrowserProfile] {
        let folderIDs = Set(folders.map(\.id))
        return profiles.filter { profile in
            guard let folderID = profile.folderID else { return true }
            return !folderIDs.contains(folderID)
        }
    }
}

/// URL変換の純粋関数群（UIKit非依存。テストと全ターゲットで共有）
enum URLConversion {

    /// 文字列からURLを作る。スキームがなければ https を補い、
    /// 日本語などを含むURLはパーセントエンコードして有効なURLにする。
    static func normalizedURL(from text: String) -> URL? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.lowercased().hasPrefix("http://") && !trimmed.lowercased().hasPrefix("https://") {
            trimmed = "https://" + trimmed
        }
        if let components = URLComponents(string: trimmed), let url = components.url {
            return url
        }
        return URL(string: trimmed)
    }

    /// http/httpsのWeb URLだけを受け付ける。スキームなしはhttpsを補う。
    /// javascript: / file: など他スキームは拒否する（共有シート経由の悪用防止）。
    static func webURL(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let colon = trimmed.firstIndex(of: ":") {
            let prefix = trimmed[..<colon].lowercased()
            let rest = trimmed[trimmed.index(after: colon)...]
            let isSchemeLike = prefix.allSatisfy { $0.isLetter || $0.isNumber || "+-.".contains($0) }
                && prefix.first?.isLetter == true
            // "example.com:8080" のようなホスト:ポートはスキームではない
            if isSchemeLike && !prefix.contains(".") && prefix != "http" && prefix != "https" {
                return nil
            }
            if (prefix == "http" || prefix == "https") && !rest.hasPrefix("//") {
                return nil
            }
        }
        guard let url = normalizedURL(from: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil else {
            return nil
        }
        return url
    }

    /// 入力URLを、指定ブラウザで開くためのURLへ変換する。
    /// URLスキームの根拠（2026-12-18確認）:
    /// - Chrome: `googlechrome`（http）/ `googlechromes`（https）に置換（Chromium公式 OpenInChrome）。
    /// - Brave: `brave://open-url?url=<エンコード済みURL>`（Brave iOSソース）。
    /// - Firefox: `firefox://open-url?url=<エンコード済みURL>`。
    /// - Edge: `microsoft-edge-http://` / `microsoft-edge-https://` に置換。
    /// - Safari専用の公開スキームはないため、標準ブラウザは https URLそのまま。
    static func launchURL(for target: TargetBrowser, input: URL) -> URL? {
        guard let scheme = input.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return nil
        }
        let isSecure = scheme == "https"
        let rest = String(input.absoluteString.dropFirst(scheme.count)) // "://..." 以降

        switch target {
        case .defaultBrowser:
            return input

        case .chrome:
            let chromeScheme = isSecure ? "googlechromes" : "googlechrome"
            return URL(string: chromeScheme + rest)

        case .edge:
            let edgeScheme = isSecure ? "microsoft-edge-https" : "microsoft-edge-http"
            return URL(string: edgeScheme + rest)

        case .brave:
            var components = URLComponents()
            components.scheme = "brave"
            components.host = "open-url"
            components.queryItems = [URLQueryItem(name: "url", value: input.absoluteString)]
            return components.url

        case .firefox:
            var components = URLComponents()
            components.scheme = "firefox"
            components.host = "open-url"
            components.queryItems = [URLQueryItem(name: "url", value: input.absoluteString)]
            return components.url
        }
    }
}
