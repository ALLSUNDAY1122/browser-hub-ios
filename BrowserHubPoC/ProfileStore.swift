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

    private var isLoading = false

    init() {
        isLoading = true
        let hasSaved = BrowserHubShared.defaults.data(forKey: BrowserHubShared.profilesKey) != nil
        profiles = BrowserHubShared.loadProfiles()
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

    func setColor(_ profile: BrowserProfile, colorName: String) {
        guard BrowserProfile.colorNames.contains(colorName),
              let index = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
        profiles[index].colorName = colorName
    }

    /// プロファイルを削除し、そのデータストア（Cookie・ログイン状態）も消す。
    /// 最後の1件は削除できない。
    func delete(_ profile: BrowserProfile) {
        guard profiles.count > 1 else { return }
        profiles.removeAll(where: { $0.id == profile.id })
        let identifier = profile.dataStoreIdentifier
        Task {
            try? await WKWebsiteDataStore.remove(forIdentifier: identifier)
        }
    }

    /// プロファイルのログイン状態だけを消す（プロファイル自体は残す）。
    func clearData(of profile: BrowserProfile) {
        let store = WKWebsiteDataStore(forIdentifier: profile.dataStoreIdentifier)
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        store.removeData(ofTypes: types, modifiedSince: .distantPast) {}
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
