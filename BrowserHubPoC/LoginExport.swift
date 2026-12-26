#if !PUBLIC_BUILD
import CommonCrypto
import CryptoKit
import Foundation
import Security
import SwiftUI
import UIKit
import WebKit

// ログイン状態（Cookie）の書き出し。内部版専用。
// 公開版（PUBLIC_BUILD）ではこのファイル全体がコンパイル対象から外れる。
// 書き出しファイルはパスワードで暗号化し、平文では一切出力しない。
// 形式はWindows版と共通（multiaccount-migration v1）。

// MARK: - 共通形式（平文ペイロード）

struct MigrationCookie: Equatable, Sendable {
    var name: String
    var value: String
    var domain: String
    var path: String
    /// UNIX秒。セッションCookie（期限なし）は nil で、JSONでは null になる。
    var expires: Int64?
    var secure: Bool
    var httpOnly: Bool
}

extension MigrationCookie: Codable {
    private enum CodingKeys: String, CodingKey {
        case name, value, domain, path, expires, secure, httpOnly
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        value = try container.decode(String.self, forKey: .value)
        domain = try container.decode(String.self, forKey: .domain)
        path = try container.decode(String.self, forKey: .path)
        expires = try container.decodeIfPresent(Int64.self, forKey: .expires)
        secure = try container.decode(Bool.self, forKey: .secure)
        httpOnly = try container.decode(Bool.self, forKey: .httpOnly)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(value, forKey: .value)
        try container.encode(domain, forKey: .domain)
        try container.encode(path, forKey: .path)
        // キーを省略せず、期限なしは null として書き出す（共通形式の仕様）。
        try container.encode(expires, forKey: .expires)
        try container.encode(secure, forKey: .secure)
        try container.encode(httpOnly, forKey: .httpOnly)
    }
}

struct MigrationProfile: Equatable, Sendable {
    var name: String
    /// プロファイルの色名（blue / orange / green / purple / pink / gray）。
    var color: String
    /// フォルダ名。フォルダなしは nil で、JSONでは null になる。
    var folder: String?
    var cookies: [MigrationCookie]
}

extension MigrationProfile: Codable {
    private enum CodingKeys: String, CodingKey {
        case name, color, folder, cookies
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        color = try container.decode(String.self, forKey: .color)
        folder = try container.decodeIfPresent(String.self, forKey: .folder)
        cookies = try container.decode([MigrationCookie].self, forKey: .cookies)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(color, forKey: .color)
        // キーを省略せず、フォルダなしは null として書き出す（共通形式の仕様）。
        try container.encode(folder, forKey: .folder)
        try container.encode(cookies, forKey: .cookies)
    }
}

struct MigrationPayload: Codable, Equatable, Sendable {
    /// ISO8601形式の書き出し日時。
    var exportedAt: String
    var profiles: [MigrationProfile]
}

/// 暗号化済みファイルそのもの（JSON）。
/// ciphertext は「暗号文本体＋16バイトの認証タグ」の連結をbase64化したもの。
/// nonce（iv）は分離して保持する。
struct MigrationEnvelope: Codable, Equatable, Sendable {
    var format: String
    var version: Int
    var kdf: String
    var iterations: Int
    var salt: String
    var iv: String
    var ciphertext: String
}

// MARK: - 暗号化

enum LoginExportError: LocalizedError {
    case randomGenerationFailed
    case keyDerivationFailed
    case encryptionFailed
    case invalidEnvelope
    case decryptionFailed

    var errorDescription: String? {
        switch self {
        case .randomGenerationFailed:
            return "安全な乱数を生成できませんでした。もう一度試してください。"
        case .keyDerivationFailed:
            return "暗号化の準備に失敗しました。もう一度試してください。"
        case .encryptionFailed:
            return "暗号化に失敗しました。もう一度試してください。"
        case .invalidEnvelope:
            return "書き出しファイルの形式が正しくありません。"
        case .decryptionFailed:
            return "復号に失敗しました。パスワードが違うか、ファイルが壊れています。"
        }
    }
}

enum LoginExportCrypto {
    static let formatName = "multiaccount-migration"
    static let formatVersion = 1
    static let kdfName = "PBKDF2-HMAC-SHA256"
    static let iterations = 600_000
    static let saltLength = 16
    static let nonceLength = 12
    static let keyLength = 32
    static let tagLength = 16

