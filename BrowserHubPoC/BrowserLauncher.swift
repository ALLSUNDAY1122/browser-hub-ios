import Foundation
import UIKit

/// PoC-A: ブラウザ指定起動の実行部（UIKit依存）。
/// URL変換そのものは Shared/BookmarkShared.swift の URLConversion に置き、
/// 本体・Share Extension・Widget で共有する。
enum BrowserLauncher {

    static func normalizedURL(from text: String) -> URL? {
        URLConversion.normalizedURL(from: text)
    }

    static func launchURL(for target: TargetBrowser, input: URL) -> URL? {
        URLConversion.launchURL(for: target, input: input)
    }

    /// 指定ブラウザがインストール済みかを canOpenURL で確認する。
    /// LSApplicationQueriesSchemes に未宣言のスキームは常に false になる点に注意。
    static func isInstalled(_ target: TargetBrowser) -> Bool {
        guard let probe = target.probeScheme,
              let url = URL(string: "\(probe)://") else {
            return true // 標準ブラウザは常にあるものとして扱う
        }
        return UIApplication.shared.canOpenURL(url)
    }

    /// 指定ブラウザでURLを開く。結果（開けたか）を completion で返す。
    /// open は LSApplicationQueriesSchemes の制約を受けないため、
    /// canOpenURL が false でも試行自体は可能。PoCでは両方を記録する。
    static func open(_ input: URL, in target: TargetBrowser, completion: @escaping (Bool) -> Void) {
        guard let launch = launchURL(for: target, input: input) else {
            completion(false)
            return
        }
        UIApplication.shared.open(launch, options: [:]) { success in
            completion(success)
        }
    }
}

/// PoCの検証ログ1件分
struct LaunchLogEntry: Identifiable, Codable {
    var id = UUID()
    var date: Date
    var browser: String
    var inputURL: String
    var launchURL: String
    var canOpen: Bool
    var openSucceeded: Bool

    var summaryLine: String {
        let formatter = ISO8601DateFormatter()
        return [
            formatter.string(from: date),
            browser,
            "canOpen=\(canOpen)",
            "open=\(openSucceeded)",
            inputURL,
            "->",
            launchURL
        ].joined(separator: " | ")
    }
}
