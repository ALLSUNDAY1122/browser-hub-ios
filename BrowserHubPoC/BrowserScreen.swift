import Combine
import SwiftUI
import WebKit

/// v2: プロファイル分離ブラウザ画面。
/// 上部にプロファイル表示とアドレスバー、下部に操作バーを置く。
struct BrowserScreen: View {
    @ObservedObject var tabStore: TabStore
    @ObservedObject var bookmarkStore: BookmarkStore
    @ObservedObject var profileStore: ProfileStore
    let tab: BrowserTab
    let profile: BrowserProfile
    var onClose: () -> Void

    @State private var addressText = ""
    @State private var showSaveBookmark = false
    @State private var showTabSwitcher = false
    @State private var canGoBack = false
    @State private var canGoForward = false
    @State private var isLoading = false
    @State private var progress = 0.0
    @State private var showFindBar = false
    @State private var findText = ""
    @State private var findMatchCount: Int?
    @State private var findCurrentIndex = 0
    @FocusState private var findFieldFocused: Bool
    #if !PUBLIC_BUILD
    @State private var showAdBlockReloadPrompt = false
    #endif

    private var webView: WKWebView {
        tabStore.webView(for: tab, profile: profile)
    }

    var body: some View {
        VStack(spacing: 0) {
            // どのプロファイルで開いているかを常時示す色の帯
            Rectangle()
                .fill(profile.color)
                .frame(height: 4)
            if LandingBanner.shouldShow(
                notice: tabStore.landingNotice,
                currentTabID: tab.id,
                now: Date()
            ) {
                landingBanner
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            headerBar
            if showFindBar {
                findBar
            }
            if isLoading {
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
            }
            WebViewRepresentable(webView: webView)
                .ignoresSafeArea(.container, edges: .bottom)
            bottomBar
        }
        .animation(.easeInOut(duration: 0.25), value: tabStore.landingNotice)
        .task(id: tabStore.landingNotice) {
            // 着地バナーは約2.5秒で自動的に消す
            guard let notice = tabStore.landingNotice, notice.tabID == tab.id else { return }
            try? await Task.sleep(nanoseconds: UInt64(LandingBanner.duration * 1_000_000_000))
            if tabStore.landingNotice == notice {
                tabStore.clearLandingNotice()
            }
        }
        .onAppear {
            addressText = tab.urlString
            syncState()
        }
        .onDisappear {
            tabStore.captureSnapshot(for: tab.id)
        }
        .onReceive(webView.publisher(for: \.url)) { url in
            if let url { addressText = url.absoluteString }
            // ページが変わったら検索結果は古くなるため消す
            findMatchCount = nil
            findCurrentIndex = 0
            syncState()
        }
        .onReceive(webView.publisher(for: \.canGoBack)) { canGoBack = $0 }
        .onReceive(webView.publisher(for: \.canGoForward)) { canGoForward = $0 }
        .onReceive(webView.publisher(for: \.isLoading)) { isLoading = $0 }
        .onReceive(webView.publisher(for: \.estimatedProgress)) { progress = $0 }
        .sheet(isPresented: $showSaveBookmark) {
            SaveBookmarkView(
                bookmarkStore: bookmarkStore,
                initialTitle: webView.title ?? "",
                initialURL: webView.url?.absoluteString ?? tab.urlString,
                profileID: profile.id
            )
        }
        .sheet(isPresented: $showTabSwitcher) {
            TabSwitcherView(
                tabStore: tabStore,
                profileStore: profileStore,
                currentTabID: tab.id,
                onSelect: { selected in
                    tabStore.activate(selected)
                    showTabSwitcher = false
                },
                onNewTab: { targetProfile in
                    tabStore.openOrActivate(
                        profileID: targetProfile.id,
                        urlString: "https://www.google.com/",
                        title: "Google"
                    )
                    showTabSwitcher = false
                },
                onHome: {
                    showTabSwitcher = false
                    onClose()
                }
            )
        }
        #if !PUBLIC_BUILD
        .alert("広告ブロックの設定を変更しました", isPresented: $showAdBlockReloadPrompt) {
            Button("再読み込み") { tabStore.reload(tab) }
            Button("あとで", role: .cancel) {}
        } message: {
            Text("このサイトへの反映には再読み込みが必要です。")
        }
        #endif
    }

    /// 外部リンク着地時に「どのプロファイルで開いたか」を大きく示すバナー。
    private var landingBanner: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(Color.white)
                .frame(width: 14, height: 14)
            VStack(alignment: .leading, spacing: 1) {
                Text("「\(profile.name)」で開きました")
                    .font(.headline)
                Text("このリンクはプロファイル「\(profile.name)」のログイン状態で表示されます")
                    .font(.caption)
            }
            Spacer()
            Button {
                tabStore.clearLandingNotice()
            } label: {
                Image(systemName: "xmark.circle.fill")
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(profile.color)
    }

    private func syncState() {
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        isLoading = webView.isLoading
        progress = webView.estimatedProgress
    }

    // MARK: - ページ内検索

    private var findBar: some View {
        HStack(spacing: 8) {
            TextField("ページ内を検索", text: $findText)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($findFieldFocused)
                .onSubmit { findNext() }
                .onChange(of: findText) { _, _ in
                    performFind(backwards: false, resetIndex: true)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))

            if let findMatchCount {
                Text(findMatchCount == 0 ? "見つかりません" : "\(findCurrentIndex) / \(findMatchCount)件")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }

            Button { findPrevious() } label: {
                Image(systemName: "chevron.up")
            }
            .disabled(findText.trimmingCharacters(in: .whitespaces).isEmpty)

            Button { findNext() } label: {
                Image(systemName: "chevron.down")
            }
            .disabled(findText.trimmingCharacters(in: .whitespaces).isEmpty)

            Button {
                showFindBar = false
                findFieldFocused = false
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func findNext() {
        if let count = findMatchCount, count > 0 {
            findCurrentIndex = findCurrentIndex % count + 1
        }
        performFind(backwards: false, resetIndex: false)
    }

    private func findPrevious() {
        if let count = findMatchCount, count > 0 {
            findCurrentIndex = findCurrentIndex <= 1 ? count : findCurrentIndex - 1
        }
        performFind(backwards: true, resetIndex: false)
    }

    /// WKWebViewの検索APIで一致箇所へ移動する。
    /// 検索APIは一致の有無しか返さないため、件数はページ本文から数える。
    /// 現在位置の表示は、検索APIの折り返しに合わせた近似である。
    private func performFind(backwards: Bool, resetIndex: Bool) {
        let query = findText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            findMatchCount = nil
            findCurrentIndex = 0
            return
        }
        let configuration = WKFindConfiguration()
        configuration.backwards = backwards
        configuration.caseSensitive = false
        configuration.wraps = true
        webView.find(query, configuration: configuration) { result in
            if !result.matchFound {
                findMatchCount = 0
                findCurrentIndex = 0
            }
        }
        let escaped = query.lowercased()
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
        webView.evaluateJavaScript(
            "document.body ? document.body.innerText.toLowerCase().split('\(escaped)').length - 1 : 0"
        ) { value, _ in
            if let count = value as? Int {
                findMatchCount = count
                if resetIndex {
                    findCurrentIndex = count > 0 ? 1 : 0
                }
            }
        }
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                Circle()
                    .fill(profile.color)
                    .frame(width: 10, height: 10)
                Text(profile.name)
                    .font(.footnote.weight(.semibold))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(profile.color.opacity(0.15), in: Capsule())

            TextField("URLまたは検索", text: $addressText)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit { submitAddress() }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var bottomBar: some View {
        HStack {
            Button { webView.goBack() } label: {
                Image(systemName: "chevron.left")
            }
            .disabled(!canGoBack)

            Spacer()

            Button { webView.goForward() } label: {
                Image(systemName: "chevron.right")
            }
            .disabled(!canGoForward)

            Spacer()

            Button {
                if isLoading { webView.stopLoading() } else { tabStore.reload(tab) }
            } label: {
                Image(systemName: isLoading ? "xmark" : "arrow.clockwise")
            }

            Spacer()

            Button {
                showFindBar.toggle()
                if showFindBar {
                    findFieldFocused = true
                }
            } label: {
                Image(systemName: "magnifyingglass")
            }

            Spacer()

            Button { showSaveBookmark = true } label: {
                Image(systemName: "bookmark")
            }

            Spacer()

            Menu {
                Button {
                    tabStore.setDesktopMode(tab, enabled: !tab.isDesktopMode)
                } label: {
                    Label(
                        "デスクトップ表示",
                        systemImage: tab.isDesktopMode ? "checkmark.circle.fill" : "desktopcomputer"
                    )
                }
                #if !PUBLIC_BUILD
                if let host = webView.url?.host {
                    Button {
                        tabStore.toggleAdBlockException(host: host)
                        showAdBlockReloadPrompt = true
                    } label: {
                        Label(
                            "このサイトでは広告ブロックを止める",
                            systemImage: tabStore.isAdBlockExcepted(host: host)
                                ? "checkmark.circle.fill" : "shield.slash"
                        )
                    }
                }
                #endif
                Section("外部ブラウザで開く") {
                    ForEach(TargetBrowser.allCases) { browser in
                        Button(browser.rawValue) {
                            openExternally(in: browser)
                        }
                    }
                }
                if let url = webView.url {
                    ShareLink(item: url) {
                        Label("共有", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        UIPasteboard.general.string = url.absoluteString
                    } label: {
                        Label("URLをコピー", systemImage: "doc.on.doc")
                    }
                }
                Button(role: .destructive) {
                    tabStore.close(tab)
                    onClose()
                } label: {
                    Label("タブを閉じる", systemImage: "xmark.circle")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }

            Spacer()

            Button { showTabSwitcher = true } label: {
                Image(systemName: "square.on.square")
            }
        }
        .font(.title3)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func submitAddress() {
        let text = addressText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let looksLikeURL = text.contains(".") && !text.contains(" ")
        let url: URL?
        if looksLikeURL {
            url = URLConversion.normalizedURL(from: text)
        } else {
            var components = URLComponents()
            components.scheme = "https"
            components.host = "www.google.com"
            components.path = "/search"
            components.queryItems = [URLQueryItem(name: "q", value: text)]
            url = components.url
        }
        guard let url else { return }
        tabStore.load(url: url, in: tab)
    }

    private func openExternally(in browser: TargetBrowser) {
        guard let url = webView.url ?? tab.url else { return }
        BrowserLauncher.open(url, in: browser) { success in
            DispatchQueue.main.async {
                tabStore.log("外部起動 \(browser.rawValue): \(success ? "成功" : "失敗") \(url.host ?? "")")
            }
        }
    }
}

struct WebViewRepresentable: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView {
        webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

// MARK: - タブとプロファイルの切替（ブラウザ画面内）

/// ホームに戻らず、プロファイルとタブを切り替えるための一覧。
/// プロファイルごとにタブを分け、別アカウントのタブへそのまま移れる。
struct TabSwitcherView: View {
    @ObservedObject var tabStore: TabStore
    @ObservedObject var profileStore: ProfileStore
    let currentTabID: UUID
    var onSelect: (BrowserTab) -> Void
    var onNewTab: (BrowserProfile) -> Void
    var onHome: () -> Void

    var body: some View {
        NavigationStack {
            List {
                ForEach(profileStore.profiles) { profile in
                    Section {
                        let tabs = tabStore.tabs(for: profile.id)
                        if tabs.isEmpty {
                            Text("タブがありません")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(tabs) { tab in
                            HStack(spacing: 4) {
                            Button {
                                onSelect(tab)
                            } label: {
                                HStack(spacing: 10) {
                                    if let image = tabStore.snapshots[tab.id] {
                                        Image(uiImage: image)
                                            .resizable()
                                            .scaledToFill()
                                            .frame(width: 56, height: 40)
                                            .clipShape(RoundedRectangle(cornerRadius: 5))
                                    }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(tab.displayTitle)
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text(tab.urlString)
                                            .font(.footnote)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        Text(RelativeTime.text(from: tab.updatedAt, to: Date()))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if tab.id == currentTabID {
                                        Image(systemName: "checkmark")
                                            .foregroundStyle(.tint)
                                    }
                                }
                            }
                            Button {
                                tabStore.close(tab)
                                if tab.id == currentTabID {
                                    onHome()
                                }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(.secondary)
                                    .frame(width: 36, height: 36)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("タブを閉じる")
                            }
                            .swipeActions(edge: .trailing) {
                                Button("閉じる", role: .destructive) {
                                    tabStore.close(tab)
                                    if tab.id == currentTabID {
                                        onHome()
                                    }
                                }
                            }
                        }
                        Button {
                            onNewTab(profile)
                        } label: {
                            Label("\(profile.name)で新規タブ", systemImage: "plus")
                        }
                    } header: {
                        let profileTabs = tabStore.tabs(for: profile.id)
                        HStack(spacing: 5) {
                            Circle().fill(profile.color).frame(width: 10, height: 10)
                            Text(profile.name)
                            Spacer()
                            if !profileTabs.isEmpty {
                                Button("すべて閉じる", role: .destructive) {
                                    let closesCurrent = profileTabs.contains { $0.id == currentTabID }
                                    tabStore.closeAllTabs(of: profile.id)
                                    if closesCurrent {
                                        onHome()
                                    }
                                }
                                .font(.caption)
                            }
                        }
                    }
                }
            }
            .navigationTitle("タブとプロファイル")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("ホームに戻る") { onHome() }
                }
            }
        }
    }
}

// MARK: - ブックマーク保存（ブラウザ画面から）

struct SaveBookmarkView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var bookmarkStore: BookmarkStore
    let initialTitle: String
    let initialURL: String
    let profileID: UUID

    @State private var title = ""
    @State private var folder = ""
    @State private var browser: TargetBrowser = .chrome

    var body: some View {
        NavigationStack {
            Form {
                TextField("タイトル", text: $title)
                Text(initialURL)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Picker("外部起動時のブラウザ", selection: $browser) {
                    ForEach(TargetBrowser.allCases) { browser in
                        Text(browser.rawValue).tag(browser)
                    }
                }
                TextField("フォルダ", text: $folder)
            }
            .navigationTitle("ブックマーク保存")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        bookmarkStore.add(
                            title: title,
                            urlString: initialURL,
                            browser: browser,
                            folder: folder,
                            profileID: profileID
                        )
                        dismiss()
                    }
                }
            }
            .onAppear { title = initialTitle }
        }
    }
}
