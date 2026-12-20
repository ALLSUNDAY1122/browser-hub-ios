import Combine
import Foundation

// MARK: - 共有ボード（アプリの中で全プロファイルが相互に共有する場所）
//
// 目的（2026-12-19 浩平の指摘への対応）:
// - リポジトリ方式だけだと「リポジトリに書かれた内容」しか相互確認できず、
//   同じファイルへ書き込もうとして競合する心配がある。
// - そこで相互共有の本体をアプリの中に置く。共有ボードは全プロファイル共通で、
//   メモ・状況・指示を書き残すと、どのプロファイルから開いても同じ内容が見える。
//   トークンも通信も不要で、オフラインでも使える。
// - リポジトリは「端末の外にいるエージェントへ届ける鏡」として残す（AgentSync 側）。
//   アプリが書くのは activity.json と board.json だけ。
// - 第1段階（2026-12-19 3AI相談の結論）では鏡は片方向で、
//   アプリはエージェントからの指示を取り込まない（inbox なし）。
//   ボード本文は既定で鏡に出さず、メタデータだけを出す。
//   本文は項目ごとに「外部共有可」にしたものだけ出す。

// MARK: - 秘密情報らしい文字列の検査（鏡へ出す前の最終確認）

#if !PUBLIC_BUILD
/// 鏡（リポジトリ）へ出す文字列に、秘密情報らしいものが混ざっていないかを調べる。
/// 検査は補助対策であり、通過が安全性の保証にはならない。
/// 本当の防御は「出さない項目を既定にすること」（ホストのみ・本文なし）である。
/// 公開ビルドでは鏡同期自体を外すため、この検査も含めない。
enum SecretScan {
    private static let patterns: [String] = [
        // メールアドレス
        #"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#,
        // 既知のトークン接頭辞
        #"(ghp_|gho_|ghu_|ghs_|ghr_|github_pat_|sk-[A-Za-z0-9]|xox[baprs]-|AKIA[0-9A-Z]{12,})"#,
        // URLクエリに混ざる秘密らしきキー
        #"[?&](token|access_token|api_key|apikey|key|secret|password|auth)=[^&\s]+"#,
        // カード番号らしき数字列（13〜19桁、区切りあり）
        #"\b(?:\d[ -]?){12,18}\d\b"#,
        // 長い英数字列（トークン・ハッシュらしきもの）
        #"[A-Za-z0-9_\-]{40,}"#
    ]

    static func containsSecret(_ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        for pattern in patterns {
            if text.range(of: pattern, options: .regularExpression) != nil {
                return true
            }
        }
        return false
    }

    /// 秘密情報らしければ空文字を返す（項目ごと落とす）。
    static func redacted(_ text: String) -> String {
        containsSecret(text) ? "" : text
    }
}
#endif // !PUBLIC_BUILD

/// 共有ボードの書き込みの種類
enum BoardEntryKind: String, Codable, CaseIterable {
    case note = "メモ"
    case status = "状況"
    case instruction = "指示"

    var systemImage: String {
        switch self {
        case .note: return "note.text"
        case .status: return "dot.radiowaves.left.and.right"
        case .instruction: return "arrow.right.circle"
        }
    }
}

/// 共有ボードの1件。アプリ内作成とエージェント取り込みの両方で同じ形を使う。
struct BoardEntry: Identifiable, Codable, Equatable {
    var id = UUID()
    var kind: BoardEntryKind = .note
    var text: String
    /// 書いたプロファイル（アプリ内作成時）。エージェント作成時は nil。
    var authorProfileID: UUID? = nil
    /// 書いた人／エージェントの表示名（プロファイル名や "rakumail" など）
    var authorName: String
    /// 宛先プロファイル。nil は全プロファイル宛て。
    var targetProfileID: UUID? = nil
    var createdAt: Date = Date()
    var isDone: Bool = false
    /// "app" か、取り込み元のエージェント名
    var source: String = "app"
    /// 本文を鏡（リポジトリ）へ出してよいか。既定は出さない（メタデータのみ）。
    var isExternallyShared: Bool = false

