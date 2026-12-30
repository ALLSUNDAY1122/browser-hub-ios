#if !PUBLIC_BUILD
import XCTest
@testable import BrowserHubPoC

/// REA collab-core JavaScriptCore bridge tests (internal trial).
@MainActor
final class REACollabCoreTests: XCTestCase {
    func testAddAndVisibleOrder() throws {
        let list = try XCTUnwrap(REACollabCore(replicaID: "a"))
        list.add(item: "tab1", after: nil)
        list.add(item: "tab2", after: "tab1")
        list.add(item: "tab3", after: "tab2")
        XCTAssertEqual(list.visible(), ["tab1", "tab2", "tab3"])
    }

    func testRemoveHidesItem() throws {
        let list = try XCTUnwrap(REACollabCore(replicaID: "a"))
        list.add(item: "tab1", after: nil)
        list.add(item: "tab2", after: "tab1")
        list.remove(item: "tab1")
        XCTAssertEqual(list.visible(), ["tab2"])
    }

    func testSnapshotRestoreRoundtrip() throws {
        let list = try XCTUnwrap(REACollabCore(replicaID: "a"))
        list.add(item: "tab1", after: nil)
        list.add(item: "tab2", after: "tab1")
        list.remove(item: "tab1")
        let snapshot = try XCTUnwrap(list.snapshot())
        XCTAssertEqual(
            REACollabCore.restoreVisible(replicaID: "b", snapshot: snapshot),
            ["tab2"])
    }

    func testCorruptSnapshotRejected() {
        XCTAssertNil(REACollabCore.restoreVisible(
            replicaID: "b", snapshot: "{\"v\":99}"))
    }
}
#endif
