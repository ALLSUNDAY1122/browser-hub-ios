// 公開ビルド（PUBLIC_BUILD）ではエージェント連携をコンパイル時に外す。
// 隠し機能条項（2.5.19）対策：公開版に連携機能のコード自体を含めない。
#if !PUBLIC_BUILD

import Foundation
import Security
import SwiftUI

// MARK: - エージェント連携（全プロファイルの状況をエージェントが読める場所へ）
//
// 目的: 浩平がスクリーンショットを撮らなくても、AIエージェント側が
// 「どのプロファイルで何を開いているか」を自分で確認できるようにする。
// 相互共有の本体はアプリ内の共有ボード（SharedBoard）で、リポジトリは
// 端末の外にいるエージェントへ届ける鏡として使う。
// アプリが書くのは activity.json（活動）と board.json（共有ボードの鏡）だけ。
// 第1段階（2026-12-19 3AI相談の結論）では鏡は片方向で、
// アプリはエージェントからの指示を取り込まない（inbox なし）。
// sha のずれ（409/422）が起きた場合は、shaを取り直して再試行する。
//
// 送るもの（最小化が原則。鏡の履歴に残っても困らない内容だけ）:
// - 送信を有効にしたプロファイルだけ（新規プロファイルは既定で送信しない）
// - タブはホスト名・更新時刻・表示中かどうか。タイトルとパスは
//   許可ホストに登録したものだけ（既定は出さない）
// - 共有ボードはメタデータのみ。本文は「外部共有可」の項目だけ
// - すべての文字列に秘密情報検査をかけ、引っかかった項目は落とす
// 送らないもの: Cookie、パスワード、ページ本文、スナップショット画像、
// URLのクエリ文字列（トークン等が混ざり得るため）。
// 送信前に、対象リポジトリがプライベートであることを確認する。
//
// トークンは Fine-grained personal access token を想定し、
// 対象リポジトリ1件・Contents: Read and write のみに絞る。
// 保存先は Keychain（この端末のみ）。連携は初期状態で無効。

/// 送信する活動サマリー（JSON化される）。
/// 鮮度を読む側が判別できるよう、生成時刻・最終アプリ活動時刻・通し番号・
/// アプリのビルド番号・トークン期限を分けて持つ。鮮度切れは「不明」であり、
/// 「作業なし」ではない。
struct AgentSyncPayload: Codable, Equatable {
    struct TabInfo: Codable, Equatable {
        /// 許可ホストのタブだけ入る。それ以外は空。
        var title: String
        var host: String
        /// 許可ホストのタブだけ入る。それ以外は空。
        var path: String
        var updatedAt: String
        var isActive: Bool
    }

    struct ProfileInfo: Codable, Equatable {
        var name: String
        var colorName: String
        var isSelected: Bool
        var tabs: [TabInfo]
    }

    var schemaVersion: Int
    /// この送信の生成時刻（＝送信成功時刻として読む）
    var generatedAt: String
    /// アプリが最後に前面で使われた時刻
    var lastAppActiveAt: String
    /// 送信の通し番号（古い送信を新しいものと誤認しないため）
    var seq: Int
    var appBuild: String
    /// トークンの期限（yyyy-MM-dd、未設定は空）
    var tokenExpiresAt: String
    /// 秘密情報検査で落とした項目数
    var blockedCount: Int
    var profiles: [ProfileInfo]

