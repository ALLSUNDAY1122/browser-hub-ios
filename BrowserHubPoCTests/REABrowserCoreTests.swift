#if !PUBLIC_BUILD
import XCTest
@testable import BrowserHubPoC

/// REA browser-core JavaScriptCore bridge tests (internal trial).
/// Mirrors the key assertions of the account01 JS suite (12 tests)
/// through the Swift bridge. Run in the internal build's test step.
@MainActor
final class REABrowserCoreTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("rea-browser-core-tests-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    func testRecordVisitAndSuggest() throws {
        let core = try XCTUnwrap(REABrowserCore(profileID: "p1", directory: directory))
        XCTAssertTrue(core.recordVisit(url: "https://example.com/a", day: 100))
        XCTAssertTrue(core.recordVisit(url: "https://example.com/a#frag", day: 101))
        let suggestions = core.suggest(limit: 5)
        XCTAssertEqual(suggestions.count, 1)
        XCTAssertEqual(suggestions.first?.url, "https://example.com/a")
        XCTAssertEqual(suggestions.first?.visitCount, 2)
    }

    func testCredentialsNeverPersist() throws {
        let core = try XCTUnwrap(REABrowserCore(profileID: "p1", directory: directory))
        XCTAssertTrue(core.recordVisit(
            url: "https://user:secret@example.com/a", day: 100))
        XCTAssertNotNil(core.snapshot())
        let files = try FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil)
        XCTAssertFalse(files.isEmpty)
        for file in files {
            let data = try Data(contentsOf: file)
            XCTAssertNil(data.range(of: Data("secret".utf8)))
        }
    }

    func testSnapshotRestoreAndProfileMismatch() throws {
        let core = try XCTUnwrap(REABrowserCore(profileID: "p1", directory: directory))
        XCTAssertTrue(core.openTab(url: "https://example.com/b#/inbox"))
        XCTAssertNotNil(core.snapshot())
        XCTAssertEqual(
            REABrowserCore.restoreDecision(profileID: "p1", directory: directory),
            "offer")
        XCTAssertEqual(
            REABrowserCore.restoreDecision(profileID: "p2", directory: directory),
            "profile-mismatch")
    }

    func testBadURLQuarantined() throws {
        let core = try XCTUnwrap(REABrowserCore(profileID: "p1", directory: directory))
        XCTAssertFalse(core.recordVisit(url: "not a url", day: 100))
        XCTAssertTrue(core.suggest(limit: 5).isEmpty)
    }
}
#endif
