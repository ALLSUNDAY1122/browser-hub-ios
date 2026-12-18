import WidgetKit
import SwiftUI

/// PoC-D: ホーム画面ウィジェット。
/// 先頭4件のブックマークを表示し、タップで本体アプリ経由（browserhub://open?id=...）
/// 指定ブラウザを起動する。ウィジェットから他アプリのURLスキームは直接開けないため、
/// 本体画面が一瞬見えるかどうか、起動までの体感速度を検証する。
struct BookmarkEntry: TimelineEntry {
    let date: Date
    let bookmarks: [Bookmark]
}

struct BookmarkProvider: TimelineProvider {
    func placeholder(in context: Context) -> BookmarkEntry {
        BookmarkEntry(date: Date(), bookmarks: [
            Bookmark(title: "ChatGPT", urlString: "https://chatgpt.com/", browser: .brave, folder: "AI"),
            Bookmark(title: "GitHub", urlString: "https://github.com/", browser: .chrome, folder: "仕事")
        ])
    }

    func getSnapshot(in context: Context, completion: @escaping (BookmarkEntry) -> Void) {
        completion(BookmarkEntry(date: Date(), bookmarks: Array(BrowserHubShared.loadBookmarks().prefix(4))))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BookmarkEntry>) -> Void) {
        let entry = BookmarkEntry(date: Date(), bookmarks: Array(BrowserHubShared.loadBookmarks().prefix(4)))
        // 本体・共有メニュー側が変更時に reloadAllTimelines を呼ぶため、定期更新は控えめにする
        let next = Calendar.current.date(byAdding: .hour, value: 1, to: Date()) ?? Date()
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

struct BrowserHubWidgetView: View {
    let entry: BookmarkEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Browser Hub")
                .font(.headline)
            if entry.bookmarks.isEmpty {
                Text("ブックマークがありません")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(entry.bookmarks) { bookmark in
                    if let link = BrowserHubShared.deepLink(for: bookmark) {
                        Link(destination: link) {
                            HStack(spacing: 6) {
                                Image(systemName: "globe")
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(bookmark.title)
                                        .font(.subheadline)
                                        .lineLimit(1)
                                    Text(profileName(for: bookmark))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(4)
    }

    /// v2: 開く先は外部ブラウザではなくプロファイルのタブ。
    private func profileName(for bookmark: Bookmark) -> String {
        let profiles = BrowserHubShared.loadProfiles()
        return profiles.first(where: { $0.id == bookmark.profileID })?.name
            ?? profiles.first?.name ?? "メイン"
    }
}

struct BrowserHubWidget: Widget {
    let kind = "BrowserHubWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: BookmarkProvider()) { entry in
            BrowserHubWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Browser Hub")
        .description("ブックマークをタップしてプロファイルのタブで開きます")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct BrowserHubWidgetBundle: WidgetBundle {
    var body: some Widget {
        BrowserHubWidget()
    }
}
