import Combine
import SwiftUI
import WebKit

/// v2: プロファイル分離ブラウザ画面。
/// 上部にプロファイル表示とアドレスバー、下部に操作バーを置く。
struct BrowserScreen: View {
    @ObservedObject var tabStore: TabStore
    @ObservedObject var bookmarkStore: BookmarkStore
    @ObservedObject var profileStore: ProfileStore
    @ObservedObject var boardStore: BoardStore
    let tab: BrowserTab
    let profile: BrowserProfile
    var onClose: () -> Void

    @State private var addressText = ""
    @State private var showSaveBookmark = false
    @State private var showTabSwitcher = false
    @State private var showActivity = false
    @State private var canGoBack = false
    @State private var canGoForward = false
    @State private var isLoading = false
    @State private var progress = 0.0

    private var webView: WKWebView {
        tabStore.webView(for: tab, profile: profile)
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            if isLoading {
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
            }
            WebViewRepresentable(webView: webView)
                .ignoresSafeArea(.container, edges: .bottom)
            bottomBar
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
        .sheet(isPresented: $showActivity) {
            ActivityView(tabStore: tabStore, profileStore: profileStore, boardStore: boardStore)
        }
    }

    private func syncState() {
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        isLoading = webView.isLoading
        progress = webView.estimatedProgress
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
                if isLoading { webView.stopLoading() } else { webView.reload() }
            } label: {
                Image(systemName: isLoading ? "xmark" : "arrow.clockwise")
            }

            Spacer()

            Button { showSaveBookmark = true } label: {
                Image(systemName: "bookmark")
            }

            Spacer()

            Menu {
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

            Button { showActivity = true } label: {
                Image(systemName: "eye")
            }

            Spacer()

            Button { showTabSwitcher = true } label: {
                Image(systemName: "square.on.square")
            }
        }
        .font(.title3)
        .padding(.horizontal, 20)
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
                                        Text(ActivitySummary.relativeTimeText(from: tab.updatedAt, to: Date()))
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
                        }
                        Button {
                            onNewTab(profile)
                        } label: {
                            Label("\(profile.name)で新規タブ", systemImage: "plus")
                        }
                    } header: {
                        HStack(spacing: 5) {
                            Circle().fill(profile.color).frame(width: 10, height: 10)
                            Text(profile.name)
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
