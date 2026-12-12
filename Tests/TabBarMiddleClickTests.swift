import AppKit
import XCTest
@testable import MacFileWindows

final class TabBarMiddleClickTests: XCTestCase {

    // MARK: - Policy Unit Tests

    func testMiddleClickPolicyOnlyMatchesButtonNumber2() {
        XCTAssertFalse(TabMiddleClickPolicy.isMiddleClick(buttonNumber: 0)) // 左键
        XCTAssertFalse(TabMiddleClickPolicy.isMiddleClick(buttonNumber: 1)) // 右键
        XCTAssertTrue(TabMiddleClickPolicy.isMiddleClick(buttonNumber: 2))  // 中键
        XCTAssertFalse(TabMiddleClickPolicy.isMiddleClick(buttonNumber: 3)) // 侧键后退
        XCTAssertFalse(TabMiddleClickPolicy.isMiddleClick(buttonNumber: 4)) // 侧键前进
    }

    func testMiddleClickPolicyChecksPressReleaseBoundsAndCanClose() {
        XCTAssertTrue(
            TabMiddleClickPolicy.shouldCloseOnMiddleMouseUp(
                buttonNumber: 2,
                wasPressedInside: true,
                isUpInsideBounds: true,
                canClose: true
            )
        )
        // 按下后移出标签外松开不关闭
        XCTAssertFalse(
            TabMiddleClickPolicy.shouldCloseOnMiddleMouseUp(
                buttonNumber: 2,
                wasPressedInside: true,
                isUpInsideBounds: false,
                canClose: true
            )
        )
        // 只剩最后一个标签页时沿用不可关闭规则
        XCTAssertFalse(
            TabMiddleClickPolicy.shouldCloseOnMiddleMouseUp(
                buttonNumber: 2,
                wasPressedInside: true,
                isUpInsideBounds: true,
                canClose: false
            )
        )
        // 侧键不触发关闭
        XCTAssertFalse(
            TabMiddleClickPolicy.shouldCloseOnMiddleMouseUp(
                buttonNumber: 3,
                wasPressedInside: true,
                isUpInsideBounds: true,
                canClose: true
            )
        )
    }

    // MARK: - TabBarView Event Routing Tests

    @MainActor
    func testMiddleClickClosesInactiveTabWithoutSelectingIt() throws {
        let (window, tabBar) = makeHostedTabBar()
        let tab1 = TabState(initialURL: URL(fileURLWithPath: "/tmp/tab1"))
        let tab2 = TabState(initialURL: URL(fileURLWithPath: "/tmp/tab2"))
        let tab3 = TabState(initialURL: URL(fileURLWithPath: "/tmp/tab3"))

        var selectedIDs: [UUID] = []
        var closedIDs: [UUID] = []
        tabBar.onSelectTab = { selectedIDs.append($0) }
        tabBar.onCloseTab = { closedIDs.append($0) }

        tabBar.update(tabs: [tab1, tab2, tab3], activeTabID: tab1.id)
        tabBar.layoutSubtreeIfNeeded()

        let chips = findTabChipViews(in: tabBar)
        XCTAssertEqual(chips.count, 3)

        // 中键点击第 2 个非激活后台标签页
        let secondChip = chips[1]
        let centerInWindow = secondChip.convert(NSPoint(x: secondChip.bounds.midX, y: secondChip.bounds.midY), to: nil)
        let targetView = try XCTUnwrap(tabBar.hitTest(tabBar.convert(centerInWindow, from: nil)))

        let downEvent = try makeOtherMouseEvent(type: .otherMouseDown, location: centerInWindow, buttonNumber: 2, windowNumber: window.windowNumber)
        let upEvent = try makeOtherMouseEvent(type: .otherMouseUp, location: centerInWindow, buttonNumber: 2, windowNumber: window.windowNumber)
        targetView.otherMouseDown(with: downEvent)
        targetView.otherMouseUp(with: upEvent)

        XCTAssertEqual(closedIDs, [tab2.id], "应精准关闭鼠标中键命中的后台标签页")
        XCTAssertTrue(selectedIDs.isEmpty, "中键关闭后台标签页不应先切换激活它")
    }

    @MainActor
    func testSideMouseButtonsDoNotCloseOrSelectTab() throws {
        let (window, tabBar) = makeHostedTabBar()
        let tab1 = TabState(initialURL: URL(fileURLWithPath: "/tmp/tab1"))
        let tab2 = TabState(initialURL: URL(fileURLWithPath: "/tmp/tab2"))

        var selectedIDs: [UUID] = []
        var closedIDs: [UUID] = []
        tabBar.onSelectTab = { selectedIDs.append($0) }
        tabBar.onCloseTab = { closedIDs.append($0) }

        tabBar.update(tabs: [tab1, tab2], activeTabID: tab1.id)
        tabBar.layoutSubtreeIfNeeded()

        let chips = findTabChipViews(in: tabBar)
        let secondChip = chips[1]
        let centerInWindow = secondChip.convert(NSPoint(x: secondChip.bounds.midX, y: secondChip.bounds.midY), to: nil)
        let targetView = try XCTUnwrap(tabBar.hitTest(tabBar.convert(centerInWindow, from: nil)))

        for sideButton in [3, 4] {
            let down = try makeOtherMouseEvent(type: .otherMouseDown, location: centerInWindow, buttonNumber: sideButton, windowNumber: window.windowNumber)
            let up = try makeOtherMouseEvent(type: .otherMouseUp, location: centerInWindow, buttonNumber: sideButton, windowNumber: window.windowNumber)
            targetView.otherMouseDown(with: down)
            targetView.otherMouseUp(with: up)
        }

        XCTAssertTrue(closedIDs.isEmpty)
        XCTAssertTrue(selectedIDs.isEmpty)
    }

