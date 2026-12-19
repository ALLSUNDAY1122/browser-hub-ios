import Foundation
import Security
import SwiftUI

// MARK: - エージェント連携（全プロファイルの状況をエージェントが読める場所へ）
//
// 目的: 浩平がスクリーンショットを撮らなくても、AIエージェント側が
// 「どのプロファイルで何を開いているか」を自分で確認できるようにする。
// 方式: プライベートGitHubリポジトリの1ファイルへ活動サマリーJSONを書き込む。
// エージェントは既存のGitHub連携でそのファイルを読む。
//
// 送るもの: プロファイル名・色、タブのタイトル（80文字まで）・ホスト名・
// パス（クエリとフラグメントは除く）・更新時刻・表示中かどうか。
// 送らないもの: Cookie、パスワード、ページ本文、スナップショット画像、
// URLのクエリ文字列（トークン等が混ざり得るため）。
//
// トークンは Fine-grained personal access token を想定し、
// 対象リポジトリ1件・Contents: Read and write のみに絞る。
// 保存先は Keychain。連携は初期状態で無効。

/// 送信する活動サマリー（JSON化される）
struct AgentSyncPayload: Codable, Equatable {
    struct TabInfo: Codable, Equatable {
        var title: String
        var host: String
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

    var generatedAt: String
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

    static func make(
        profiles: [BrowserProfile],
        tabs: [BrowserTab],
        selectedProfileID: UUID?,
        activeTabID: UUID?,
        now: Date = Date()
    ) -> AgentSyncPayload {
        let formatter = ISO8601DateFormatter()
        let profileInfos = profiles.map { profile in
            ProfileInfo(
                name: profile.name,
                colorName: profile.colorName,
                isSelected: profile.id == selectedProfileID,
                tabs: tabs
                    .filter { $0.profileID == profile.id }
                    .sorted { $0.updatedAt > $1.updatedAt }
                    .map { tab in
                        let hostPath = sanitizedHostAndPath(from: tab.urlString)
                        return TabInfo(
                            title: sanitizedTitle(tab.displayTitle),
                            host: hostPath.host,
                            path: hostPath.path,
                            updatedAt: formatter.string(from: tab.updatedAt),
                            isActive: tab.id == activeTabID
                        )
                    }
            )
        }
        return AgentSyncPayload(
            generatedAt: formatter.string(from: now),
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
    case httpStatus(Int, String)
    case network(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "送信先（所有者・リポジトリ）とトークンが未設定です。"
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
    @Published var lastSyncAt: Date?
    @Published var lastError: String?
    @Published var isSyncing = false
    @Published var hasToken: Bool

    private static let enabledKey = "browserHub.agentSync.enabled"
    private static let ownerKey = "browserHub.agentSync.owner"
    private static let repoKey = "browserHub.agentSync.repo"
    private static let pathKey = "browserHub.agentSync.path"

    private var pendingSyncTask: Task<Void, Never>?

    init() {
        let defaults = UserDefaults.standard
        isEnabled = defaults.bool(forKey: Self.enabledKey)
        owner = defaults.string(forKey: Self.ownerKey) ?? ""
        repo = defaults.string(forKey: Self.repoKey) ?? ""
        path = defaults.string(forKey: Self.pathKey) ?? "browser-hub/activity.json"
        hasToken = AgentSyncKeychain.load() != nil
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

    /// タブの変化などから呼ばれる遅延送信（短時間の連続変化を1回にまとめる）。
    func scheduleSync(
        profiles: [BrowserProfile],
        tabs: [BrowserTab],
        selectedProfileID: UUID?,
        activeTabID: UUID?
    ) {
        guard isEnabled, isConfigured else { return }
        pendingSyncTask?.cancel()
        pendingSyncTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.sync(
                profiles: profiles,
                tabs: tabs,
                selectedProfileID: selectedProfileID,
                activeTabID: activeTabID
            )
        }
    }

    func sync(
        profiles: [BrowserProfile],
        tabs: [BrowserTab],
        selectedProfileID: UUID?,
        activeTabID: UUID?
    ) async {
        guard isConfigured, let token = AgentSyncKeychain.load() else {
            lastError = AgentSyncError.notConfigured.errorDescription
            return
        }
        isSyncing = true
        defer { isSyncing = false }
        do {
            let payload = AgentSyncPayload.make(
                profiles: profiles,
                tabs: tabs,
                selectedProfileID: selectedProfileID,
                activeTabID: activeTabID
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(payload)
            try await Self.putFile(
                owner: owner.trimmingCharacters(in: .whitespaces),
                repo: repo.trimmingCharacters(in: .whitespaces),
                path: path.trimmingCharacters(in: .whitespaces),
                data: data,
                token: token
            )
            lastSyncAt = Date()
            lastError = nil
        } catch let error as AgentSyncError {
            lastError = error.errorDescription
        } catch {
            lastError = AgentSyncError.network(error.localizedDescription).errorDescription
        }
    }

    // MARK: - GitHub Contents API

    private static func putFile(
        owner: String,
        repo: String,
        path: String,
        data: Data,
        token: String
    ) async throws {
        let encodedPath = path
            .split(separator: "/")
            .map { $0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String($0) }
            .joined(separator: "/")
        guard let url = URL(string: "https://api.github.com/repos/\(owner)/\(repo)/contents/\(encodedPath)") else {
            throw AgentSyncError.network("送信先URLを作れませんでした。")
        }

        // 既存ファイルの sha を取得（なければ新規作成）
        var sha: String?
        var getRequest = URLRequest(url: url)
        getRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        getRequest.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        getRequest.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        let (getData, getResponse) = try await URLSession.shared.data(for: getRequest)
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

        var putRequest = URLRequest(url: url)
        putRequest.httpMethod = "PUT"
        putRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        putRequest.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        putRequest.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        putRequest.setValue("application/json", forHTTPHeaderField: "Content-Type")
        putRequest.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (putData, putResponse) = try await URLSession.shared.data(for: putRequest)
        if let http = putResponse as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw AgentSyncError.httpStatus(
                http.statusCode,
                String(data: putData, encoding: .utf8) ?? ""
            )
        }
    }
}

// MARK: - 設定画面

struct AgentSyncSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var syncStore: AgentSyncStore
    @ObservedObject var profileStore: ProfileStore
    @ObservedObject var tabStore: TabStore

    @State private var tokenInput = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("連携") {
                    Toggle("エージェント連携を有効にする", isOn: $syncStore.isEnabled)
                    Text("全プロファイルの状況（プロファイル名、タブのタイトル・ホスト名・更新時刻）を、プライベートGitHubリポジトリのファイルへ自動で書き込みます。AIエージェントがそのファイルを読んで状況を確認します。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("Cookie・パスワード・ページ本文・画面画像は送りません。URLのクエリ文字列も送りません。")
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
                    Text("GitHubで対象リポジトリ1件のみ・Contents: Read and write のみに絞った Fine-grained token を作って貼ってください。トークンはこの端末のKeychainにだけ保存されます。")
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
                                activeTabID: tabStore.activeTabID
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
                    .disabled(!syncStore.isConfigured || syncStore.isSyncing)

                    if let lastSyncAt = syncStore.lastSyncAt {
                        Text("最終送信: \(lastSyncAt.formatted(date: .abbreviated, time: .standard))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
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