    /// 共有に載せる本文を整える（前後空白を除き、500文字まで）。
    static func sanitizedText(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(trimmed.prefix(500))
    }

    /// 既存と取り込み分を統合する。同じ id は1件だけ残し、新しい順に並べて上限で切る。
    static func merged(existing: [BoardEntry], incoming: [BoardEntry], limit: Int = 200) -> [BoardEntry] {
        var seen = Set<UUID>()
        var result: [BoardEntry] = []
        for entry in existing + incoming {
            guard !seen.contains(entry.id) else { continue }
            seen.insert(entry.id)
            result.append(entry)
        }
        result.sort { $0.createdAt > $1.createdAt }
        if result.count > limit {
            result.removeLast(result.count - limit)
        }
        return result
    }
}

extension BoardEntry {
    private enum CodingKeys: String, CodingKey {
        case id, kind, text, authorProfileID, authorName, targetProfileID, createdAt, isDone, source, isExternallyShared
    }

    /// エージェントが書いたJSONでも読めるよう、欠けた項目は既定値で補う。
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try container.decodeIfPresent(BoardEntryKind.self, forKey: .kind) ?? .note
        text = try container.decodeIfPresent(String.self, forKey: .text) ?? ""
        authorProfileID = try container.decodeIfPresent(UUID.self, forKey: .authorProfileID)
        source = try container.decodeIfPresent(String.self, forKey: .source) ?? "app"
        authorName = try container.decodeIfPresent(String.self, forKey: .authorName) ?? source
        targetProfileID = try container.decodeIfPresent(UUID.self, forKey: .targetProfileID)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        isDone = try container.decodeIfPresent(Bool.self, forKey: .isDone) ?? false
        isExternallyShared = try container.decodeIfPresent(Bool.self, forKey: .isExternallyShared) ?? false
    }
}

/// 共有ボードの保存と操作。保存先は App Group の UserDefaults（将来ウィジェットからも読める）。
/// 第1段階ではエージェントからの取り込み（inbox）は行わない。
@MainActor
final class BoardStore: ObservableObject {
    @Published var entries: [BoardEntry] = [] {
        didSet { Self.save(entries) }
    }

    private static let storageKey = "browserHub.sharedBoard.v1"

    init() {
        entries = Self.load()
    }

    var openEntries: [BoardEntry] {
        entries.filter { !$0.isDone }
    }

    func add(
        text: String,
        kind: BoardEntryKind,
        authorProfile: BrowserProfile?,
        targetProfileID: UUID?
    ) {
        let body = BoardEntry.sanitizedText(text)
        guard !body.isEmpty else { return }
        let entry = BoardEntry(
            kind: kind,
            text: body,
            authorProfileID: authorProfile?.id,
            authorName: authorProfile?.name ?? "アプリ",
            targetProfileID: targetProfileID,
            source: "app"
        )
        entries = BoardEntry.merged(existing: entries, incoming: [entry])
    }

    func toggleDone(_ entry: BoardEntry) {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        entries[index].isDone.toggle()
    }

    func delete(_ entry: BoardEntry) {
        entries.removeAll(where: { $0.id == entry.id })
    }

    #if !PUBLIC_BUILD
    /// 本文を鏡へ出してよいかを切り替える（既定は出さない）。
    /// 公開ビルドでは鏡同期がないため、この操作自体を含めない。
    func toggleExternalShare(_ entry: BoardEntry) {
        guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        entries[index].isExternallyShared.toggle()
    }
    #endif

    // MARK: - 永続化（テスト可能な純粋関数）

    nonisolated static func encode(_ entries: [BoardEntry]) -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try? encoder.encode(entries)
    }

    nonisolated static func decode(_ data: Data?) -> [BoardEntry] {
        guard let data else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([BoardEntry].self, from: data)) ?? []
    }

    private static func load() -> [BoardEntry] {
        decode(BrowserHubShared.defaults.data(forKey: storageKey))
    }

    private static func save(_ entries: [BoardEntry]) {
        BrowserHubShared.defaults.set(encode(entries), forKey: storageKey)
    }
}