    /// タブ情報から送信可能な形へ整える純粋関数（テスト可能）。
    static func sanitizedTitle(_ title: String) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(80))
    }

    /// URLからホストとパスだけを取り出す（クエリ・フラグメントは落とす）。
    static func sanitizedHostAndPath(from urlString: String) -> (host: String, path: String) {
        guard let url = URLConversion.normalizedURL(from: urlString),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return ("", "")
        }
        return (components.host ?? "", components.path)
    }

    /// 許可ホストの判定（完全一致かサブドメイン）。
    static func isAllowlisted(host: String, allowlist: Set<String>) -> Bool {
        let lowered = host.lowercased()
        return allowlist.contains { allowed in
            lowered == allowed || lowered.hasSuffix("." + allowed)
        }
    }

    /// 設定の文字列（改行・カンマ区切り）から許可ホスト集合を作る。
    static func parseAllowlist(_ text: String) -> Set<String> {
        Set(
            text
                .components(separatedBy: CharacterSet(charactersIn: ",\n"))
                .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
                .filter { !$0.isEmpty }
        )
    }

    static func make(
        profiles: [BrowserProfile],
        tabs: [BrowserTab],
        selectedProfileID: UUID?,
        activeTabID: UUID?,
        syncEnabledProfileIDs: Set<UUID>,
        allowlistedHosts: Set<String>,
        seq: Int,
        appBuild: String,
        tokenExpiresAt: String,
        lastAppActiveAt: Date,
        now: Date = Date()
    ) -> AgentSyncPayload {
        let formatter = ISO8601DateFormatter()
        var blocked = 0
        let profileInfos = profiles
            .filter { syncEnabledProfileIDs.contains($0.id) }
            .map { profile in
                let name = SecretScan.redacted(profile.name)
                if name.isEmpty && !profile.name.isEmpty { blocked += 1 }
                return ProfileInfo(
                    name: name.isEmpty ? "（送信対象外の名前）" : name,
                    colorName: profile.colorName,
                    isSelected: profile.id == selectedProfileID,
                    tabs: tabs
                        .filter { $0.profileID == profile.id }
                        .sorted { $0.updatedAt > $1.updatedAt }
                        .map { tab in
                            let hostPath = sanitizedHostAndPath(from: tab.urlString)
                            let allowed = isAllowlisted(host: hostPath.host, allowlist: allowlistedHosts)
                            var title = ""
                            var path = ""
                            if allowed {
                                let rawTitle = sanitizedTitle(tab.displayTitle)
                                title = SecretScan.redacted(rawTitle)
                                if title.isEmpty && !rawTitle.isEmpty { blocked += 1 }
                                path = SecretScan.redacted(hostPath.path)
                                if path.isEmpty && !hostPath.path.isEmpty { blocked += 1 }
                            }
                            return TabInfo(
                                title: title,
                                host: hostPath.host,
                                path: path,
                                updatedAt: formatter.string(from: tab.updatedAt),
                                isActive: tab.id == activeTabID
                            )
                        }
                )
            }
        return AgentSyncPayload(
            schemaVersion: 2,
            generatedAt: formatter.string(from: now),
            lastAppActiveAt: formatter.string(from: lastAppActiveAt),
            seq: seq,
            appBuild: appBuild,
            tokenExpiresAt: tokenExpiresAt,
            blockedCount: blocked,
            profiles: profileInfos
        )
    }
}

/// Keychain へのトークン保存（このアプリ専用の1件のみ）
enum AgentSyncKeychain {
    private static let service = "jp.allsunday1122.browserhubpoc.agentsync"
    private static let account = "github-token"

    static func save(token: String) {
        let data = Data(token.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(attributes as CFDictionary, nil)
    }

    static func load() -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    static func delete() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

enum AgentSyncError: LocalizedError {
    case notConfigured
    case repositoryNotPrivate
    case httpStatus(Int, String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "送信先（所有者・リポジトリ）とトークンが未設定です。"
        case .repositoryNotPrivate:
            return "送信先リポジトリがプライベートではないため、送信を止めました。GitHubでリポジトリをプライベートにしてください。"
        case .httpStatus(let code, let body):
            return "GitHubが \(code) を返しました。\(body.prefix(120))"
        case .network(let message):
            return "通信に失敗しました。\(message)"
        }
    }
}

/// エージェント連携の設定と送信を担う。
@MainActor
final class AgentSyncStore: ObservableObject {
    @Published var isEnabled: Bool {
        didSet { UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey) }
    }
    @Published var owner: String {
        didSet { UserDefaults.standard.set(owner, forKey: Self.ownerKey) }
    }
    @Published var repo: String {
        didSet { UserDefaults.standard.set(repo, forKey: Self.repoKey) }
    }
    @Published var path: String {
        didSet { UserDefaults.standard.set(path, forKey: Self.pathKey) }
    }
    /// タイトルとパスまで送ってよいホスト（改行・カンマ区切り）。既定は空＝ホストのみ。
    @Published var allowlistText: String {
        didSet { UserDefaults.standard.set(allowlistText, forKey: Self.allowlistKey) }
    }
    /// トークンの期限（yyyy-MM-dd、任意）。期限接近の警告と鮮度情報に使う。
    @Published var tokenExpiresAtText: String {
        didSet { UserDefaults.standard.set(tokenExpiresAtText, forKey: Self.tokenExpiresKey) }
    }
    /// 送信を有効にしたプロファイル。新規プロファイルは既定で送信しない。
    @Published var syncEnabledProfileIDs: Set<UUID> {
        didSet {
            UserDefaults.standard.set(
                syncEnabledProfileIDs.map(\.uuidString),
                forKey: Self.syncProfilesKey
            )
        }
    }
    @Published var lastSyncAt: Date?
    /// 直近の送信で秘密情報検査により落とした項目数（activity＋board）
    @Published var lastBlockedCount: Int?
    @Published var lastError: String?
    @Published var isSyncing = false
    @Published var hasToken: Bool

