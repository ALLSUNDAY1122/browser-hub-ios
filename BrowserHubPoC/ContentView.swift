import SwiftUI

/// v2 ホーム画面。
/// プロファイルごとにCookie・ログイン状態を分離した内蔵ブラウザが主役。
/// 外部ブラウザ起動（v1のPoC-A）はブックマークとブラウザ画面のメニューに残す。
struct ContentView: View {
    @ObservedObject var store: BookmarkStore
    @ObservedObject var profileStore: ProfileStore
    @ObservedObject var tabStore: TabStore
    @Environment(\.scenePhase) private var scenePhase

    @State private var newTabURLText = ""
    @State private var showBrowser = false
    @State private var showAddBookmark = false
    @State private var showAddProfile = false
    @State private var showActivity = false
    @State private var renamingProfile: BrowserProfile?

    private let presetURLs: [(String, String)] = [
        ("Google", "https://www.google.com/"),
        ("ChatGPT", "https://chatgpt.com/"),
        ("YouTube", "https://www.youtube.com/"),
        ("X", "https://x.com/"),
        ("GitHub", "https://github.com/"),
        ("Notion", "https://www.notion.so/")
    ]

    private var selectedProfile: BrowserProfile {
        profileStore.profile(for: tabStore.selectedProfileID) ?? profileStore.profiles.first
            ?? BrowserProfile(name: "個人", colorName: "blue")
    }

