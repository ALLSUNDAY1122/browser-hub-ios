import SwiftUI
import SafariServices

struct ContentView: View {
    @ObservedObject var store: BookmarkStore
    @Environment(\.scenePhase) private var scenePhase

    @State private var urlText = "https://www.google.com/"
    @State private var logs: [LaunchLogEntry] = []
    @State private var safariURL: URL?
    @State private var showSafari = false
    @State private var showAddBookmark = false
    @State private var lastResult = "未実行"

    private let presetURLs: [(String, String)] = [
        ("Google", "https://www.google.com/"),
        ("ChatGPT", "https://chatgpt.com/"),
        ("YouTube", "https://www.youtube.com/"),
        ("GitHub", "https://github.com/"),
        ("Notion", "https://www.notion.so/"),
        ("日本語URL", "https://ja.wikipedia.org/wiki/ブックマーク"),
        ("パラメータ付き", "https://www.google.com/search?q=browser+hub&hl=ja"),
        ("http", "http://example.com/")
    ]

    var body: some View {
        NavigationStack {
            List {
                launchSection
                presetSection
                bookmarkSection
                logSection
            }
            .navigationTitle("Browser Hub PoC")
            .sheet(isPresented: $showAddBookmark) {
                AddBookmarkView(store: store, initialURL: urlText)
            }
            .sheet(isPresented: $showSafari) {
                if let safariURL {
                    SafariView(url: safariURL)
                        .ignoresSafeArea()
                }
            }
            .toolbar {
                EditButton()
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    // 共有メニュー（PoC-C）で追加された分を取り込む
                    store.reload()
                }
            }
        }
    }

    // MARK: - PoC-A: ブラウザ指定起動

    private var launchSection: some View {
        Section("PoC-A ブラウザ指定起動") {
            TextField("URL", text: $urlText)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            ForEach(TargetBrowser.allCases) { browser in
                Button {
                    launch(in: browser)
                } label: {
                    HStack {
                        Text("\(browser.rawValue)で開く")
                        Spacer()
                        Text(BrowserLauncher.isInstalled(browser) ? "検出○" : "検出×")
                            .foregroundStyle(.secondary)
                            .font(.footnote)
                    }
                }
            }

            Button("Safari画面で開く（アプリ内）") {
                safariURL = normalizedURL()
                showSafari = safariURL != nil
            }

            Text("直近の結果: \(lastResult)")
                .font(.footnote)
                .foregroundStyle(.secondary)

            Text("注意: 「標準ブラウザ」は端末の既定ブラウザで開きます。Safari専用スキームはないため、既定がSafari以外の端末ではSafari指定になりません。")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private var presetSection: some View {
        Section("検証用URL") {
            ForEach(presetURLs, id: \.1) { preset in
                Button(preset.0) {
                    urlText = preset.1
                }
            }
        }
    }

    // MARK: - PoC-B: ブックマーク保存

    private var bookmarkSection: some View {
        Section("PoC-B ブックマーク") {
            Button("ブックマークを追加") {
                showAddBookmark = true
            }

            if store.bookmarks.isEmpty {
                Text("まだ登録がありません")
                    .foregroundStyle(.secondary)
            }

            ForEach(store.bookmarks) { bookmark in
                Button {
                    if let url = bookmark.url {
                        launch(url, in: bookmark.browser)
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(bookmark.title)
                            .foregroundStyle(.primary)
                        Text("\(bookmark.browser.rawValue) / \(bookmark.folder.isEmpty ? "フォルダなし" : bookmark.folder)")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Text(bookmark.urlString)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .onDelete(perform: store.delete)
            .onMove(perform: store.move)
        }
    }

    // MARK: - 検証ログ

    private var logSection: some View {
        Section("検証ログ") {
            if logs.isEmpty {
                Text("まだログがありません")
                    .foregroundStyle(.secondary)
            }
            ForEach(logs) { entry in
                Text(entry.summaryLine)
                    .font(.system(.caption, design: .monospaced))
            }
            if !logs.isEmpty {
                ShareLink(item: logs.map(\.summaryLine).joined(separator: "\n")) {
                    Text("ログを共有")
                }
                Button("ログを消去", role: .destructive) {
                    logs.removeAll()
                }
            }
        }
    }

    // MARK: - 起動処理

    private func normalizedURL() -> URL? {
        BrowserLauncher.normalizedURL(from: urlText)
    }

    private func launch(in browser: TargetBrowser) {
        guard let url = normalizedURL() else {
            lastResult = "URLが不正です"
            return
        }
        launch(url, in: browser)
    }

    private func launch(_ url: URL, in browser: TargetBrowser) {
        let canOpen = BrowserLauncher.isInstalled(browser)
        let launchURL = BrowserLauncher.launchURL(for: browser, input: url)
        BrowserLauncher.open(url, in: browser) { success in
            DispatchQueue.main.async {
                lastResult = "\(browser.rawValue): canOpen=\(canOpen), open=\(success)"
                logs.insert(
                    LaunchLogEntry(
                        date: Date(),
                        browser: browser.rawValue,
                        inputURL: url.absoluteString,
                        launchURL: launchURL?.absoluteString ?? "(変換不可)",
                        canOpen: canOpen,
                        openSucceeded: success
                    ),
                    at: 0
                )
            }
        }
    }
}

// MARK: - ブックマーク追加

struct AddBookmarkView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var store: BookmarkStore
    let initialURL: String

    @State private var title = ""
    @State private var urlString = ""
    @State private var browser: TargetBrowser = .defaultBrowser
    @State private var folder = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField("タイトル", text: $title)
                TextField("URL", text: $urlString)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Picker("起動ブラウザ", selection: $browser) {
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
                        store.add(title: title, urlString: urlString, browser: browser, folder: folder)
                        dismiss()
                    }
                }
            }
            .onAppear {
                urlString = initialURL
            }
        }
    }
}

// MARK: - Safari画面（アプリ内）

struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}