    private static let enabledKey = "browserHub.agentSync.enabled"
    private static let ownerKey = "browserHub.agentSync.owner"
    private static let repoKey = "browserHub.agentSync.repo"
    private static let pathKey = "browserHub.agentSync.path"
    private static let allowlistKey = "browserHub.agentSync.allowlist"
    private static let tokenExpiresKey = "browserHub.agentSync.tokenExpiresAt"
    private static let syncProfilesKey = "browserHub.agentSync.syncProfileIDs"
    private static let seqKey = "browserHub.agentSync.seq"
    private static let lastAppActiveKey = "browserHub.agentSync.lastAppActiveAt"

    private var pendingSyncTask: Task<Void, Never>?

    init() {
        let defaults = UserDefaults.standard
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        owner = defaults.string(forKey: Self.ownerKey) ?? ""
        repo = defaults.string(forKey: Self.repoKey) ?? ""
        path = defaults.string(forKey: Self.pathKey) ?? "browser-hub/activity.json"
        allowlistText = defaults.string(forKey: Self.allowlistKey) ?? ""
        tokenExpiresAtText = defaults.string(forKey: Self.tokenExpiresKey) ?? ""
        let rawIDs = defaults.stringArray(forKey: Self.syncProfilesKey) ?? []
        syncEnabledProfileIDs = Set(rawIDs.compactMap(UUID.init(uuidString:)))
        hasToken = AgentSyncKeychain.load() != nil
    }

    func isSyncEnabled(for profile: BrowserProfile) -> Bool {
        syncEnabledProfileIDs.contains(profile.id)
    }

    func setSyncEnabled(_ enabled: Bool, for profile: BrowserProfile) {
        if enabled {
            syncEnabledProfileIDs.insert(profile.id)
        } else {
            syncEnabledProfileIDs.remove(profile.id)
        }
    }

