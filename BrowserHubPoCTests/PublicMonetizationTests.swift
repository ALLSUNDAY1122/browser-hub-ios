import XCTest
@testable import BrowserHubPoC

/// 公開版の課金ゲートと外部リンク着地バナーのテスト。
final class PublicMonetizationTests: XCTestCase {

    // MARK: - 課金ゲート（プロファイル数）

    func testGateInternalBuildIsUnlimited() {
        for count in [0, 1, 2, 3, 10] {
            XCTAssertTrue(
                ProfileLimitGate.canAddProfile(currentCount: count, isUnlocked: false, isPublicBuild: false),
                "内部版は件数\(count)でも追加できる"
            )
        }
    }

    func testGatePublicBuildAllowsUpToFreeLimit() {
        XCTAssertTrue(ProfileLimitGate.canAddProfile(currentCount: 0, isUnlocked: false, isPublicBuild: true))
        XCTAssertTrue(ProfileLimitGate.canAddProfile(currentCount: 1, isUnlocked: false, isPublicBuild: true))
        XCTAssertFalse(ProfileLimitGate.canAddProfile(currentCount: 2, isUnlocked: false, isPublicBuild: true))
    }

    func testGatePublicBuildBlocksBeyondFreeLimitWithoutPurchase() {
        // 内部版から移行して既に上限を超えていても、新規作成だけが止まる
        XCTAssertFalse(ProfileLimitGate.canAddProfile(currentCount: 3, isUnlocked: false, isPublicBuild: true))
        XCTAssertFalse(ProfileLimitGate.canAddProfile(currentCount: 5, isUnlocked: false, isPublicBuild: true))
    }

    func testGatePublicBuildUnlockedIsUnlimited() {
        for count in [0, 2, 3, 10] {
            XCTAssertTrue(
                ProfileLimitGate.canAddProfile(currentCount: count, isUnlocked: true, isPublicBuild: true),
                "購入済みは件数\(count)でも追加できる"
            )
        }
    }

    func testFreeProfileLimitIsTwo() {
        XCTAssertEqual(ProfileLimitGate.freeProfileLimit, 2)
    }

    // MARK: - 着地バナー判定

    func testBannerHiddenWithoutNotice() {
        XCTAssertFalse(LandingBanner.shouldShow(notice: nil, currentTabID: UUID(), now: Date()))
        XCTAssertFalse(LandingBanner.shouldShow(notice: nil, currentTabID: nil, now: Date()))
    }

    func testBannerShownForLandingTabWithinDuration() {
        let tabID = UUID()
        let shownAt = Date(timeIntervalSince1970: 1000)
        let notice = LandingNotice(profileID: UUID(), tabID: tabID, shownAt: shownAt)
        XCTAssertTrue(LandingBanner.shouldShow(notice: notice, currentTabID: tabID, now: shownAt))
        XCTAssertTrue(LandingBanner.shouldShow(
            notice: notice, currentTabID: tabID, now: shownAt.addingTimeInterval(2.4)
        ))
    }

    func testBannerHiddenAfterDuration() {
        let tabID = UUID()
        let shownAt = Date(timeIntervalSince1970: 1000)
        let notice = LandingNotice(profileID: UUID(), tabID: tabID, shownAt: shownAt)
        XCTAssertFalse(LandingBanner.shouldShow(
            notice: notice, currentTabID: tabID, now: shownAt.addingTimeInterval(2.5)
        ))
        XCTAssertFalse(LandingBanner.shouldShow(
            notice: notice, currentTabID: tabID, now: shownAt.addingTimeInterval(10)
        ))
    }

    func testBannerHiddenForOtherTab() {
        let shownAt = Date(timeIntervalSince1970: 1000)
        let notice = LandingNotice(profileID: UUID(), tabID: UUID(), shownAt: shownAt)
        XCTAssertFalse(LandingBanner.shouldShow(notice: notice, currentTabID: UUID(), now: shownAt))
        XCTAssertFalse(LandingBanner.shouldShow(notice: notice, currentTabID: nil, now: shownAt))
    }

    func testBannerHiddenBeforeShownAt() {
        let tabID = UUID()
        let shownAt = Date(timeIntervalSince1970: 1000)
        let notice = LandingNotice(profileID: UUID(), tabID: tabID, shownAt: shownAt)
        XCTAssertFalse(LandingBanner.shouldShow(
            notice: notice, currentTabID: tabID, now: shownAt.addingTimeInterval(-1)
        ))
    }

    // MARK: - TabStoreの着地通知

    @MainActor
    func testDeepLinkLandingSetsNoticeButTabSwitchDoesNot() {
        let store = TabStore()
        let profileID = UUID()
        let tab = store.openOrActivate(profileID: profileID, urlString: "https://example.com/")
        XCTAssertNotNil(tab)
        // 通常のタブ作成・切替では着地通知は作られない
        XCTAssertNil(store.landingNotice)
        if let tab {
            store.activate(tab)
        }
        XCTAssertNil(store.landingNotice)

        // 外部リンク着地でのみ通知が作られる
        let now = Date(timeIntervalSince1970: 2000)
        store.noteDeepLinkLanding(profileID: profileID, tabID: tab!.id, now: now)
        XCTAssertEqual(store.landingNotice?.tabID, tab!.id)
        XCTAssertEqual(store.landingNotice?.profileID, profileID)
        XCTAssertTrue(LandingBanner.shouldShow(
            notice: store.landingNotice, currentTabID: store.activeTabID, now: now
        ))

        store.clearLandingNotice()
        XCTAssertNil(store.landingNotice)
    }
}