    /// ペイロードをJSON化して暗号化し、封筒JSONのデータを返す。
    static func encrypt(payload: MigrationPayload, password: String) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let plaintext = try encoder.encode(payload)
        return try encryptData(plaintext, password: password)
    }

    /// salt / nonceData はテスト用の固定値注入。通常は nil で乱数を使う。
    static func encryptData(
        _ plaintext: Data,
        password: String,
        salt: Data? = nil,
        nonceData: Data? = nil
    ) throws -> Data {
        let saltData = try salt ?? randomBytes(count: saltLength)
        let ivData = try nonceData ?? randomBytes(count: nonceLength)
        let key = try deriveKey(password: password, salt: saltData, iterations: iterations)
        let nonce: AES.GCM.Nonce
        do {
            nonce = try AES.GCM.Nonce(data: ivData)
        } catch {
            throw LoginExportError.encryptionFailed
        }
        let sealed: AES.GCM.SealedBox
        do {
            sealed = try AES.GCM.seal(plaintext, using: key, nonce: nonce)
        } catch {
            throw LoginExportError.encryptionFailed
        }
        // 共通形式：暗号文本体の末尾に16バイトの認証タグを連結する。
        var ciphertext = sealed.ciphertext
        ciphertext.append(sealed.tag)
        let envelope = MigrationEnvelope(
            format: formatName,
            version: formatVersion,
            kdf: kdfName,
            iterations: iterations,
            salt: saltData.base64EncodedString(),
            iv: ivData.base64EncodedString(),
            ciphertext: ciphertext.base64EncodedString()
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(envelope)
    }

    /// 封筒JSONを復号して平文データを返す（検証・テスト用）。
    static func decryptData(_ envelopeData: Data, password: String) throws -> Data {
        let envelope: MigrationEnvelope
        do {
            envelope = try JSONDecoder().decode(MigrationEnvelope.self, from: envelopeData)
        } catch {
            throw LoginExportError.invalidEnvelope
        }
        guard envelope.format == formatName,
              envelope.version == formatVersion,
              envelope.kdf == kdfName,
              envelope.iterations > 0,
              let saltData = Data(base64Encoded: envelope.salt),
              let ivData = Data(base64Encoded: envelope.iv),
              let ciphertext = Data(base64Encoded: envelope.ciphertext),
              ciphertext.count > tagLength
        else {
            throw LoginExportError.invalidEnvelope
        }
        let key = try deriveKey(
            password: password,
            salt: saltData,
            iterations: envelope.iterations
        )
        // 末尾16バイトが認証タグ、それより前が暗号文本体。
        let body = ciphertext.prefix(ciphertext.count - tagLength)
        let tag = ciphertext.suffix(tagLength)
        do {
            let nonce = try AES.GCM.Nonce(data: ivData)
            let sealed = try AES.GCM.SealedBox(
                nonce: nonce,
                ciphertext: Data(body),
                tag: Data(tag)
            )
            return try AES.GCM.open(sealed, using: key)
        } catch {
            throw LoginExportError.decryptionFailed
        }
    }

    /// PBKDF2-HMAC-SHA256（パスワードはUTF-8、鍵32バイト）。
    static func deriveKey(password: String, salt: Data, iterations: Int) throws -> SymmetricKey {
        // utf8CString は末尾に NUL を含むため取り除く。
        let passwordBytes = Array(password.utf8CString.dropLast())
        let saltBytes = [UInt8](salt)
        var derived = [UInt8](repeating: 0, count: keyLength)
        let status = CCKeyDerivationPBKDF(
            CCPBKDFAlgorithm(kCCPBKDF2),
            passwordBytes,
            passwordBytes.count,
            saltBytes,
            saltBytes.count,
            CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
            UInt32(iterations),
            &derived,
            derived.count
        )
        guard status == kCCSuccess else {
            throw LoginExportError.keyDerivationFailed
        }
        return SymmetricKey(data: Data(derived))
    }

    private static func randomBytes(count: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        guard status == errSecSuccess else {
            throw LoginExportError.randomGenerationFailed
        }
        return Data(bytes)
    }
}

// MARK: - Cookie収集

enum LoginExportCollector {
    /// 全プロファイルのCookieを集めてペイロードを作る。
    /// Cookieの値はログにも画面にも出さない。
    @MainActor
    static func collect(
        profiles: [BrowserProfile],
        folders: [ProfileFolder],
        now: Date = Date()
    ) async -> MigrationPayload {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        var migrationProfiles: [MigrationProfile] = []
        for profile in profiles {
            let cookies = await allCookies(for: profile)
            let folderName = profile.folderID.flatMap { folderID in
                folders.first(where: { $0.id == folderID })?.name
            }
            migrationProfiles.append(
                MigrationProfile(
                    name: profile.name,
                    color: profile.colorName,
                    folder: folderName,
                    cookies: cookies
                        .map(migrationCookie(from:))
                        .sorted {
                            ($0.domain, $0.path, $0.name) < ($1.domain, $1.path, $1.name)
                        }
                )
            )
        }
        return MigrationPayload(
            exportedAt: formatter.string(from: now),
            profiles: migrationProfiles
        )
    }

    static func migrationCookie(from cookie: HTTPCookie) -> MigrationCookie {
        MigrationCookie(
            name: cookie.name,
            value: cookie.value,
            domain: cookie.domain,
            path: cookie.path,
            expires: cookie.expiresDate.map { Int64($0.timeIntervalSince1970) },
            secure: cookie.isSecure,
            httpOnly: cookie.isHTTPOnly
        )
    }