    /// アプリが前面で使われたことを記録する（鮮度判別の材料）。
    func noteAppActive() {
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastAppActiveKey)
    }

    private var lastAppActiveAt: Date {
        let raw = UserDefaults.standard.double(forKey: Self.lastAppActiveKey)
        return raw > 0 ? Date(timeIntervalSince1970: raw) : Date()
    }

    private func nextSeq() -> Int {
        let next = UserDefaults.standard.integer(forKey: Self.seqKey) + 1
        UserDefaults.standard.set(next, forKey: Self.seqKey)
        return next
    }

    static var appBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    }

    /// トークン期限が近い（7日以内）か、過ぎているか。
    var tokenExpiryWarning: String? {
        let trimmed = tokenExpiresAtText.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = TimeZone.current
        guard let expiry = formatter.date(from: trimmed) else {
            return "トークン期限の日付形式が読めません（yyyy-MM-ddで入力してください）。"
        }
        let days = Calendar.current.dateComponents([.day], from: Date(), to: expiry).day ?? 0
        if days < 0 { return "トークンの期限を過ぎています。新しいトークンを作って貼り直してください。" }
        if days <= 7 { return "トークンの期限まであと\(days)日です。" }
        return nil
    }

    var isConfigured: Bool {
        !owner.trimmingCharacters(in: .whitespaces).isEmpty
            && !repo.trimmingCharacters(in: .whitespaces).isEmpty
            && hasToken
    }

    func saveToken(_ token: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        AgentSyncKeychain.save(token: trimmed)
        hasToken = true
    }

    func deleteToken() {
        AgentSyncKeychain.delete()
        hasToken = false
    }

    /// 送信1回分の入力。送信中に新しい変化が来たら、終わった後に最新分をもう1回送る。
    private struct SyncArgs {
        var profiles: [BrowserProfile]
        var tabs: [BrowserTab]
        var selectedProfileID: UUID?
        var activeTabID: UUID?
        var boardEntries: [BoardEntry]
    }

    private var queuedArgs: SyncArgs?

    /// タブの変化などから呼ばれる遅延送信（連続変化を1回にまとめる）。
    /// 頻繁な送信は時刻付きの閲覧記録になるため、間隔は60秒とする。
    func scheduleSync(
        profiles: [BrowserProfile],
        tabs: [BrowserTab],
        selectedProfileID: UUID?,
        activeTabID: UUID?,
        boardEntries: [BoardEntry] = []
    ) {
        guard isEnabled, isConfigured else { return }
        pendingSyncTask?.cancel()
        pendingSyncTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 60_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.sync(
                profiles: profiles,
                tabs: tabs,
                selectedProfileID: selectedProfileID,
                activeTabID: activeTabID,
                boardEntries: boardEntries
            )
        }
    }

    func sync(
        profiles: [BrowserProfile],
        tabs: [BrowserTab],
        selectedProfileID: UUID?,
        activeTabID: UUID?,
        boardEntries: [BoardEntry] = []
    ) async {
        let args = SyncArgs(
            profiles: profiles,
            tabs: tabs,
            selectedProfileID: selectedProfileID,
            activeTabID: activeTabID,
            boardEntries: boardEntries
        )
        // 連携がオフのときは手動送信でも送らない（「オフで送信が止まる」を守る）。
        guard isEnabled else {
            lastError = "エージェント連携がオフのため送信しませんでした。送信するには上のトグルをオンにしてください。"
            return
        }
        // 送信中の同時実行はしない（同じファイルへの同時書き込みで競合するため）。
        // 代わりに最新分を覚えておき、終わったら1回だけ送り直す。
        guard !isSyncing else {
            queuedArgs = args
            return
        }
        guard isConfigured, let token = AgentSyncKeychain.load() else {
            lastError = AgentSyncError.notConfigured.errorDescription
            return
        }
        isSyncing = true
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let ownerName = owner.trimmingCharacters(in: .whitespaces)
            let repoName = repo.trimmingCharacters(in: .whitespaces)
            let activityPath = path.trimmingCharacters(in: .whitespaces)

            // 送信先がプライベートでなければ送らない（公開リポジトリへの誤送信防止）
            let isPrivate = try await Self.verifyPrivateRepo(
                owner: ownerName,
                repo: repoName,
                token: token
            )
            guard isPrivate else {
                throw AgentSyncError.repositoryNotPrivate
            }

            let payload = AgentSyncPayload.make(
                profiles: args.profiles,
                tabs: args.tabs,
                selectedProfileID: args.selectedProfileID,
                activeTabID: args.activeTabID,
                syncEnabledProfileIDs: syncEnabledProfileIDs,
                allowlistedHosts: AgentSyncPayload.parseAllowlist(allowlistText),
                seq: nextSeq(),
                appBuild: Self.appBuild,
                tokenExpiresAt: tokenExpiresAtText.trimmingCharacters(in: .whitespaces),
                lastAppActiveAt: lastAppActiveAt
            )
            try await Self.putFile(
                owner: ownerName,
                repo: repoName,
                path: activityPath,
                data: try encoder.encode(payload),
                token: token
            )

            // 共有ボードの鏡（アプリだけが書くファイル。既定はメタデータのみ）
            // 送信オフのプロファイルの項目は出さない
            let boardPayload = BoardSyncPayload.make(
                entries: args.boardEntries,
                profiles: args.profiles,
                syncEnabledProfileIDs: syncEnabledProfileIDs
            )
            try await Self.putFile(
                owner: ownerName,
                repo: repoName,
                path: Self.boardPath(fromActivityPath: activityPath),
                data: try encoder.encode(boardPayload),
                token: token
            )
            lastSyncAt = Date()
            lastBlockedCount = payload.blockedCount + boardPayload.blockedCount
            lastError = nil
        } catch let error as AgentSyncError {
            lastError = error.errorDescription
        } catch {
            lastError = AgentSyncError.network(error.localizedDescription).errorDescription
        }
        isSyncing = false
        if let next = queuedArgs {
            queuedArgs = nil
            await sync(
                profiles: next.profiles,
                tabs: next.tabs,
                selectedProfileID: next.selectedProfileID,
                activeTabID: next.activeTabID,
                boardEntries: next.boardEntries
            )
        }
    }

    /// activity.json と同じフォルダの board.json を共有ボードの鏡にする。
    nonisolated static func boardPath(fromActivityPath activityPath: String) -> String {
        let trimmed = activityPath.trimmingCharacters(in: .whitespaces)
        if let slash = trimmed.lastIndex(of: "/") {
            return String(trimmed[..<slash]) + "/board.json"
        }
        return "board.json"
    }

    /// sha のずれによる競合（409/422）だけ、shaを取り直して再試行する。
    nonisolated static func shouldRetry(statusCode: Int, attempt: Int) -> Bool {
        (statusCode == 409 || statusCode == 422) && attempt < 2
    }

    // MARK: - 送信先リポジトリの確認

    /// リポジトリ情報の応答から private かどうかを取り出す（テスト可能な純粋関数）。
    nonisolated static func isPrivateRepo(from data: Data) -> Bool? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return object["private"] as? Bool
    }

    /// 送信前に、対象リポジトリがプライベートであることを確認する。
    private static func verifyPrivateRepo(
        owner: String,
        repo: String,
        token: String
    ) async throws -> Bool {
        guard let url = URL(string: "https://api.github.com/repos/\(owner)/\(repo)") else {
            throw AgentSyncError.network("送信先URLを作れませんでした。")
        }
        let (data, response) = try await URLSession.shared.data(
            for: authorizedRequest(url: url, token: token)
        )
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw AgentSyncError.httpStatus(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        guard let isPrivate = isPrivateRepo(from: data) else {
            throw AgentSyncError.network("リポジトリの公開範囲を確認できませんでした。")
        }
        return isPrivate
    }

    // MARK: - GitHub Contents API

    private static func contentsURL(owner: String, repo: String, path: String) -> URL? {
        let encodedPath = path
            .split(separator: "/")
            .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
        return URL(string: "https://api.github.com/repos/\(owner)/\(repo)/contents/\(encodedPath)")
    }

    private static func authorizedRequest(url: URL, token: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        return request
    }

    private static func putFile(
        owner: String,
        repo: String,
        path: String,
        data: Data,
        token: String
    ) async throws {
        guard let url = contentsURL(owner: owner, repo: repo, path: path) else {
            throw AgentSyncError.network("送信先URLを作れませんでした。")
        }

        // sha のずれ（競合）では、shaを取り直して最大3回まで再試行する
        for attempt in 0...2 {
            // 既存ファイルの sha を取得（なければ新規作成）
            var sha: String?
            let (getData, getResponse) = try await URLSession.shared.data(
                for: authorizedRequest(url: url, token: token)
            )
            if let http = getResponse as? HTTPURLResponse {
                if http.statusCode == 200,
                   let object = try? JSONSerialization.jsonObject(with: getData) as? [String: Any] {
                    sha = object["sha"] as? String
                } else if http.statusCode != 404 {
                    throw AgentSyncError.httpStatus(
                        http.statusCode,
                        String(data: getData, encoding: .utf8) ?? ""
                    )
                }
            }

            var body: [String: Any] = [
                "message": "Browser Hub activity update",
                "content": data.base64EncodedString()
            ]
            if let sha { body["sha"] = sha }

            var putRequest = authorizedRequest(url: url, token: token)
            putRequest.httpMethod = "PUT"
            putRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
            putRequest.httpBody = try JSONSerialization.data(withJSONObject: body)

            let (putData, putResponse) = try await URLSession.shared.data(for: putRequest)
            if let http = putResponse as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                if shouldRetry(statusCode: http.statusCode, attempt: attempt) {
                    continue
                }
                throw AgentSyncError.httpStatus(
                    http.statusCode,
                    String(data: putData, encoding: .utf8) ?? ""
                )
            }
            return
        }
        throw AgentSyncError.network("競合のため送信できませんでした。")
    }
}

