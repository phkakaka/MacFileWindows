import AppKit
import XCTest
@testable import MacFileWindows

final class SidebarBehaviorTests: XCTestCase {
    private var suiteName: String!
    private var isolatedDefaults: UserDefaults!

    override func setUpWithError() throws {
        suiteName = "MacFileWindows.SidebarTests.\(UUID().uuidString)"
        isolatedDefaults = UserDefaults(suiteName: suiteName)
        isolatedDefaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDownWithError() throws {
        if let suiteName {
            isolatedDefaults?.removePersistentDomain(forName: suiteName)
        }
    }

    // MARK: - Problem 2: Directory Tree Scroll Policy

    func testSidebarTreeScrollPolicySkipsRevealWhenURLUnchanged() {
        let dirA = URL(fileURLWithPath: "/Users/tester/Documents")
        let dirASlash = URL(fileURLWithPath: "/Users/tester/Documents/")
        let dirB = URL(fileURLWithPath: "/Users/tester/Downloads")

        XCTAssertTrue(SidebarTreeScrollPolicy.shouldReveal(targetURL: dirA, lastRevealedURL: nil))
        XCTAssertFalse(SidebarTreeScrollPolicy.shouldReveal(targetURL: dirA, lastRevealedURL: dirA))
        XCTAssertFalse(SidebarTreeScrollPolicy.shouldReveal(targetURL: dirASlash, lastRevealedURL: dirA))
        XCTAssertTrue(SidebarTreeScrollPolicy.shouldReveal(targetURL: dirB, lastRevealedURL: dirA))
    }

    func testSidebarTreeScrollPolicyRespectsVisibilityAndUserTreeSelection() {
        let visibleRect = NSRect(x: 0, y: 100, width: 220, height: 260)
        let insideRow = NSRect(x: 0, y: 150, width: 220, height: 25)
        let outsideRow = NSRect(x: 0, y: 20, width: 220, height: 25)

        // 目录树自身点选绝不强制滚动
        XCTAssertFalse(
            SidebarTreeScrollPolicy.shouldScrollRowToVisible(
                rowRect: outsideRow,
                visibleRect: visibleRect,
                triggeredByTreeSelection: true
            )
        )
        // 行已完全在可视区域内时不滚动
        XCTAssertFalse(
            SidebarTreeScrollPolicy.shouldScrollRowToVisible(
                rowRect: insideRow,
                visibleRect: visibleRect,
                triggeredByTreeSelection: false
            )
        )
        // 外部导航到不可见行时滚动到可见
        XCTAssertTrue(
            SidebarTreeScrollPolicy.shouldScrollRowToVisible(
                rowRect: outsideRow,
                visibleRect: visibleRect,
                triggeredByTreeSelection: false
            )
        )
    }

    @MainActor
    func testSidebarDoesNotSnapBackTreeScrollOnRepeatedSameURLSync() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 260, height: 620),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let sidebar = SidebarView(frame: NSRect(x: 0, y: 0, width: 260, height: 620), userDefaults: isolatedDefaults)
        window.contentView = sidebar
        sidebar.layoutSubtreeIfNeeded()

        let homeURL = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        sidebar.updateActiveURL(homeURL)
        let scrollCallsAfterInitial = sidebar.treeScrollCallCount

        // 模拟用户拖动目录树滚动条向下滚动
        sidebar.scrollTreeToOffsetY(75)
        let scrolledOffset = sidebar.treeScrollOffsetY

        // 模拟同目录刷新 / QuickAccess 变更重复触发 updateActiveURL(同一目录)
        sidebar.updateActiveURL(homeURL)
        sidebar.updateActiveURL(homeURL)

        XCTAssertEqual(sidebar.treeScrollCallCount, scrollCallsAfterInitial, "同目录重复同步不应触发 scrollRowToVisible")
        XCTAssertEqual(sidebar.treeScrollOffsetY, scrolledOffset, accuracy: 0.5, "目录树滚动位置不应被弹回")
    }

    // MARK: - Feature 3: Resizable Quick Access / Tree Split Policy & Persistence

    func testSidebarSplitLayoutPolicyClampsHeightWithinSafeBounds() {
        let totalHeight: CGFloat = 600
        let divider: CGFloat = SidebarSplitLayoutPolicy.dividerThickness

        let tooSmall = SidebarSplitLayoutPolicy.clampedQuickSectionHeight(
            desired: 20,
            totalHeight: totalHeight,
            dividerThickness: divider
        )
        XCTAssertEqual(tooSmall, SidebarSplitLayoutPolicy.minQuickSectionHeight)

        let tooLarge = SidebarSplitLayoutPolicy.clampedQuickSectionHeight(
            desired: 580,
            totalHeight: totalHeight,
            dividerThickness: divider
        )
        XCTAssertEqual(
            tooLarge,
            totalHeight - divider - SidebarSplitLayoutPolicy.minTreeSectionHeight
        )

        let normal = SidebarSplitLayoutPolicy.clampedQuickSectionHeight(
            desired: 280,
            totalHeight: totalHeight,
            dividerThickness: divider
        )
        XCTAssertEqual(normal, 280)
    }

    func testSidebarSplitLayoutPolicyHandlesCompactContainerGracefully() {
        let bounds = SidebarSplitLayoutPolicy.heightBounds(totalHeight: 160, dividerThickness: 7)
        XCTAssertGreaterThanOrEqual(bounds.lowerBound, 0)
        XCTAssertLessThanOrEqual(bounds.upperBound, 153)
        XCTAssertLessThanOrEqual(bounds.lowerBound, bounds.upperBound)
    }

    func testSidebarSplitLayoutPolicyPersistsAndLoadsSavedHeight() {
        // 首次缺省返回默认高度
        XCTAssertEqual(
            SidebarSplitLayoutPolicy.loadSavedHeight(defaults: isolatedDefaults),
            SidebarSplitLayoutPolicy.defaultQuickSectionHeight
        )

        // 低于最小高度的值被忽略
        SidebarSplitLayoutPolicy.saveHeight(30, defaults: isolatedDefaults)
        XCTAssertEqual(
            SidebarSplitLayoutPolicy.loadSavedHeight(defaults: isolatedDefaults),
            SidebarSplitLayoutPolicy.defaultQuickSectionHeight
        )

        // 保存有效高度并读回
        SidebarSplitLayoutPolicy.saveHeight(312, defaults: isolatedDefaults)
        XCTAssertEqual(
            SidebarSplitLayoutPolicy.loadSavedHeight(defaults: isolatedDefaults),
            312
        )
    }

    @MainActor
    func testSidebarRestoresSavedSplitHeightOnInitWithoutTriggeringTreeScroll() {
        SidebarSplitLayoutPolicy.saveHeight(300, defaults: isolatedDefaults)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 260, height: 680),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let sidebar = SidebarView(frame: NSRect(x: 0, y: 0, width: 260, height: 680), userDefaults: isolatedDefaults)
        window.contentView = sidebar
        sidebar.layoutSubtreeIfNeeded()

        XCTAssertEqual(sidebar.currentQuickSectionHeight, 300, accuracy: 2.0)
        XCTAssertEqual(sidebar.treeScrollCallCount, 0)

        // 调整高度后应平滑 clamp 并保持不触发目录树滚动
        sidebar.applyQuickSectionHeight(180)
        sidebar.layoutSubtreeIfNeeded()
        XCTAssertEqual(sidebar.currentQuickSectionHeight, 180, accuracy: 2.0)
        XCTAssertEqual(sidebar.treeScrollCallCount, 0)
    }
}
