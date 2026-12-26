#if !PUBLIC_BUILD
import XCTest
@testable import BrowserHubPoC

/// ログイン状態書き出し（内部版のみ）の共通形式テスト。
/// 暗号ベクトルは Node.js crypto（pbkdf2Sync + aes-256-gcm）で生成し、
/// PBKDF2の鍵は Python hashlib.pbkdf2_hmac でも一致を確認した既知値。
/// Windows版と同じ形式で復号できることを、ここで固定する。
final class LoginExportTests: XCTestCase {

    private let vectorPassword = "test-password-123"
    private let vectorSalt = Data((0..<16).map { UInt8($0) })
    private let vectorNonce = Data((16..<28).map { UInt8($0) })
    private let vectorPlaintext =
        Data(#"{"exportedAt":"2026-12-26T00:00:00Z","profiles":[]}"#.utf8)
    private let vectorCiphertextBase64 =
        "aezAk8LTzfNkmSp4nJLWfuLdB98TIzc9rBHpSGBLnAOGR/jExCLKgFractHcU4smWazXzZPBxMu/d2bqzEcy/zRU7A=="

    func testEnvelopeMatchesCommonFormatVector() throws {
        let data = try LoginExportCrypto.encryptData(
            vectorPlaintext,
            password: vectorPassword,
            salt: vectorSalt,
            nonceData: vectorNonce
        )
        let envelope = try JSONDecoder().decode(MigrationEnvelope.self, from: data)
        XCTAssertEqual(envelope.format, "multiaccount-migration")
        XCTAssertEqual(envelope.version, 1)
        XCTAssertEqual(envelope.kdf, "PBKDF2-HMAC-SHA256")
        XCTAssertEqual(envelope.iterations, 600_000)
        XCTAssertEqual(envelope.salt, "AAECAwQFBgcICQoLDA0ODw==")
        XCTAssertEqual(envelope.iv, "EBESExQVFhcYGRob")
        XCTAssertEqual(Data(base64Encoded: envelope.salt)?.count, 16)
        XCTAssertEqual(Data(base64Encoded: envelope.iv)?.count, 12)
        // ciphertext は暗号文本体＋末尾16バイトの認証タグ。
        XCTAssertEqual(envelope.ciphertext, vectorCiphertextBase64)
        XCTAssertEqual(
            Data(base64Encoded: envelope.ciphertext)?.count,
            vectorPlaintext.count + 16
        )
    }

    func testDecryptRoundTripAndWrongPasswordFails() throws {
        let data = try LoginExportCrypto.encryptData(
            vectorPlaintext,
            password: vectorPassword,
            salt: vectorSalt,
            nonceData: vectorNonce
        )
        let decrypted = try LoginExportCrypto.decryptData(
            data,
            password: vectorPassword
        )
        XCTAssertEqual(decrypted, vectorPlaintext)
        XCTAssertThrowsError(
            try LoginExportCrypto.decryptData(data, password: "wrong-password")
        )
    }

    func testPayloadEncodesNullFolderAndNullExpires() throws {
        let payload = MigrationPayload(
            exportedAt: "2026-12-26T00:00:00Z",
            profiles: [
                MigrationProfile(
                    name: "個人",
                    color: "blue",
                    folder: nil,
                    cookies: [
                        MigrationCookie(
                            name: "session",
                            value: "dummy",
                            domain: "example.com",
                            path: "/",
                            expires: nil,
                            secure: true,
                            httpOnly: true
                        )
                    ]
                ),
                MigrationProfile(
                    name: "仕事",
                    color: "green",
                    folder: "業務",
                    cookies: [
                        MigrationCookie(
                            name: "pref",
                            value: "dummy",
                            domain: ".example.com",
                            path: "/app",
                            expires: 1_800_000_000,
                            secure: false,
                            httpOnly: false
                        )
                    ]
                )
            ]
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let json = String(decoding: try encoder.encode(payload), as: UTF8.self)
        // キーを省略せず null として出す（共通形式の仕様）。
        XCTAssertTrue(json.contains(#""folder":null"#), json)
        XCTAssertTrue(json.contains(#""expires":null"#), json)
        XCTAssertTrue(json.contains(#""folder":"業務""#), json)
        XCTAssertTrue(json.contains(#""expires":1800000000"#), json)
        // 往復しても同じ内容に戻る。
        let decoded = try JSONDecoder().decode(
            MigrationPayload.self,
            from: Data(json.utf8)
        )
        XCTAssertEqual(decoded, payload)
    }

    func testCookieMapping() throws {
        let cookie = try XCTUnwrap(
            HTTPCookie(properties: [
                .name: "session",
                .value: "dummy",
                .domain: "example.com",
                .path: "/",
                .expires: Date(timeIntervalSince1970: 1_800_000_000),
                .secure: "TRUE"
            ])
        )
        let mapped = LoginExportCollector.migrationCookie(from: cookie)
        XCTAssertEqual(mapped.name, "session")
        XCTAssertEqual(mapped.domain, "example.com")
        XCTAssertEqual(mapped.path, "/")
        XCTAssertEqual(mapped.expires, 1_800_000_000)
        XCTAssertTrue(mapped.secure)
    }
}
#endif
