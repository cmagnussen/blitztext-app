import AppKit
import SwiftUI

/// Shows its content at its own height and scrolls only when that is taller than
/// `maxHeight`, so a popover sized by its content stays on the screen.
///
/// The content always sits in the same scroll view. An earlier version swapped between the
/// bare content and a scroll view around it; the swap gave the content a new identity, so
/// state inside it (the open speech model list) and the measured height belonged to
/// different copies. The list stayed open, the height check never fired again, and the
/// popover grew past the screen: macOS then moved it to the left and cut off its header.
struct FittingScrollView<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder let content: Content

    /// Nil until the first layout: the scroll view then takes the content's own height.
    @State private var contentHeight: CGFloat?

    var body: some View {
        ScrollView(.vertical) {
            content
                .fixedSize(horizontal: false, vertical: true)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: contentHeight.map { min($0, maxHeight) })
    }
}

/// How tall the menu window may be below the menu bar icon.
enum PopoverHeightLimit {
    /// The popover's arrow, its distance to the menu bar and to the bottom of the screen.
    static let margin: CGFloat = 40
    static let minimum: CGFloat = 320

    /// Room below `anchor` (the menu bar icon's window, in screen coordinates) on a screen
    /// whose usable area is `visibleFrame`.
    static func below(_ anchor: NSRect, visibleFrame: NSRect) -> CGFloat {
        let top = min(anchor.minY, visibleFrame.maxY)
        return max(minimum, top - visibleFrame.minY - margin)
    }

    /// Before the popover has been shown once: the screen with the menu bar.
    static var onMainScreen: CGFloat {
        guard let screen = NSScreen.main else { return 800 }
        return below(NSRect(x: 0, y: screen.visibleFrame.maxY, width: 0, height: 0), visibleFrame: screen.visibleFrame)
    }
}
