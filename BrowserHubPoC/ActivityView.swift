import SwiftUI

/// 全プロファイルの状況確認画面。
/// 別プロファイルで開いているタブ（スナップショット・タイトル・更新時刻）を
/// 一覧し、タップでそのタブへ移動できる。状況はテキストで共有もできる。
struct ActivityView: View {
    @ObservedObject var tabStore: TabStore
    @ObservedObject var profileStore: ProfileStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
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
                                dismiss()
                            } label: {
                                activityRow(tab: tab, profile: profile)
                            }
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
                        }
                    }
                }
            }
            .navigationTitle("全プロファイルの状況")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    ShareLink(item: summaryText) {
                        Label("状況を共有", systemImage: "square.and.arrow.up")
                    }
                }
            }
            .onAppear {
                tabStore.captureAllSnapshots()
            }
        }
    }

    private var summaryText: String {
        ActivitySummary.text(
            profiles: profileStore.profiles,
            tabs: tabStore.tabs,
            activeTabID: tabStore.activeTabID
        )
    }

    private func activityRow(tab: BrowserTab, profile: BrowserProfile) -> some View {
        HStack(spacing: 10) {
            thumbnail(for: tab)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(tab.displayTitle)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if tab.id == tabStore.activeTabID {
                        Text("表示中")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(profile.color)
                    }
                }
                Text(tab.url?.host ?? tab.urlString)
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
    private func thumbnail(for tab: BrowserTab) -> some View {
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
}
