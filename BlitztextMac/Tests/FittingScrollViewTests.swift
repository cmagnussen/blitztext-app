import AppKit
import SwiftUI
import XCTest

@MainActor
final class FittingScrollViewTests: XCTestCase {
    func testLimitIsTheRoomBelowTheMenuBarIcon() {
        // 14-inch MacBook Pro at default scaling, Dock hidden: 1512 x 982, menu bar 37.
        let visible = NSRect(x: 0, y: 4, width: 1512, height: 941)
        let icon = NSRect(x: 1200, y: 945, width: 30, height: 37)
        XCTAssertEqual(PopoverHeightLimit.below(icon, visibleFrame: visible), 945 - 4 - PopoverHeightLimit.margin)
    }

    func testLimitOnASmallScreenWithTheDock() {
        // 13-inch MacBook Air at default scaling: 1470 x 956, menu bar 37, Dock 70.
        let visible = NSRect(x: 0, y: 70, width: 1470, height: 849)
        let icon = NSRect(x: 1100, y: 919, width: 30, height: 37)
        XCTAssertEqual(PopoverHeightLimit.below(icon, visibleFrame: visible), 919 - 70 - PopoverHeightLimit.margin)
    }

    func testLimitNeverDropsBelowTheMinimum() {
        let visible = NSRect(x: 0, y: 0, width: 800, height: 200)
        let icon = NSRect(x: 700, y: 200, width: 30, height: 24)
        XCTAssertEqual(PopoverHeightLimit.below(icon, visibleFrame: visible), PopoverHeightLimit.minimum)
    }

    /// Opening a list inside the content must not grow the page past the limit, and the
    /// list must stay open when the content starts to scroll (the 1.20 popover jump).
    func testContentKeepsItsStateAndScrollsOnceTallerThanTheLimit() {
        let toggle = OpenTrigger()
        let host = NSHostingView(rootView: Page(trigger: toggle, maxHeight: 500))

        settle(host)
        XCTAssertEqual(host.fittingSize.height, 400, accuracy: 1)

        toggle.isOpen = true
        settle(host)
        XCTAssertEqual(host.fittingSize.height, 500, accuracy: 1)
        XCTAssertEqual(toggle.renderedOpen, true)

        toggle.isOpen = false
        settle(host)
        XCTAssertEqual(host.fittingSize.height, 400, accuracy: 1)

        toggle.isOpen = true
        settle(host)
        XCTAssertEqual(host.fittingSize.height, 500, accuracy: 1)
        XCTAssertEqual(toggle.renderedOpen, true)
    }

    private func settle(_ host: NSView) {
        for _ in 0..<5 {
            host.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }
}

@MainActor
private final class OpenTrigger: ObservableObject {
    @Published var isOpen = false
    var renderedOpen = false
}

/// A list that keeps its open state in `@State`, as the speech model menu does.
private struct Expander: View {
    @ObservedObject var trigger: OpenTrigger
    @State private var isOpen = false

    var body: some View {
        VStack(spacing: 0) {
            Color.gray.frame(height: 400)
            if isOpen {
                Color.red.frame(height: 300)
            }
        }
        .onChange(of: trigger.isOpen) { _, open in isOpen = open }
        .onChange(of: isOpen) { _, open in trigger.renderedOpen = open }
    }
}

private struct Page: View {
    @ObservedObject var trigger: OpenTrigger
    let maxHeight: CGFloat

    var body: some View {
        FittingScrollView(maxHeight: maxHeight) {
            Expander(trigger: trigger)
        }
        .frame(width: 420)
    }
}
