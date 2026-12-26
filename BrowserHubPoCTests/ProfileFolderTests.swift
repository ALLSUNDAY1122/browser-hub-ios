import XCTest
@testable import BrowserHubPoC

/// プロファイルのフォルダ分けと、旧データ互換のテスト。
final class ProfileFolderTests: XCTestCase {

    func testOldProfileJSONWithoutFolderIDDecodes() throws {
        // フォルダ機能より前に保存された形式（folderIDキーなし）
        let id = UUID()
        let json = """
        [{"id":"\(id.uuidString)","name":"個人","colorName":"blue"}]
        """
        let decoded = try JSONDecoder().decode([BrowserProfile].self, from: Data(json.utf8))
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded.first?.id, id)
        XCTAssertEqual(decoded.first?.name, "個人")
        XCTAssertNil(decoded.first?.folderID)
    }

    func testProfileWithFolderRoundTrips() throws {
        let folder = ProfileFolder(name: "仕事用")
        var profile = BrowserProfile(name: "アカウントA", colorName: "purple")
        profile.folderID = folder.id
        let data = try JSONEncoder().encode([profile])
        let decoded = try JSONDecoder().decode([BrowserProfile].self, from: data)
        XCTAssertEqual(decoded, [profile])
        XCTAssertEqual(decoded.first?.folderID, folder.id)
        // データストア識別子はフォルダ移動で変わらない
        XCTAssertEqual(decoded.first?.dataStoreIdentifier, profile.id)
    }

    func testGroupingSeparatesFolderAndUngrouped() {
        let folder = ProfileFolder(name: "AI")
        var inside = BrowserProfile(name: "中", colorName: "blue")
        inside.folderID = folder.id
        let outside = BrowserProfile(name: "外", colorName: "green")
        var orphan = BrowserProfile(name: "孤児", colorName: "pink")
        orphan.folderID = UUID() // 存在しないフォルダ
        let profiles = [inside, outside, orphan]

        XCTAssertEqual(ProfileGrouping.profiles(profiles, in: folder).map(\.name), ["中"])
        XCTAssertEqual(
            ProfileGrouping.ungrouped(profiles, folders: [folder]).map(\.name),
            ["外", "孤児"]
        )
    }

    func testFolderCodableRoundTrip() throws {
        let folder = ProfileFolder(name: "副業", isCollapsed: true)
        let data = try JSONEncoder().encode([folder])
        let decoded = try JSONDecoder().decode([ProfileFolder].self, from: data)
        XCTAssertEqual(decoded, [folder])
    }
}
