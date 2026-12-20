import Foundation
import SwiftUI

/// 閲覧履歴1件。履歴はプロファイルごとに分けて記録する
/// （別プロファイルの閲覧が混ざらないようにするため）。
struct HistoryEntry: Identifiable, Codable, Equatable {
    var id = UUID()
    var profileID: UUID
    var urlString: String
    var title: String
    var visitedAt: Date

    var url: URL? { URLConversion.normalizedURL(from: urlString) }
    var displayTitle: String { title.isEmpty ? urlString : title }
    var host: String { url?.host ?? urlString }
}

/// プロファイルごとの閲覧履歴。
/// - ナビゲーション完了時に記録する（TabStore 経由）。
/// - 同じプロファイルで同じURLを再訪問したら、件数を増やさず日時（とタイトル）を更新する。
/// - プロファイルあたり上限500件。超えた分は古い順に消す。
/// - 保存先は App Group の UserDefaults（既存ストアと同じ方式）。
@MainActor
final class HistoryStore: ObservableObject {
    @Published var entries: [HistoryEntry] = [] {
        didSet {
            guard !isLoading else { return }
            defaults.set(Self.encode(entries), forKey: Self.storageKey)
        }
    }

    static let maxPerProfile = 500
    private static let storageKey = "browserHub.history.v1"

    private let defaults: UserDefaults
    private var isLoading = false

    init(defaults: UserDefaults = BrowserHubShared.defaults) {
        self.defaults = defaults
        isLoading = true
        entries = Self.decode(defaults.data(forKey: Self.storageKey))
        isLoading = false
    }

    // MARK: - 記録

    func record(profileID: UUID, url: URL, title: String?, now: Date = Date()) {
        entries = Self.applyingRecord(
            to: entries,
            profileID: profileID,
            url: url,
            title: title,
            now: now,
            maxPerProfile: Self.maxPerProfile
        )
    }

    /// 記録の純粋関数（テスト可能）。
    /// HTTP/HTTPS 以外と審査用デモ（example.invalid）は記録しない。
    nonisolated static func applyingRecord(
        to entries: [HistoryEntry],
        profileID: UUID,
        url: URL,
        title: String?,
        now: Date,
        maxPerProfile: Int
    ) -> [HistoryEntry] {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            return entries
        }
        guard url.host?.lowercased() != "example.invalid" else {
            return entries
        }
        let urlString = url.absoluteString
        let cleanTitle = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var result = entries
        if let index = result.firstIndex(where: { $0.profileID == profileID && $0.urlString == urlString }) {
            result[index].visitedAt = now
            if !cleanTitle.isEmpty {
                result[index].title = cleanTitle
            }
        } else {
            result.append(
                HistoryEntry(profileID: profileID, urlString: urlString, title: cleanTitle, visitedAt: now)
            )
        }
        // プロファイルあたりの上限を超えたら古い順に消す
        let profileEntries = result
            .filter { $0.profileID == profileID }
            .sorted { $0.visitedAt > $1.visitedAt }
        if profileEntries.count > maxPerProfile {
            let keepIDs = Set(profileEntries.prefix(maxPerProfile).map(\.id))
            result.removeAll { $0.profileID == profileID && !keepIDs.contains($0.id) }
        }
        return result
    }

    // MARK: - 参照・削除

    /// プロファイルの履歴（新しい順）。
    func entries(for profileID: UUID) -> [HistoryEntry] {
        entries
            .filter { $0.profileID == profileID }
            .sorted { $0.visitedAt > $1.visitedAt }
    }

    /// タイトルとURLで絞り込む（大文字小文字を区別しない）。
    func search(profileID: UUID, query: String) -> [HistoryEntry] {
        Self.filtered(entries(for: profileID), query: query)
    }

    nonisolated static func filtered(_ entries: [HistoryEntry], query: String) -> [HistoryEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return entries }
        return entries.filter { entry in
            entry.title.localizedCaseInsensitiveContains(trimmed)
                || entry.urlString.localizedCaseInsensitiveContains(trimmed)
        }
    }

    func delete(_ entry: HistoryEntry) {
        entries.removeAll(where: { $0.id == entry.id })
    }

    func deleteAll(for profileID: UUID) {
        entries.removeAll(where: { $0.profileID == profileID })
    }

    // MARK: - 永続化（テスト可能な純粋関数）

    nonisolated static func encode(_ entries: [HistoryEntry]) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(entries)
    }

    nonisolated static func decode(_ data: Data?) -> [HistoryEntry] {
        guard let data else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([HistoryEntry].self, from: data)) ?? []
    }
}

// MARK: - 履歴画面

/// プロファイル別の閲覧履歴。検索・スワイプ削除・全削除ができる。
/// 行をタップすると、そのプロファイルのタブで開く。
struct HistoryView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var historyStore: HistoryStore
    @ObservedObject var profileStore: ProfileStore
    @ObservedObject var tabStore: TabStore
    let initialProfileID: UUID

    @State private var profileID: UUID?
    @State private var searchText = ""
    @State private var showDeleteAllConfirm = false

    private var currentProfile: BrowserProfile? {
        profileStore.profile(for: profileID) ?? profileStore.profile(for: initialProfileID)
            ?? profileStore.profiles.first
    }

    private var visibleEntries: [HistoryEntry] {
        guard let profile = currentProfile else { return [] }
        return historyStore.search(profileID: profile.id, query: searchText)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("プロファイル", selection: $profileID) {
                        ForEach(profileStore.profiles) { profile in
                            Text(profile.name).tag(Optional(profile.id))
                        }
                    }
                    if let profile = currentProfile {
                        Text("\(profile.name)の履歴 \(historyStore.entries(for: profile.id).count)件")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    if visibleEntries.isEmpty {
                        Text(searchText.trimmingCharacters(in: .whitespaces).isEmpty
                            ? "まだ履歴がありません"
                            : "一致する履歴がありません")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(visibleEntries) { entry in
                        Button {
                            open(entry)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.displayTitle)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(entry.urlString)
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Text(ActivitySummary.relativeTimeText(from: entry.visitedAt, to: Date()))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            Button("削除", role: .destructive) {
                                historyStore.delete(entry)
                            }
                        }
                    }
                }
            }
            .searchable(text: $searchText, prompt: "タイトル・URLで検索")
            .navigationTitle("履歴")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("すべて削除", role: .destructive) {
                        showDeleteAllConfirm = true
                    }
                    .disabled(currentProfile.map { historyStore.entries(for: $0.id).isEmpty } ?? true)
                }
            }
            .confirmationDialog(
                "「\(currentProfile?.name ?? "")」の履歴をすべて削除しますか？",
                isPresented: $showDeleteAllConfirm,
                titleVisibility: .visible
            ) {
                Button("すべて削除", role: .destructive) {
                    if let profile = currentProfile {
                        historyStore.deleteAll(for: profile.id)
                    }
                }
                Button("キャンセル", role: .cancel) {}
            } message: {
                Text("このプロファイルの閲覧履歴だけを消します。ログイン状態や他のプロファイルの履歴には影響しません。")
            }
            .onAppear {
                if profileID == nil {
                    profileID = initialProfileID
                }
            }
        }
    }

    private func open(_ entry: HistoryEntry) {
        dismiss()
        // シートを閉じてからタブを開く（全画面カバーとの表示競合を避ける）
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            tabStore.openOrActivate(
                profileID: entry.profileID,
                urlString: entry.urlString,
                title: entry.title
            )
        }
    }
}
