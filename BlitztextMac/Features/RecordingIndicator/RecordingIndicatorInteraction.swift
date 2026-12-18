import Foundation

/// A meeting and a dictation running inside it have independent visibility.
enum RecordingIndicatorSession: Hashable {
    case dictation(UUID)
    case meeting(UUID)
}

/// What the pill menu offers to mark during a meeting, taken when the menu opens.
struct RecordingIndicatorSpeakerMarking: Equatable {
    let meetingID: UUID
    /// The recording's file time when the menu opened.
    let time: TimeInterval
    let names: [String]
}

struct RecordingIndicatorVisibility {
    private var hidden: Set<RecordingIndicatorSession> = []

    mutating func synchronize(dictation: UUID?, meeting: UUID?) {
        var live: Set<RecordingIndicatorSession> = []
        if let dictation { live.insert(.dictation(dictation)) }
        if let meeting { live.insert(.meeting(meeting)) }
        hidden.formIntersection(live)
    }

    mutating func hide(_ session: RecordingIndicatorSession) { hidden.insert(session) }

    func isHidden(_ session: RecordingIndicatorSession?) -> Bool {
        session.map { hidden.contains($0) } ?? false
    }
}

/// Once a gesture crossed the drag threshold, returning to its start is still a drag.
struct RecordingIndicatorDrag {
    private var start: CGPoint?
    private var origin: CGPoint = .zero
    private var movement: CGFloat = 0
    private(set) var didDrag = false
    static let threshold: CGFloat = 4

    mutating func begin(at point: CGPoint, origin: CGPoint) {
        start = point
        self.origin = origin
        movement = 0
        didDrag = false
    }

    /// Movement an event reports itself. A drag that queued up while the main thread was
    /// busy is still a drag, even if the live pointer is back where it started.
    mutating func noteMovement(_ distance: CGFloat) {
        guard start != nil else { return }
        movement += distance
        if movement >= Self.threshold { didDrag = true }
    }

    mutating func move(to point: CGPoint) -> CGPoint? {
        guard let start else { return nil }
        let dx = point.x - start.x, dy = point.y - start.y
        if hypot(dx, dy) >= Self.threshold { didDrag = true }
        guard didDrag else { return nil }
        return CGPoint(x: origin.x + dx, y: origin.y + dy)
    }

    mutating func end() -> Bool {
        let isClick = start != nil && !didDrag
        cancel()
        return isClick
    }

    mutating func cancel() {
        start = nil
        movement = 0
        didDrag = false
    }
}

enum RecordingIndicatorPlacement {
    /// Where the pill sits within a screen's visible frame, 0...1 on each axis. Applied to
    /// the screen with the pointer, so the pill keeps following the screen you work on.
    struct Saved: Codable, Equatable {
        let x: Double
        let y: Double
    }

    static func clamp(_ origin: CGPoint, size: CGSize, to frame: CGRect) -> CGPoint {
        CGPoint(
            x: min(max(origin.x, frame.minX), max(frame.minX, frame.maxX - size.width)),
            y: min(max(origin.y, frame.minY), max(frame.minY, frame.maxY - size.height))
        )
    }

    static func save(origin: CGPoint, size: CGSize, in frame: CGRect) -> Saved {
        let origin = clamp(origin, size: size, to: frame)
        return Saved(
            x: Double((origin.x - frame.minX) / max(1, frame.width - size.width)),
            y: Double((origin.y - frame.minY) / max(1, frame.height - size.height))
        )
    }

    /// The pill changes size (an error needs more room): it keeps its bottom centre, so it
    /// grows upwards and to both sides, and stays inside the visible frame.
    static func resize(_ frame: CGRect, to size: CGSize, in visible: CGRect) -> CGRect {
        let origin = clamp(CGPoint(x: frame.midX - size.width / 2, y: frame.minY), size: size, to: visible)
        return CGRect(origin: origin, size: size)
    }

    static func restore(_ saved: Saved, size: CGSize, in frame: CGRect) -> CGPoint {
        let x = saved.x.isFinite ? min(max(saved.x, 0), 1) : 0.5
        let y = saved.y.isFinite ? min(max(saved.y, 0), 1) : 0
        return clamp(CGPoint(
            x: frame.minX + CGFloat(x) * max(0, frame.width - size.width),
            y: frame.minY + CGFloat(y) * max(0, frame.height - size.height)
        ), size: size, to: frame)
    }
}

enum RecordingIndicatorNotice {
    /// How long an error stays in the pill and on the menu bar icon: about 15 characters a
    /// second to read it, at least 2.5 and at most 7 seconds.
    static func errorSeconds(for message: String) -> TimeInterval {
        min(7, max(2.5, 1 + Double(message.count) / 15))
    }
}

/// Keeps the pill's panel usable across sleep, screen changes and the setting (public
/// issue #97: after waking from sleep the pill stayed away until Blitztext restarted,
/// while dictation went on). The panel was built once and kept for the whole run; a window
/// the window server or its animations left behind after sleep was never replaced.
enum RecordingIndicatorPanelLife {
    enum Event: Equatable {
        /// The Mac woke from sleep.
        case systemWoke
        /// The displays woke from display sleep.
        case screensWoke
        /// This user session is active again (fast user switching, screen unlocked).
        case sessionBecameActive
        /// Screens were added, removed or rearranged, or the Dock or resolution changed.
        case screenParametersChanged
        /// "Aufnahmeanzeige zeigen" was switched.
        case settingChanged
    }

    enum Action: Equatable {
        /// Nothing to do.
        case keep
        /// Put the visible pill back on the screen with the pointer.
        case place
        /// Throw the panel away; the next show builds a new one. A pill that is on
        /// screen right now comes back at once in a new panel.
        case rebuild
    }

    static func action(for event: Event, hasPanel: Bool, isShowing: Bool) -> Action {
        // The next show builds a new panel anyway.
        guard hasPanel else { return .keep }
        switch event {
        case .screenParametersChanged:
            // Keep a pill that is on screen (a new panel would blink), but never keep a
            // hidden panel around a display change.
            return isShowing ? .place : .rebuild
        case .systemWoke, .screensWoke, .sessionBecameActive, .settingChanged:
            return .rebuild
        }
    }

    /// Checked once the fade-in should be over: what the panel needs so the pill really
    /// shows. `isOnScreen` is the window server's word (occlusion state); it can say no
    /// while the displays sleep, so it rebuilds only once per show.
    enum Repair: Equatable {
        case none
        /// The fade never finished; set the pill fully visible.
        case finishFade
        /// The panel is not on screen; replace it with a new one.
        case rebuild
    }

    /// How long after a show the panel is checked: the fade-in takes 0.18 s.
    static let checkDelay: Duration = .milliseconds(450)

    static func repair(isVisible: Bool, alpha: Double, isOnScreen: Bool, hasRebuilt: Bool) -> Repair {
        if !isVisible || !isOnScreen {
            return hasRebuilt ? (alpha < 0.99 ? .finishFade : .none) : .rebuild
        }
        return alpha < 0.99 ? .finishFade : .none
    }
}