// MARK: - 設定画面

struct AgentSyncSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var syncStore: AgentSyncStore
    @ObservedObject var profileStore: ProfileStore
    @ObservedObject var tabStore: TabStore
    @ObservedObject var boardStore: BoardStore

    @State private var tokenInput = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("連携") {
                    Toggle("エージェント連携を有効にする", isOn: $syncStore.isEnabled)
                    Text("相互共有の本体はアプリ内の共有ボードです。この連携は、送信を有効にしたプロファイルの状況と共有ボードのメタデータをプライベートGitHubリポジトリへ写し、端末の外のAIエージェントが読めるようにするものです。現在は片方向で、エージェントからの指示は取り込みません。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("Cookie・パスワード・ページ本文・画面画像は送りません。タブはホスト名だけを送り、タイトルとパスは下の許可ホストに登録したものだけ送ります。URLのクエリ文字列は送りません。共有ボードは各項目の1行目（件名）と種類・時刻を送り、2行目以降は「外部共有可」にした項目だけ送ります。秘密情報らしい文字列が混ざった項目は落として送ります。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("送信するプロファイル") {
                    ForEach(profileStore.profiles) { profile in
                        Toggle(isOn: Binding(
                            get: { syncStore.isSyncEnabled(for: profile) },
                            set: { syncStore.setSyncEnabled($0, for: profile) }
                        )) {
                            HStack(spacing: 8) {
                                Circle().fill(profile.color).frame(width: 10, height: 10)
                                Text(profile.name)
                            }
                        }
                    }
                    Text("オフのプロファイルは鏡に一切出ません。新しく作ったプロファイルはオフから始まります。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("タイトルとパスまで送るホスト（許可ホスト）") {
                    TextField("例: chatgpt.com, claude.ai", text: $syncStore.allowlistText, axis: .vertical)
                        .lineLimit(1...3)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Text("ここに書いたホスト（サブドメイン含む）のタブだけ、タイトルとパスも送ります。空のときは全タブがホスト名だけになります。パスには文書IDなどが含まれ得るため、必要なホストだけ登録してください。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("送信先（プライベートリポジトリ）") {
                    TextField("所有者（例: ALLSUNDAY1122）", text: $syncStore.owner)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("リポジトリ名", text: $syncStore.repo)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("ファイルパス", text: $syncStore.path)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Text("送信のたびに、リポジトリがプライベートであることを確認します。公開リポジトリには送りません。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("トークン") {
                    if syncStore.hasToken {
                        Label("保存済み", systemImage: "checkmark.circle")
                            .foregroundStyle(.green)
                        Button("トークンを削除", role: .destructive) {
                            syncStore.deleteToken()
                        }
                    } else {
                        SecureField("Fine-grained token", text: $tokenInput)
                        Button("トークンを保存") {
                            syncStore.saveToken(tokenInput)
                            tokenInput = ""
                        }
                        .disabled(tokenInput.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    TextField("トークンの期限（yyyy-MM-dd、任意）", text: $syncStore.tokenExpiresAtText)
                        .keyboardType(.numbersAndPunctuation)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    if let warning = syncStore.tokenExpiryWarning {
                        Text(warning)
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    Text("GitHubで対象リポジトリ1件のみ・Contents: Read and write のみに絞った Fine-grained token を作って貼ってください。期限は90日程度を推奨します。トークンはこの端末のKeychainにだけ保存され、ログには出しません。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("止め方：この画面で連携をオフにするか、トークンを削除してください。端末が手元にないときは、GitHubの Settings → Developer settings → Fine-grained tokens で対象トークンを Revoke すれば、即座に書き込めなくなります。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("送信") {
                    Button {
                        Task {
                            await syncStore.sync(
                                profiles: profileStore.profiles,
                                tabs: tabStore.tabs,
                                selectedProfileID: tabStore.selectedProfileID,
                                activeTabID: tabStore.activeTabID,
                                boardEntries: boardStore.entries
                            )
                        }
                    } label: {
                        if syncStore.isSyncing {
                            HStack(spacing: 8) {
                                ProgressView()
                                Text("送信中")
                            }
                        } else {
                            Text("今すぐ送信")
                        }
                    }
                    .disabled(!syncStore.isEnabled || !syncStore.isConfigured || syncStore.isSyncing)

                    if let lastSyncAt = syncStore.lastSyncAt {
                        Text("最終送信: \(lastSyncAt.formatted(date: .abbreviated, time: .standard))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if let lastBlockedCount = syncStore.lastBlockedCount, lastBlockedCount > 0 {
                        Text("直近の送信で、秘密情報検査により\(lastBlockedCount)項目を落としました。")
                            .font(.footnote)
                            .foregroundStyle(.orange)
                    }
                    if let lastError = syncStore.lastError {
                        Text(lastError)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("エージェント連携")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
    }
}

#endif // !PUBLIC_BUILD