    @MainActor
    private static func allCookies(for profile: BrowserProfile) async -> [HTTPCookie] {
        let store = WKWebsiteDataStore(forIdentifier: profile.dataStoreIdentifier)
        return await withCheckedContinuation { continuation in
            store.httpCookieStore.getAllCookies { cookies in
                continuation.resume(returning: cookies)
            }
        }
    }
}

// MARK: - 書き出し画面

private struct ExportFileItem: Identifiable {
    let url: URL
    var id: String { url.path }
}

/// 共有シート。終了（保存・送信・キャンセル）したら一時ファイルを消す。
private struct ExportShareSheet: UIViewControllerRepresentable {
    let fileURL: URL
    var onFinish: () -> Void

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(
            activityItems: [fileURL],
            applicationActivities: nil
        )
        controller.completionWithItemsHandler = { _, _, _, _ in
            onFinish()
        }
        return controller
    }

    func updateUIViewController(
        _ uiViewController: UIActivityViewController,
        context: Context
    ) {}
}

/// ログイン状態の書き出し画面（内部版のみ）。
struct LoginExportView: View {
    @ObservedObject var profileStore: ProfileStore
    @Environment(\.dismiss) private var dismiss

    @State private var password = ""
    @State private var confirmPassword = ""
    @State private var isExporting = false
    @State private var errorMessage: String?
    @State private var exportFile: ExportFileItem?
    @State private var exportedSummary: String?

    private var validationMessage: String? {
        if password.count < 8 {
            return "パスワードは8文字以上にしてください。"
        }
        if password != confirmPassword {
            return "確認用パスワードが一致しません。"
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("書き出す内容") {
                    Text("全プロファイル（\(profileStore.profiles.count)件）の名前・色・フォルダと、各プロファイルのCookieを、パスワードで暗号化した1ファイルに書き出します。")
                    Text("Cookie中心の移行です。localStorageなどCookie以外の保存データに依存するサイトは、移行先で再ログインが必要な場合があります。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("書き出したファイルは、ログイン状態そのものです。パスワードと同じ扱いで保管し、信頼できる相手以外へ送らないでください。パスワードを忘れると復号できません。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("暗号化パスワード") {
                    SecureField("パスワード（8文字以上）", text: $password)
                        .textContentType(.newPassword)
                        .autocorrectionDisabled()
                    SecureField("確認のためもう一度", text: $confirmPassword)
                        .textContentType(.newPassword)
                        .autocorrectionDisabled()
                    if !password.isEmpty, let validationMessage {
                        Text(validationMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Button {
                        export()
                    } label: {
                        HStack {
                            Text("暗号化して書き出す")
                            if isExporting {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isExporting || validationMessage != nil)
                    if let exportedSummary {
                        Text(exportedSummary)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("ログイン状態を書き出す")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("閉じる") { dismiss() }
                        .disabled(isExporting)
                }
            }
            .sheet(item: $exportFile) { item in
                ExportShareSheet(fileURL: item.url) {
                    // 共有が終わったら一時ファイル（暗号化済み）を消す。
                    try? FileManager.default.removeItem(at: item.url)
                    exportFile = nil
                }
            }
        }
    }

    private func export() {
        guard validationMessage == nil, !isExporting else { return }
        isExporting = true
        errorMessage = nil
        exportedSummary = nil
        let profiles = profileStore.profiles
        let folders = profileStore.folders
        let exportPassword = password
        Task {
            do {
                let payload = await LoginExportCollector.collect(
                    profiles: profiles,
                    folders: folders
                )
                let cookieCount = payload.profiles.reduce(0) { $0 + $1.cookies.count }
                // 鍵導出（60万回）は画面を止めないよう別タスクで行う。
                let data = try await Task.detached(priority: .userInitiated) {
                    try LoginExportCrypto.encrypt(
                        payload: payload,
                        password: exportPassword
                    )
                }.value
                let fileURL = try writeTemporaryFile(data: data)
                password = ""
                confirmPassword = ""
                exportedSummary =
                    "\(payload.profiles.count)プロファイル・Cookie \(cookieCount)件を暗号化しました。保存先を選んでください。"
                exportFile = ExportFileItem(url: fileURL)
            } catch {
                errorMessage =
                    (error as? LocalizedError)?.errorDescription
                    ?? "書き出しに失敗しました。もう一度試してください。"
            }
            isExporting = false
        }
    }

    private func writeTemporaryFile(data: Data) throws -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let fileName = "multiaccount-export-\(formatter.string(from: Date())).multiaccount"
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(fileName)
        try data.write(to: fileURL, options: [.atomic])
        // 端末ロック中は読めない保護をかける（共有はロック解除中に行う）。
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.complete],
            ofItemAtPath: fileURL.path
        )
        return fileURL
    }
}
#endif
