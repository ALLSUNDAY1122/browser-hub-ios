import UIKit
import SwiftUI
import UniformTypeIdentifiers
import WidgetKit

/// PoC-C: 共有メニュー登録。
/// Safari / Chrome / Brave の共有シートから URL とタイトルを受け取り、
/// App Groups 経由で本体アプリのブックマークへ追加する。
/// ブラウザごとに渡る情報（URLのみ / タイトル付き / テキスト混在）が違うため、
/// 取得できた生の組み合わせを画面に表示して検証できるようにする。
final class ShareViewController: UIViewController {

    override func viewDidLoad() {
        super.viewDidLoad()
        extractSharedContent { [weak self] urlString, title, rawKind in
            guard let self else { return }
            let view = ShareFormView(
                initialTitle: title,
                initialURL: urlString,
                receivedKind: rawKind,
                onSave: { [weak self] title, urlString, browser, folder, profileID in
                    let saved = BrowserHubShared.addBookmark(
                        title: title, urlString: urlString, browser: browser, folder: folder,
                        profileID: profileID
                    )
                    if saved {
                        WidgetCenter.shared.reloadAllTimelines()
                    }
                    self?.finish()
                },
                onCancel: { [weak self] in
                    self?.finish()
                },
                onOpen: { [weak self] urlString in
                    #if !PUBLIC_BUILD
                    self?.openInMainApp(urlString: urlString)
                    #endif
                }
            )
            let host = UIHostingController(rootView: view)
            self.addChild(host)
            host.view.frame = self.view.bounds
            host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            self.view.addSubview(host.view)
            host.didMove(toParent: self)
        }
    }

    #if !PUBLIC_BUILD
    /// 内部版のみ：共有URLをApp Groupへ保存し、本体アプリを起動して
    /// プロファイル選択画面を出させる。http/https以外は開かない。
    private func openInMainApp(urlString: String) {
        guard BrowserHubShared.savePendingShareOpen(urlString: urlString),
              let deepLink = BrowserHubShared.shareOpenDeepLink else {
            finish()
            return
        }
        // Share ExtensionからはextensionContext.openが効かないため、
        // レスポンダチェーン経由で本体アプリのURLスキームを開く。
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication {
                application.open(deepLink, options: [:]) { [weak self] _ in
                    self?.finish()
                }
                return
            }
            responder = current.next
        }
        finish()
    }
    #endif

    private func finish() {
        extensionContext?.completeRequest(returningItems: nil)
    }

    /// 共有された URL / タイトルを取り出す。
    /// 優先順位: public.url → public.plain-text 中のURL → attributedContentText。
    /// タイトルは item の attributedTitle を優先し、なければ空（保存時にURLで代用）。
    private func extractSharedContent(completion: @escaping (String, String, String) -> Void) {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else {
            completion("", "", "inputItemsなし")
            return
        }
        var title = ""
        var providers: [NSItemProvider] = []
        for item in items {
            if title.isEmpty, let attributed = item.attributedTitle?.string {
                title = attributed
            }
            if title.isEmpty, let content = item.attributedContentText?.string,
               URLConversion.normalizedURL(from: content) == nil {
                title = content
            }
            providers.append(contentsOf: item.attachments ?? [])
        }

        if let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.url.identifier) }) {
            provider.loadItem(forTypeIdentifier: UTType.url.identifier) { item, _ in
                let urlString = (item as? URL)?.absoluteString ?? ""
                DispatchQueue.main.async {
                    completion(urlString, title, "public.url")
                }
            }
            return
        }

        if let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) }) {
            provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) { item, _ in
                let text = (item as? String) ?? ""
                let urlString = Self.firstURL(in: text) ?? text
                DispatchQueue.main.async {
                    completion(urlString, title, "public.plain-text")
                }
            }
            return
        }

        completion("", title, "URL/テキストなし")
    }

    private static func firstURL(in text: String) -> String? {
        let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
        let range = NSRange(text.startIndex..., in: text)
        return detector?.firstMatch(in: text, range: range)?.url?.absoluteString
    }
}

struct ShareFormView: View {
    @State var title: String
    @State var urlString: String
    let receivedKind: String
    @State private var browser: TargetBrowser = .defaultBrowser
    @State private var folder = ""
    @State private var profileID: UUID?

    private let profiles = BrowserHubShared.loadProfiles()

    let onSave: (String, String, TargetBrowser, String, UUID?) -> Void
    let onCancel: () -> Void
    let onOpen: (String) -> Void

    init(initialTitle: String, initialURL: String, receivedKind: String,
         onSave: @escaping (String, String, TargetBrowser, String, UUID?) -> Void,
         onCancel: @escaping () -> Void,
         onOpen: @escaping (String) -> Void = { _ in }) {
        _title = State(initialValue: initialTitle)
        _urlString = State(initialValue: initialURL)
        self.receivedKind = receivedKind
        self.onSave = onSave
        self.onCancel = onCancel
        self.onOpen = onOpen
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("受け取った内容（検証用）") {
                    Text("取得形式: \(receivedKind)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    TextField("タイトル", text: $title)
                    TextField("URL", text: $urlString)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                #if !PUBLIC_BUILD
                Section("今すぐ開く（内部版）") {
                    Button {
                        onOpen(urlString)
                    } label: {
                        Label("共有URLを開くプロファイルを選ぶ", systemImage: "person.crop.circle.badge.checkmark")
                    }
                    .disabled(URLConversion.webURL(from: urlString) == nil)
                    Text("本体アプリが開き、開く前にプロファイル（色＋名前）を選べます。ブックマークには保存されません。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                #endif
                Section("登録設定") {
                    Picker("開くプロファイル", selection: $profileID) {
                        ForEach(profiles) { profile in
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
            }
            .navigationTitle("マルチアカウントへ保存")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("キャンセル") { onCancel() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { onSave(title, urlString, browser, folder, profileID) }
                        .disabled(urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                if profileID == nil { profileID = profiles.first?.id }
            }
        }
    }
}