    var body: some View {
        NavigationStack {
            List {
                profileSection
                newTabSection
                tabSection
                bookmarkSection
                logSection
            }
            .navigationTitle("Browser Hub")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        showActivity = true
                    } label: {
                        Label("全プロファイルの状況", systemImage: "eye")
                    }
                }
                ToolbarItem(placement: .primaryAction) { EditButton() }
            }
            .sheet(isPresented: $showAddBookmark) {
                AddBookmarkView(store: store, profileStore: profileStore, initialProfileID: selectedProfile.id)
            }
            .sheet(isPresented: $showAddProfile) {
                AddProfileView(profileStore: profileStore)
            }
            .sheet(isPresented: $showActivity) {
                ActivityView(tabStore: tabStore, profileStore: profileStore)
            }
            .sheet(item: $renamingProfile) { profile in
                RenameProfileView(profileStore: profileStore, profile: profile)
            }
            .fullScreenCover(isPresented: $showBrowser) {
                if let tab = tabStore.tab(for: tabStore.activeTabID),
                   let profile = profileStore.profile(for: tab.profileID) {
                    BrowserScreen(
                        tabStore: tabStore,
                        bookmarkStore: store,
                        profileStore: profileStore,
                        tab: tab,
                        profile: profile
                    ) {
                        showBrowser = false
                    }
                    // タブ切替で画面状態（アドレスバー等）を作り直す
                    .id(tab.id)
                }
            }
            .onChange(of: tabStore.activeTabID) { _, newValue in
                showBrowser = newValue != nil
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    store.reload()
                }
            }
            .onAppear {
                if profileStore.profile(for: tabStore.selectedProfileID) == nil {
                    tabStore.selectedProfileID = profileStore.profiles.first?.id
                }
            }
        }
    }

    // MARK: - プロファイル

    private var profileSection: some View {
        Section("プロファイル（ログイン状態はプロファイルごとに分離）") {
            ForEach(profileStore.profiles) { profile in
                profileRow(profile)
            }
            Button {
                showAddProfile = true
            } label: {
                Label("プロファイルを追加", systemImage: "plus")
            }
            Text("プロファイルを切り替えると、Cookieとログイン状態も切り替わります。別アカウントでログインしても、元のプロファイルのログインは残ります。名前の変更は各行の「…」からできます。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func profileRow(_ profile: BrowserProfile) -> some View {
        let isSelected = profile.id == selectedProfile.id
        let tabs = tabStore.tabs(for: profile.id)
        let lastActivity = tabs.map(\.updatedAt).max()
        return HStack(spacing: 10) {
            Button {
                tabStore.selectedProfileID = profile.id
                tabStore.log("プロファイル切替: \(profile.name)")
            } label: {
                HStack(spacing: 8) {
                    Circle().fill(profile.color).frame(width: 12, height: 12)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(profile.name)
                            .foregroundStyle(.primary)
                            .fontWeight(isSelected ? .bold : .regular)
                        Text("タブ\(tabs.count)件" + (lastActivity.map {
                            "・最終更新 \(ActivitySummary.relativeTimeText(from: $0, to: Date()))"
                        } ?? ""))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if isSelected {
                        Image(systemName: "checkmark")
                            .foregroundStyle(profile.color)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                Button {
                    renamingProfile = profile
                } label: {
                    Label("名前を変更", systemImage: "pencil")
                }
                Button {
                    // 生きているWebViewがCookieを書き戻さないよう、先にタブを閉じる
                    tabStore.closeAllTabs(of: profile.id)
                    profileStore.clearData(of: profile)
                    tabStore.log("ログイン状態を消去: \(profile.name)")
                } label: {
                    Label("ログイン状態を消す", systemImage: "eraser")
                }
                Button(role: .destructive) {
                    tabStore.closeAllTabs(of: profile.id)
                    profileStore.delete(profile)
                    if tabStore.selectedProfileID == profile.id {
                        tabStore.selectedProfileID = profileStore.profiles.first?.id
                    }
                } label: {
                    Label("プロファイルを削除", systemImage: "trash")
                }
                .disabled(profileStore.profiles.count <= 1)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - 新規タブ

    private var newTabSection: some View {
        Section("\(selectedProfile.name)で開く") {
            HStack {
                TextField("URLまたは検索語", text: $newTabURLText)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .onSubmit { openNewTab(from: newTabURLText) }
                Button("開く") { openNewTab(from: newTabURLText) }
                    .disabled(newTabURLText.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(presetURLs, id: \.1) { preset in
                        Button(preset.0) {
                            tabStore.openOrActivate(
                                profileID: selectedProfile.id,
                                urlString: preset.1,
                                title: preset.0
                            )
                        }
                        .font(.subheadline)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.secondary.opacity(0.10), in: Capsule())
                    }
                }
            }
        }
    }

    private func openNewTab(from text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let looksLikeURL = trimmed.contains(".") && !trimmed.contains(" ")
        let urlString: String
        if looksLikeURL {
            urlString = trimmed
        } else {
            var components = URLComponents()
            components.scheme = "https"
            components.host = "www.google.com"
            components.path = "/search"
            components.queryItems = [URLQueryItem(name: "q", value: trimmed)]
            urlString = components.url?.absoluteString ?? trimmed
        }
        tabStore.openOrActivate(profileID: selectedProfile.id, urlString: urlString)
        newTabURLText = ""
    }

    // MARK: - タブ

    private var tabSection: some View {
        Section("\(selectedProfile.name)のタブ") {
            let tabs = tabStore.tabs(for: selectedProfile.id)
            if tabs.isEmpty {
                Text("タブがありません")
                    .foregroundStyle(.secondary)
            }
            ForEach(tabs) { tab in
                HStack {
                    Button {
                        tabStore.activate(tab)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tab.displayTitle)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(tab.urlString)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    Button {
                        tabStore.close(tab)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - ブックマーク

    private var bookmarkSection: some View {
        Section("ブックマーク") {
            Button("ブックマークを追加") {
                showAddBookmark = true
            }
            if store.bookmarks.isEmpty {
                Text("まだ登録がありません")
                    .foregroundStyle(.secondary)
            }
            ForEach(store.bookmarks) { bookmark in
                bookmarkRow(bookmark)
            }
            .onDelete(perform: store.delete)
            .onMove(perform: store.move)
        }
    }

    private func bookmarkRow(_ bookmark: Bookmark) -> some View {
        let profile = profileStore.profile(for: bookmark.profileID) ?? selectedProfile
        return Button {
            tabStore.openOrActivate(
                profileID: profile.id,
                urlString: bookmark.urlString,
                title: bookmark.title
            )
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(bookmark.title)
                    .foregroundStyle(.primary)
                HStack(spacing: 4) {
                    Circle().fill(profile.color).frame(width: 8, height: 8)
                    Text(profile.name)
                    if !bookmark.folder.isEmpty {
                        Text("/ \(bookmark.folder)")
                    }
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                Text(bookmark.urlString)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .contextMenu {
            Menu("外部ブラウザで開く") {
                ForEach(TargetBrowser.allCases) { browser in
                    Button(browser.rawValue) {
                        openExternally(bookmark, in: browser)
                    }
                }
            }
            Menu("プロファイルを変更") {
                ForEach(profileStore.profiles) { profile in
                    Button(profile.name) {
                        store.setProfile(profile.id, for: bookmark)
                    }
                }
            }
            Button(role: .destructive) {
                store.delete(bookmark)
            } label: {
                Label("削除", systemImage: "trash")
            }
        }
    }

    private func openExternally(_ bookmark: Bookmark, in browser: TargetBrowser) {
        guard let url = bookmark.url else { return }
        BrowserLauncher.open(url, in: browser) { success in
            DispatchQueue.main.async {
                tabStore.log("外部起動 \(browser.rawValue): \(success ? "成功" : "失敗") \(url.absoluteString)")
            }
        }
    }

    // MARK: - 検証ログ

    private var logSection: some View {
        Section("検証ログ") {
            if tabStore.logs.isEmpty {
                Text("まだログがありません")
                    .foregroundStyle(.secondary)
            }
            ForEach(tabStore.logs) { entry in
                Text(entry.summaryLine)
                    .font(.system(.caption, design: .monospaced))
            }
            if !tabStore.logs.isEmpty {
                ShareLink(item: tabStore.logs.map(\.summaryLine).joined(separator: "\n")) {
                    Text("ログを共有")
                }
                Button("ログを消去", role: .destructive) {
                    tabStore.clearLogs()
                }
            }
        }
    }
}

// MARK: - ブックマーク追加

struct AddBookmarkView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: BookmarkStore
    @ObservedObject var profileStore: ProfileStore
    let initialProfileID: UUID

    @State private var title = ""
    @State private var urlString = ""
    @State private var profileID: UUID?
    @State private var browser: TargetBrowser = .chrome
    @State private var folder = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("タイトル", text: $title)
                TextField("URL", text: $urlString)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Picker("プロファイル", selection: $profileID) {
                    ForEach(profileStore.profiles) { profile in
                        Text(profile.name).tag(Optional(profile.id))
                    }
                }
                Picker("外部起動時のブラウザ", selection: $browser) {
                    ForEach(TargetBrowser.allCases) { browser in
                        Text(browser.rawValue).tag(browser)
                    }
                }
                TextField("フォルダ", text: $folder)
            }
            .navigationTitle("ブックマーク追加")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        store.add(
                            title: title,
                            urlString: urlString,
                            browser: browser,
                            folder: folder,
                            profileID: profileID ?? initialProfileID
                        )
                        dismiss()
                    }
                }
            }
            .onAppear { profileID = initialProfileID }
        }
    }
}

// MARK: - プロファイル名変更

struct RenameProfileView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var profileStore: ProfileStore
    let profile: BrowserProfile

    @State private var name = ""
    @State private var colorName = "blue"

    var body: some View {
        NavigationStack {
            Form {
                TextField("プロファイル名", text: $name)
                Picker("色", selection: $colorName) {
                    ForEach(BrowserProfile.colorNames, id: \.self) { colorName in
                        Text(colorName).tag(colorName)
                    }
                }
            }
            .navigationTitle("プロファイル名を変更")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        profileStore.rename(profile, to: name)
                        profileStore.setColor(profile, colorName: colorName)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                name = profile.name
                colorName = profile.colorName
            }
        }
    }
}

// MARK: - プロファイル追加

struct AddProfileView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var profileStore: ProfileStore

    @State private var name = ""
    @State private var colorName = "purple"

    var body: some View {
        NavigationStack {
            Form {
                TextField("プロファイル名（例: アカウント2）", text: $name)
                Picker("色", selection: $colorName) {
                    ForEach(BrowserProfile.colorNames, id: \.self) { colorName in
                        Text(colorName).tag(colorName)
                    }
                }
            }
            .navigationTitle("プロファイル追加")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("追加") {
                        profileStore.add(name: name, colorName: colorName)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}