#if !PUBLIC_BUILD
/// 共有ボードをエージェントへ届けるための送信形（board.json）。
/// 既定はメタデータのみ（本文は出さない）。本文は「外部共有可」にした項目だけ出す。
/// 件名（本文の1行目）にも秘密情報検査をかける。プロファイル名は表示名で解決し、UUIDは載せない。
/// 公開ビルドでは鏡同期を外すため、この送信形も含めない
/// （共有ボード自体はローカルメモとして公開版にも残る）。
struct BoardSyncPayload: Codable, Equatable {
    struct EntryInfo: Codable, Equatable {
        var id: String
        var kind: String
        /// 本文の1行目（60文字まで）。秘密情報らしければ空。
        var subject: String
        var authorName: String
        /// 書き手の種別。"app" はアプリ内で書かれたもの。
        var writerKind: String
        var targetProfileName: String
        var createdAt: String
        var isDone: Bool
        var source: String
        /// 本文を出したかどうか
        var bodyShared: Bool
        /// 「外部共有可」の項目だけ本文が入る。それ以外は空。
        var text: String
    }

    var generatedAt: String
    /// 秘密情報検査で落とした項目数（件名・本文）
    var blockedCount: Int
    var entries: [EntryInfo]

    /// 件名を取り出す（1行目、60文字まで）。
    static func subjectText(from text: String) -> String {
        let firstLine = text
            .split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            .first.map(String.init) ?? ""
        return String(firstLine.trimmingCharacters(in: .whitespaces).prefix(60))
    }

    /// syncEnabledProfileIDs が渡された場合、送信を有効にしていないプロファイルの
    /// 項目は鏡に出さない（書いたプロファイルが送信オフ、または宛先が
    /// 特定の送信オフプロファイルの項目）。設定画面の「オフのプロファイルは
    /// 鏡に一切出ません」をボード側でも守るため。
    /// nil の場合は絞り込みなし（テスト用）。
    static func make(
        entries: [BoardEntry],
        profiles: [BrowserProfile],
        syncEnabledProfileIDs: Set<UUID>? = nil,
        now: Date = Date()
    ) -> BoardSyncPayload {
        let formatter = ISO8601DateFormatter()
        let names = Dictionary(uniqueKeysWithValues: profiles.map { ($0.id, $0.name) })
        var blocked = 0
        let visibleEntries = entries.filter { entry in
            guard let syncEnabledProfileIDs else { return true }
            if let authorID = entry.authorProfileID, !syncEnabledProfileIDs.contains(authorID) {
                return false
            }
            if let targetID = entry.targetProfileID, !syncEnabledProfileIDs.contains(targetID) {
                return false
            }
            return true
        }
        let infos = visibleEntries.prefix(100).map { entry -> EntryInfo in
            let rawSubject = subjectText(from: entry.text)
            let subject = SecretScan.redacted(rawSubject)
            if subject.isEmpty && !rawSubject.isEmpty { blocked += 1 }
            var body = ""
            if entry.isExternallyShared {
                let rawBody = BoardEntry.sanitizedText(entry.text)
                body = SecretScan.redacted(rawBody)
                if body.isEmpty && !rawBody.isEmpty { blocked += 1 }
            }
            return EntryInfo(
                id: entry.id.uuidString,
                kind: entry.kind.rawValue,
                subject: subject,
                authorName: SecretScan.redacted(entry.authorName),
                writerKind: entry.source == "app" ? "app" : "agent",
                targetProfileName: entry.targetProfileID.flatMap { names[$0] } ?? "全体",
                createdAt: formatter.string(from: entry.createdAt),
                isDone: entry.isDone,
                source: entry.source,
                bodyShared: entry.isExternallyShared && !body.isEmpty,
                text: body
            )
        }
        return BoardSyncPayload(
            generatedAt: formatter.string(from: now),
            blockedCount: blocked,
            entries: Array(infos)
        )
    }
}
#endif // !PUBLIC_BUILD
