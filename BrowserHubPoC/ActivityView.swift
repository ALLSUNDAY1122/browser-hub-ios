import SwiftUI

/// 全プロファイルの状況確認画面。
/// 上部に共有ボード（全プロファイル共通のメモ・状況・指示）を置き、
/// どのプロファイルから開いても同じ内容が見える。
/// 下部では別プロファイルで開いているタブ（スナップショット・タイトル・更新時刻）を
/// 一覧し、タップでそのタブへ移動できる。状況はテキストで共有もできる。
struct ActivityView: View {
    @ObservedObject var tabStore: TabStore
    @ObservedObject var profileStore: ProfileStore
    @ObservedObject var boardStore: BoardStore
    @Environment(\.dismiss) private var dismiss

    @State private var boardText = ""
    @State private var boardKind: BoardEntryKind = .note
    @State private var boardTargetID: UUID?

    private var currentProfile: BrowserProfile? {
        profileStore.profile(for: tabStore.selectedProfileID) ?? profileStore.profiles.first
    }

    var body: some View {
        NavigationStack {
            List {
                boardSection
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

    // MARK: - 共有ボード（アプリの中で相互に共有する場所）

    private var boardSection: some View {
        Section {
            Picker("種類", selection: $boardKind) {
                ForEach(BoardEntryKind.allCases, id: \.self) { kind in
                    Text(kind.rawValue).tag(kind)
                }
            }
            .pickerStyle(.segmented)

            Picker("宛先", selection: $boardTargetID) {
                Text("全体").tag(UUID?.none)
                ForEach(profileStore.profiles) { profile in
                    Text(profile.name).tag(Optional(profile.id))
                }
            }

            HStack(spacing: 8) {
                TextField("メモ・状況・指示を書く", text: $boardText, axis: .vertical)
                    .lineLimit(1...3)
                Button("書く") {
                    boardStore.add(
                        text: boardText,
                        kind: boardKind,
                        authorProfile: currentProfile,
                        targetProfileID: boardTargetID
                    )
                    boardText = ""
                }
                .disabled(BoardEntry.sanitizedText(boardText).isEmpty)
            }

            if boardStore.entries.isEmpty {
                Text("まだ書き込みがありません。ここに書くと、どのプロファイルから開いても同じ内容が見えます。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(boardStore.entries) { entry in
                boardRowWithActions(entry)
            }
        } header: {
            Text("共有ボード（全プロファイル共通）")
        } footer: {
            #if !PUBLIC_BUILD
            Text("書いた内容はこの端末の中に保存され、プロファイルを切り替えても同じものが見えます。エージェント連携を有効にすると、各項目の1行目（件名）と種類・時刻がエージェント側にも写ります。2行目以降は「外部共有可」にした項目だけ写ります（行を右へスワイプで切り替え）。1行目には、エージェントに見せてよい内容だけ書いてください。送信を有効にしていないプロファイルの項目は写りません。")
            #else
            Text("書いた内容はこの端末の中に保存され、プロファイルを切り替えても同じものが見えます。")
            #endif
        }
    }

    @ViewBuilder
    private func boardRowWithActions(_ entry: BoardEntry) -> some View {
        #if !PUBLIC_BUILD
        boardRow(entry)
            .swipeActions(edge: .leading) {
                Button {
                    boardStore.toggleExternalShare(entry)
                } label: {
                    Label(
                        entry.isExternallyShared ? "外部共有をやめる" : "外部共有可にする",
                        systemImage: entry.isExternallyShared ? "lock" : "lock.open"
                    )
                }
                .tint(entry.isExternallyShared ? .gray : .blue)
            }
            .swipeActions(edge: .trailing) {
                Button("削除", role: .destructive) {
                    boardStore.delete(entry)
                }
            }
        #else
        boardRow(entry)
            .swipeActions(edge: .trailing) {
                Button("削除", role: .destructive) {
                    boardStore.delete(entry)
                }
            }
        #endif
    }

    private func boardRow(_ entry: BoardEntry) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Button {
                boardStore.toggleDone(entry)
            } label: {
                Image(systemName: entry.isDone ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(entry.isDone ? .green : .secondary)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Label(entry.kind.rawValue, systemImage: entry.kind.systemImage)
                        .font(.caption.weight(.semibold))
                    Text("\(entry.authorName) → \(targetName(for: entry))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(ActivitySummary.relativeTimeText(from: entry.createdAt, to: Date()))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(entry.text)
                    .strikethrough(entry.isDone)
                    .foregroundStyle(entry.isDone ? .secondary : .primary)
                #if !PUBLIC_BUILD
                if entry.isExternallyShared {
                    Text("外部共有可（本文もエージェントへ送ります）")
                        .font(.caption2)
                        .foregroundStyle(.blue)
                }
                #endif
            }
        }
    }

    private func targetName(for entry: BoardEntry) -> String {
        guard let targetID = entry.targetProfileID else { return "全体" }
        return profileStore.profile(for: targetID)?.name ?? "全体"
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
