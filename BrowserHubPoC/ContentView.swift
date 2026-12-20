import SwiftUI

/// ホーム画面（起動時の初期画面）。
/// 2026-12-19 浩平の指示で、利用頻度の高い「タブとプロファイル」画面
/// （プロファイルごとにタブ一覧が見える画面）をホームにした。
/// ブラウザ画面の「ホームに戻る」でもこの画面へ戻る。
/// 共有ボード・ブックマーク・連携設定・ログは下部に残す。
struct ContentView: View {
    @ObservedObject var store: BookmarkStore
    @ObservedObject var profileStore: ProfileStore
    @ObservedObject var tabStore: TabStore
    @ObservedObject var historyStore: HistoryStore
    #if !PUBLIC_BUILD
    @ObservedObject var agentSyncStore: AgentSyncStore
    #endif
    #if PUBLIC_BUILD
    @ObservedObject var purchaseStore: PurchaseStore
    #endif
    @ObservedObject var boardStore: BoardStore
    @Environment(\.scenePhase) private var scenePhase

    @State private var newTabProfile: BrowserProfile?
    @State private var showBrowser = false
    @State private var showAddBookmark = false
    @State private var showAddProfile = false
    @State private var showPaywall = false
    @State private var showActivity = false
    @State private var showSyncSettings = false
    @State private var showHistory = false
    @State private var showHelp = false
    @State private var showOnboarding = false
    @State private var bookmarkSearchText = ""
    @AppStorage("browserHub.hasSeenOnboarding.v1") private var hasSeenOnboarding = false
    @State private var renamingProfile: BrowserProfile?
    @State private var detailProfile: BrowserProfile?
    @State private var pendingClearProfile: BrowserProfile?
    @State private var pendingDeleteProfile: BrowserProfile?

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
                overviewSections
                addProfileSection
                boardSection
                bookmarkSection
                historySection
                #if !PUBLIC_BUILD
                agentSyncSection
                #endif
                displaySection
                helpSection
                logSection
            }
            .navigationTitle("タブとプロファイル")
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
            .sheet(item: $newTabProfile) { profile in
                NewTabView(tabStore: tabStore, profile: profile, presetURLs: presetURLs)
            }
            .sheet(isPresented: $showAddBookmark) {
                AddBookmarkView(store: store, profileStore: profileStore, initialProfileID: selectedProfile.id)
            }
            .sheet(isPresented: $showAddProfile) {
                AddProfileView(profileStore: profileStore)
            }
            .sheet(isPresented: $showPaywall) {
                #if PUBLIC_BUILD
                PaywallView(purchaseStore: purchaseStore)
                #else
                EmptyView()
                #endif
            }
            .sheet(isPresented: $showActivity) {
                ActivityView(tabStore: tabStore, profileStore: profileStore, boardStore: boardStore)
            }
            .sheet(isPresented: $showSyncSettings) {
                #if !PUBLIC_BUILD
                AgentSyncSettingsView(
                    syncStore: agentSyncStore,
                    profileStore: profileStore,
                    tabStore: tabStore,
                    boardStore: boardStore
                )
                #else
                EmptyView()
                #endif
            }
            .sheet(isPresented: $showHistory) {
                HistoryView(
                    historyStore: historyStore,
                    profileStore: profileStore,
                    tabStore: tabStore,
                    initialProfileID: selectedProfile.id
                )
            }
            .sheet(isPresented: $showHelp) {
                HelpView {
                    openDemoDelayed()
                }
            }
            .sheet(isPresented: $showOnboarding) {
                OnboardingView {
                    hasSeenOnboarding = true
                    showOnboarding = false
                }
            }
            .sheet(item: $renamingProfile) { profile in
                RenameProfileView(profileStore: profileStore, profile: profile)
            }
            .sheet(item: $detailProfile) { profile in
                ProfileDetailView(
                    profileStore: profileStore,
                    profile: profile,
                    isSelected: profile.id == selectedProfile.id,
                    canDelete: profileStore.profiles.count > 1 && profile.id != selectedProfile.id,
                    onClear: {
                        detailProfile = nil
                        pendingClearProfile = profile
                    },
                    onDelete: {
                        detailProfile = nil
                        pendingDeleteProfile = profile
                    }
                )
            }
            .confirmationDialog(
                "「\(pendingClearProfile?.name ?? "")」のログイン状態を消しますか？",
                isPresented: Binding(
                    get: { pendingClearProfile != nil },
                    set: { if !$0 { pendingClearProfile = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("ログイン状態を消す", role: .destructive) {
                    if let profile = pendingClearProfile {
                        pendingClearProfile = nil
                        // 生きているWebViewがCookieを書き戻さないよう、先にタブを閉じる
                        tabStore.closeAllTabs(of: profile.id)
                        historyStore.deleteAll(for: profile.id)
                        Task {
                            await profileStore.clearData(of: profile)
                            tabStore.log("ログイン状態を消去: \(profile.name)")
                        }
                    }
                }
                Button("キャンセル", role: .cancel) { pendingClearProfile = nil }
            } message: {
                Text("このプロファイルのタブをすべて閉じ、Cookie・ログイン状態・閲覧履歴を消します。プロファイル自体は残ります。元に戻せません。サイト側のログインが即座に無効になるとは限りません（サイトからはログアウトされません）。")
            }
            .confirmationDialog(
                "「\(pendingDeleteProfile?.name ?? "")」を削除しますか？",
                isPresented: Binding(
                    get: { pendingDeleteProfile != nil },
                    set: { if !$0 { pendingDeleteProfile = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("プロファイルを削除", role: .destructive) {
                    if let profile = pendingDeleteProfile {
                        pendingDeleteProfile = nil
                        tabStore.closeAllTabs(of: profile.id)
                        historyStore.deleteAll(for: profile.id)
                        Task {
                            await profileStore.delete(profile)
                            if profileStore.profile(for: profile.id) == nil {
                                tabStore.log("プロファイルを削除: \(profile.name)")
                                if tabStore.selectedProfileID == profile.id {
                                    tabStore.selectedProfileID = profileStore.profiles.first?.id
                                }
                            }
                        }
                    }
                }
                Button("キャンセル", role: .cancel) { pendingDeleteProfile = nil }
            } message: {
                Text("タブ\(pendingDeleteProfile.map { tabStore.tabs(for: $0.id).count } ?? 0)件と、このプロファイルのログイン状態・閲覧履歴をすべて消します。元に戻せません。再ログインが必要になります。")
            }
            .alert(
                "消去を確認できませんでした",
                isPresented: Binding(
                    get: { profileStore.operationError != nil },
                    set: { if !$0 { profileStore.operationError = nil } }
                )
            ) {
                Button("OK", role: .cancel) { profileStore.operationError = nil }
            } message: {
                Text(profileStore.operationError ?? "")
            }
            .fullScreenCover(isPresented: $showBrowser) {
                if let tab = tabStore.tab(for: tabStore.activeTabID),
                   let profile = profileStore.profile(for: tab.profileID) {
                    BrowserScreen(
                        tabStore: tabStore,
                        bookmarkStore: store,
                        profileStore: profileStore,
                        boardStore: boardStore,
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
                #if !PUBLIC_BUILD
                if newPhase == .background, agentSyncStore.isEnabled {
                    // アプリを離れる時点で最新の状況を送る
                    Task {
                        await agentSyncStore.sync(
                            profiles: profileStore.profiles,
                            tabs: tabStore.tabs,
                            selectedProfileID: tabStore.selectedProfileID,
                            activeTabID: tabStore.activeTabID,
                            boardEntries: boardStore.entries
                        )
                    }
                }
                #endif
            }
            .onChange(of: tabStore.tabs) { _, _ in
                #if !PUBLIC_BUILD
                scheduleAgentSync()
                #endif
            }
            .onChange(of: boardStore.entries) { _, _ in
                #if !PUBLIC_BUILD
                scheduleAgentSync()
                #endif
            }
            .onChange(of: tabStore.selectedProfileID) { _, _ in
                #if !PUBLIC_BUILD
                scheduleAgentSync()
                #endif
            }
            .onAppear {
                if profileStore.profile(for: tabStore.selectedProfileID) == nil {
                    tabStore.selectedProfileID = profileStore.profiles.first?.id
                }
                if !hasSeenOnboarding {
                    showOnboarding = true
                }
            }
        }
    }

    // MARK: - タブとプロファイル（ホーム）

    /// プロファイルごとのタブ一覧。タップでそのタブを開く。
    private var overviewSections: some View {
        ForEach(profileStore.profiles) { profile in
            Section {
                let tabs = tabStore.tabs(for: profile.id)
                    .sorted { $0.updatedAt > $1.updatedAt }
                if tabs.isEmpty {
                    Text("タブがありません")
                        .foregroundStyle(.secondary)
                }
                ForEach(tabs) { tab in
                    Button {
                        tabStore.activate(tab)
                        showBrowser = true
                    } label: {
                        overviewTabRow(tab: tab, profile: profile)
                    }
                    .swipeActions(edge: .trailing) {
                        Button("閉じる", role: .destructive) {
                            tabStore.close(tab)
                        }
                    }
                }
                Button {
                    newTabProfile = profile
                } label: {
                    Label("\(profile.name)で新規タブ", systemImage: "plus")
                }
            } header: {
                HStack(spacing: 6) {
                    Circle().fill(profile.color).frame(width: 10, height: 10)
                    Text(profile.name)
                    if profile.id == tabStore.selectedProfileID {
                        Text("現在")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(profile.color.opacity(0.25), in: Capsule())
                    }
                    Spacer()
                    Text("タブ\(tabStore.tabs(for: profile.id).count)件")
                    // 破壊的操作（消去・削除）は誤タップ防止のためここには置かず、
                    // プロファイル詳細画面の最下部に隔離する
                    Menu {
                        Button {
                            renamingProfile = profile
                        } label: {
                            Label("名前を変更", systemImage: "pencil")
                        }
                        Button {
                            detailProfile = profile
                        } label: {
                            Label("プロファイルの詳細", systemImage: "info.circle")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func overviewTabRow(tab: BrowserTab, profile: BrowserProfile) -> some View {
        HStack(spacing: 10) {
            overviewThumbnail(for: tab)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(tab.displayTitle)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if tab.id == tabStore.activeTabID {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(profile.color)
                    }
                }
                Text(tab.urlString)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(ActivitySummary.relativeTimeText(from: tab.updatedAt, to: Date()))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func overviewThumbnail(for tab: BrowserTab) -> some View {
        if let image = tabStore.snapshots[tab.id] {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 72, height: 52)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(Color.secondary.opacity(0.25), lineWidth: 0.5)
                )
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.secondary.opacity(0.12))
                Image(systemName: "globe")
                    .foregroundStyle(.secondary)
            }
            .frame(width: 72, height: 52)
        }
    }

    /// プロファイルを追加できるか（公開版の課金ゲート）。
    /// 内部版は常時追加できる。公開版は無料2件まで、購入で無制限。
    private var canAddProfile: Bool {
        #if PUBLIC_BUILD
        return ProfileLimitGate.canAddProfile(
            currentCount: profileStore.profiles.count,
            isUnlocked: purchaseStore.isUnlocked,
            isPublicBuild: true
        )
        #else
        return ProfileLimitGate.canAddProfile(
            currentCount: profileStore.profiles.count,
            isUnlocked: false,
            isPublicBuild: false
        )
        #endif
    }

    private var addProfileSection: some View {
        Section {
            Button {
                if canAddProfile {
                    showAddProfile = true
                } else {
                    showPaywall = true
                }
            } label: {
                Label("プロファイルを追加", systemImage: "plus")
            }
            Text("プロファイルごとにCookieとログイン状態が分かれます。別アカウントでログインしても、元のプロファイルのログインは残ります。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            #if PUBLIC_BUILD
            if !purchaseStore.isUnlocked {
                Text("無料版ではプロファイルは\(ProfileLimitGate.freeProfileLimit)件までです（現在\(profileStore.profiles.count)件）。買い切りで無制限になります。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            #endif
        }
    }

    // MARK: - ブックマーク

    private var bookmarkSection: some View {
        Section("ブックマーク") {
            Button("ブックマークを追加") {
                showAddBookmark = true
            }
            TextField("タイトル・URLで検索", text: $bookmarkSearchText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if store.bookmarks.isEmpty {
                Text("まだ登録がありません")
                    .foregroundStyle(.secondary)
            } else if bookmarkSearchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ForEach(store.bookmarks) { bookmark in
                    bookmarkRow(bookmark)
                }
                .onDelete(perform: store.delete)
                .onMove(perform: store.move)
            } else {
                let filtered = BookmarkStore.filtered(store.bookmarks, query: bookmarkSearchText)
                if filtered.isEmpty {
                    Text("一致するブックマークがありません")
                        .foregroundStyle(.secondary)
                }
                ForEach(filtered) { bookmark in
                    bookmarkRow(bookmark)
                        .swipeActions(edge: .trailing) {
                            Button("削除", role: .destructive) {
                                store.delete(bookmark)
                            }
                        }
                }
            }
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
                tabStore.log("外部起動 \(browser.rawValue): \(success ? "成功" : "失敗") \(url.host ?? "")")
            }
        }
    }

    // MARK: - 履歴

    private var historySection: some View {
        Section("履歴") {
            Button {
                showHistory = true
            } label: {
                HStack {
                    Label("閲覧履歴", systemImage: "clock.arrow.circlepath")
                    Spacer()
                    Text("\(historyStore.entries(for: selectedProfile.id).count)件")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Text("履歴はプロファイルごとに分かれて記録されます。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - ヘルプ

    private var helpSection: some View {
        Section("ヘルプ") {
            Button {
                showHelp = true
            } label: {
                Label("分離の範囲と使い方", systemImage: "questionmark.circle")
            }
            Button {
                openDemoDelayed()
            } label: {
                Label("分離デモを開く", systemImage: "person.2")
            }
        }
    }

    /// 審査用デモを現在のプロファイルのタブで開く。
    /// シート表示中は全画面カバーと競合するため、少し遅らせて開く。
    private func openDemoDelayed() {
        let profileID = selectedProfile.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            tabStore.openDemo(profileID: profileID)
        }
    }

    #if !PUBLIC_BUILD
    // MARK: - エージェント連携

    private var agentSyncSection: some View {
        Section("エージェント連携") {
            Button {
                showSyncSettings = true
            } label: {
                HStack {
                    Label("全プロファイルの状況をエージェントへ送る", systemImage: "antenna.radiowaves.left.and.right")
                    Spacer()
                    Text(agentSyncStore.isEnabled && agentSyncStore.isConfigured ? "有効" : "未設定")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            if let lastSyncAt = agentSyncStore.lastSyncAt {
                Text("最終送信: \(lastSyncAt.formatted(date: .abbreviated, time: .standard))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let lastError = agentSyncStore.lastError {
                Text(lastError)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        }
    }

    private func scheduleAgentSync() {
        agentSyncStore.scheduleSync(
            profiles: profileStore.profiles,
            tabs: tabStore.tabs,
            selectedProfileID: tabStore.selectedProfileID,
            activeTabID: tabStore.activeTabID,
            boardEntries: boardStore.entries
        )
    }
    #endif

    // MARK: - 共有ボード（全プロファイル共通）

    private var boardSection: some View {
        Section("共有ボード（全プロファイル共通）") {
            if boardStore.openEntries.isEmpty {
                Text("未完了の書き込みはありません。メモ・状況・指示を書くと、どのプロファイルからも同じものが見えます。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(boardStore.openEntries.prefix(3)) { entry in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.text)
                            .lineLimit(2)
                        Text("\(entry.authorName)・\(entry.kind.rawValue)・\(ActivitySummary.relativeTimeText(from: entry.createdAt, to: Date()))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if boardStore.openEntries.count > 3 {
                    Text("ほか\(boardStore.openEntries.count - 3)件")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Button {
                showActivity = true
            } label: {
                Label("共有ボードを開く", systemImage: "rectangle.stack")
            }
        }
    }

    // MARK: - 表示

    private var displaySection: some View {
        Section("表示") {
            #if PUBLIC_BUILD
            HStack {
                Label("プロファイル数", systemImage: "person.2")
                Spacer()
                Text(purchaseStore.isUnlocked ? "無制限（購入済み）" : "無料版（\(ProfileLimitGate.freeProfileLimit)件まで）")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if !purchaseStore.isUnlocked {
                Button {
                    showPaywall = true
                } label: {
                    HStack {
                        Text("買い切りで無制限にする")
                        Spacer()
                        Text(purchaseStore.displayPrice)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Button("購入を復元") {
                Task { await purchaseStore.restore() }
            }
            if let purchaseError = purchaseStore.purchaseError {
                Text(purchaseError)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
            #endif
            Toggle("タブの画面画像を保存する", isOn: $tabStore.snapshotPersistenceEnabled)
            Text("オフのときは、タブの画面画像はメモリだけに置き、アプリを閉じると消えます。オンにすると次回起動時も「全プロファイルの状況」に画像が出ますが、ログイン済みページの画像が端末に残ります（バックアップ対象外・端末ロック中は読めない保護付き）。")
                .font(.footnote)
                .foregroundStyle(.secondary)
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

// MARK: - 新規タブ

struct NewTabView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var tabStore: TabStore
    let profile: BrowserProfile
    let presetURLs: [(String, String)]

    @State private var urlText = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("\(profile.name)で開く") {
                    TextField("URLまたは検索語", text: $urlText)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.go)
                        .onSubmit { open(from: urlText) }
                }
                Section("よく使うサイト") {
                    ForEach(presetURLs, id: \.1) { preset in
                        Button(preset.0) {
                            openTab(urlString: preset.1, title: preset.0)
                        }
                    }
                }
            }
            .navigationTitle("新規タブ")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("開く") { open(from: urlText) }
                        .disabled(urlText.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func open(from text: String) {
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
        openTab(urlString: urlString, title: "")
    }

    /// シートを閉じてからタブを開く（シート表示中に全画面カバーを出すと
    /// 表示が競合するため、少し遅らせてブラウザ画面を開く）。
    private func openTab(urlString: String, title: String) {
        dismiss()
        let profileID = profile.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            tabStore.openOrActivate(profileID: profileID, urlString: urlString, title: title)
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

// MARK: - プロファイル詳細（破壊的操作はここに隔離）

struct ProfileDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var profileStore: ProfileStore
    let profile: BrowserProfile
    let isSelected: Bool
    let canDelete: Bool
    let onClear: () -> Void
    let onDelete: () -> Void

    @State private var name = ""
    @State private var colorName = "blue"

    var body: some View {
        NavigationStack {
            Form {
                Section("プロファイル") {
                    TextField("プロファイル名", text: $name)
                    Picker("色", selection: $colorName) {
                        ForEach(BrowserProfile.colorNames, id: \.self) { colorName in
                            Text(colorName).tag(colorName)
                        }
                    }
                    if isSelected {
                        Text("現在選択中のプロファイルです。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                Section {
                    Button(role: .destructive) {
                        onClear()
                    } label: {
                        Label("ログイン状態を消す", systemImage: "eraser")
                    }
                    Button(role: .destructive) {
                        onDelete()
                    } label: {
                        Label("プロファイルを削除", systemImage: "trash")
                    }
                    .disabled(!canDelete)
                    if !canDelete {
                        Text(isSelected
                            ? "選択中のプロファイルは削除できません。先に別のプロファイルへ切り替えてください。"
                            : "最後の1件は削除できません。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("危険な操作")
                } footer: {
                    Text("どちらも元に戻せません。消去はこのプロファイルのタブを閉じてCookieとログイン状態を消します（プロファイル自体は残ります）。削除はプロファイルごと消し、再ログインが必要になります。サイト側のログインが即座に無効になるとは限りません。")
                }
            }
            .navigationTitle(profile.name)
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