    @MainActor
    func testMiddleClickOnLastRemainingTabDoesNotClose() throws {
        let (window, tabBar) = makeHostedTabBar()
        let onlyTab = TabState(initialURL: URL(fileURLWithPath: "/tmp/only"))

        var closedIDs: [UUID] = []
        tabBar.onCloseTab = { closedIDs.append($0) }

        tabBar.update(tabs: [onlyTab], activeTabID: onlyTab.id)
        tabBar.layoutSubtreeIfNeeded()

        let chips = findTabChipViews(in: tabBar)
        XCTAssertEqual(chips.count, 1)

        let chip = chips[0]
        let centerInWindow = chip.convert(NSPoint(x: chip.bounds.midX, y: chip.bounds.midY), to: nil)
        let targetView = try XCTUnwrap(tabBar.hitTest(tabBar.convert(centerInWindow, from: nil)))

        let down = try makeOtherMouseEvent(type: .otherMouseDown, location: centerInWindow, buttonNumber: 2, windowNumber: window.windowNumber)
        let up = try makeOtherMouseEvent(type: .otherMouseUp, location: centerInWindow, buttonNumber: 2, windowNumber: window.windowNumber)
        targetView.otherMouseDown(with: down)
        targetView.otherMouseUp(with: up)

        XCTAssertTrue(closedIDs.isEmpty, "只剩最后一个标签页时中键点击应与关闭按钮一致，不关闭标签页")
    }

    @MainActor
    func testLeftClickSelectsTabWithoutClosingAndDragOutCancelsMiddleClick() throws {
        let (window, tabBar) = makeHostedTabBar()
        let tab1 = TabState(initialURL: URL(fileURLWithPath: "/tmp/tab1"))
        let tab2 = TabState(initialURL: URL(fileURLWithPath: "/tmp/tab2"))

        var selectedIDs: [UUID] = []
        var closedIDs: [UUID] = []
        tabBar.onSelectTab = { selectedIDs.append($0) }
        tabBar.onCloseTab = { closedIDs.append($0) }

        tabBar.update(tabs: [tab1, tab2], activeTabID: tab1.id)
        tabBar.layoutSubtreeIfNeeded()

        let chips = findTabChipViews(in: tabBar)
        let secondChip = chips[1]
        let centerInWindow = secondChip.convert(NSPoint(x: secondChip.bounds.midX, y: secondChip.bounds.midY), to: nil)
        let outsideInWindow = NSPoint(x: centerInWindow.x, y: centerInWindow.y + 80)
        let targetView = try XCTUnwrap(tabBar.hitTest(tabBar.convert(centerInWindow, from: nil)))

        // 中键按下后拖到标签外松开：取消关闭
        let down = try makeOtherMouseEvent(type: .otherMouseDown, location: centerInWindow, buttonNumber: 2, windowNumber: window.windowNumber)
        let upOutside = try makeOtherMouseEvent(type: .otherMouseUp, location: outsideInWindow, buttonNumber: 2, windowNumber: window.windowNumber)
        targetView.otherMouseDown(with: down)
        targetView.otherMouseUp(with: upOutside)
        XCTAssertTrue(closedIDs.isEmpty)

        // 左键点击正常切换标签页
        let leftDown = try XCTUnwrap(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: centerInWindow,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 2,
            clickCount: 1,
            pressure: 1.0
        ))
        targetView.mouseDown(with: leftDown)
        XCTAssertEqual(selectedIDs, [tab2.id])
        XCTAssertTrue(closedIDs.isEmpty)
    }

    // MARK: - Helpers

    @MainActor
    private func makeHostedTabBar() -> (NSWindow, TabBarView) {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 40),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let tabBar = TabBarView(frame: NSRect(x: 0, y: 0, width: 720, height: Theme.Layout.tabBarHeight))
        window.contentView = tabBar
        return (window, tabBar)
    }

    @MainActor
    private func findTabChipViews(in tabBar: TabBarView) -> [NSView] {
        guard let stack = tabBar.subviews.compactMap({ $0 as? NSStackView }).first else {
            return []
        }
        return stack.arrangedSubviews
    }

    private func makeOtherMouseEvent(
        type: NSEvent.EventType,
        location: NSPoint,
        buttonNumber: Int,
        windowNumber: Int
    ) throws -> NSEvent {
        guard let event = NSEvent.mouseEvent(
            with: type,
            location: location,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: type == .otherMouseDown ? 1.0 : 0.0
        ) else {
            XCTFail("Failed to synthesize mouse event")
            throw NSError(domain: "TabBarMiddleClickTests", code: 1)
        }
        guard let cgEvent = event.cgEvent?.copy() else {
            XCTFail("Failed to copy CGEvent")
            throw NSError(domain: "TabBarMiddleClickTests", code: 2)
        }
        cgEvent.setIntegerValueField(.mouseEventButtonNumber, value: Int64(buttonNumber))
        guard let finalEvent = NSEvent(cgEvent: cgEvent) else {
            XCTFail("Failed to build NSEvent from CGEvent")
            throw NSError(domain: "TabBarMiddleClickTests", code: 3)
        }
        return finalEvent
    }
}
