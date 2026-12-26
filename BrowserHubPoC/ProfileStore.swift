import Foundation
import SwiftUI
import WebKit

/// v2: ブラウザプロファイルの管理。
/// プロファイルごとに WKWebsiteDataStore(forIdentifier:) を分けることで、
/// Cookie・localStorage・ログイン状態が完全に分離される。
/// データストアは永続化されるため、アプリを再起動してもログイン状態は残る。
@MainActor
final class ProfileStore: ObservableObject {
    @Published var profiles: [BrowserProfile] = [] {
        didSet {
            guard !isLoading else { return }
            BrowserHubShared.saveProfiles(profiles)
        }
    }

    /// プロファイルをまとめるフォルダ（表示上の分類のみ）。
    @Published var folders: [ProfileFolder] = [] {
        didSet {
            guard !isLoading else { return }
            BrowserHubShared.saveProfileFolders(folders)
        }
    }

    private var isLoading = false

    init() {
        isLoading = true
        let hasSaved = BrowserHubShared.defaults.data(forKey: BrowserHubShared.profilesKey) != nil
        profiles = BrowserHubShared.loadProfiles()
        folders = BrowserHubShared.loadProfileFolders()
        isLoading = false
        if !hasSaved {
            // 初回は既定プロファイルのUUIDを固定するため即保存する
            BrowserHubShared.saveProfiles(profiles)
        }
    }

    func profile(for id: UUID?) -> BrowserProfile? {
        guard let id else { return nil }
        return profiles.first(where: { $0.id == id })
    }

    func add(name: String, colorName: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        profiles.append(BrowserProfile(name: trimmed, colorName: colorName))
    }

    func rename(_ profile: BrowserProfile, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
        profiles[index].name = trimmed
    }

    // MARK: - フォルダ

    func profiles(in folder: ProfileFolder) -> [BrowserProfile] {
        ProfileGrouping.profiles(profiles, in: folder)
    }

    var ungroupedProfiles: [BrowserProfile] {
        ProfileGrouping.ungrouped(profiles, folders: folders)
    }

    func addFolder(name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        folders.append(ProfileFolder(name: trimmed))
    }

    func renameFolder(_ folder: ProfileFolder, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = folders.firstIndex(where: { $0.id == folder.id }) else { return }
        folders[index].name = trimmed
    }

    /// フォルダだけを削除する。中身のプロファイルはフォルダなしに戻り、残る。
    func deleteFolder(_ folder: ProfileFolder) {
        for index in profiles.indices where profiles[index].folderID == folder.id {
            profiles[index].folderID = nil
        }
        folders.removeAll(where: { $0.id == folder.id })
    }

    func toggleFolderCollapsed(_ folder: ProfileFolder) {
        guard let index = folders.firstIndex(where: { $0.id == folder.id }) else { return }
        folders[index].isCollapsed.toggle()
    }

    /// プロファイルをフォルダへ移す（nil でフォルダから出す）。
    /// ログイン状態・タブ・履歴には影響しない。
    func move(_ profile: BrowserProfile, toFolder folderID: UUID?) {
        guard let index = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
        if let folderID, !folders.contains(where: { $0.id == folderID }) { return }
        profiles[index].folderID = folderID
    }

    func setColor(_ profile: BrowserProfile, colorName: String) {
        guard BrowserProfile.colorNames.contains(colorName),
              let index = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
        profiles[index].colorName = colorName
    }

    /// 削除・消去の失敗を画面へ伝えるためのメッセージ（成功時は nil）。
    @Published var operationError: String?

    /// プロファイルを削除し、そのデータストア（Cookie・ログイン状態）も消す。
    /// 最後の1件は削除できない。
    /// データストアの消去が確認できるまでプロファイルは一覧に残す。
    /// （先に一覧から消すと、消去に失敗したときにログイン情報だけが
    ///  孤児として残り、再試行の手がかりも失われるため）
    /// 呼び出し側は先にそのプロファイルのタブ（WebView）をすべて閉じること。
    /// WebViewが生きている間は remove(forIdentifier:) が「使用中」で失敗する。
    func delete(_ profile: BrowserProfile) async {
        guard profiles.count > 1 else { return }
        operationError = nil
        let identifier = profile.dataStoreIdentifier
        let removed = await Self.removeDataStore(identifier: identifier)
        if removed {
            profiles.removeAll(where: { $0.id == profile.id })
        } else {
            operationError = "「\(profile.name)」のログイン情報の消去を確認できませんでした。プロファイルは残しています。もう一度削除を試してください。"
        }
    }

    /// プロファイルのログイン状態だけを消す（プロファイル自体は残す）。
    /// 消去の完了を待ってから戻る。呼び出し側は先にタブを閉じること。
    func clearData(of profile: BrowserProfile) async {
        operationError = nil
        let store = WKWebsiteDataStore(forIdentifier: profile.dataStoreIdentifier)
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        await withCheckedContinuation { continuation in
            store.removeData(ofTypes: types, modifiedSince: .distantPast) {
                continuation.resume()
            }
        }
    }

    /// データストアを空にしてから削除し、識別子一覧から消えたことを確認する。
    /// 使用中エラーに備えて間隔をあけて再試行する。
    private static func removeDataStore(identifier: UUID) async -> Bool {
        // まず中身を空にする（削除そのものが失敗してもログイン情報は残らない）。
        // ストアのオブジェクトが生きていると remove が「使用中」で失敗するため、
        // 空にする処理は別関数に分け、戻った時点で参照を切ってから削除する。
        await emptyDataStore(identifier: identifier)
        for attempt in 1...5 {
            do {
                try await WKWebsiteDataStore.remove(forIdentifier: identifier)
            } catch {
                // 使用中など。少し待って再試行する
            }
            if await !dataStoreExists(identifier: identifier) {
                return true
            }
            if attempt < 5 {
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
        }
        return await !dataStoreExists(identifier: identifier)
    }

    private static func emptyDataStore(identifier: UUID) async {
        let store = WKWebsiteDataStore(forIdentifier: identifier)
        await withCheckedContinuation { continuation in
            store.removeData(
                ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(),
                modifiedSince: .distantPast
            ) {
                continuation.resume()
            }
        }
    }

    private static func dataStoreExists(identifier: UUID) async -> Bool {
        await withCheckedContinuation { continuation in
            WKWebsiteDataStore.fetchAllDataStoreIdentifiers { identifiers in
                continuation.resume(returning: identifiers.contains(identifier))
            }
        }
    }
}

extension BrowserProfile {
    var color: Color {
        switch colorName {
        case "orange": return .orange
        case "green": return .green
        case "purple": return .purple
        case "pink": return .pink
        case "gray": return .gray
        default: return .blue
        }
    }
}
