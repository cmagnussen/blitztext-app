import Foundation

/// How often each mode ran on this Mac, so the main page can show the most used modes
/// and put the rest behind "Weitere Modi". The counts stay in this Mac's UserDefaults;
/// nothing leaves the device.
struct ModeUsage: Equatable {
    static let defaultsKey = "modeUsageCounts"
    /// Rows the main page shows before "Weitere Modi".
    static let mainPageRows = 4

    private(set) var counts: [String: Int]

    init(counts: [String: Int] = [:]) {
        self.counts = counts
    }

    /// The old local Blitztext counts as Blitztext, which replaced it in the menu.
    static func key(for type: WorkflowType) -> String {
        type == .localTapTalk ? WorkflowType.tapTalk.rawValue : type.rawValue
    }

    func count(for type: WorkflowType) -> Int {
        counts[Self.key(for: type)] ?? 0
    }

    /// Counts one run of the mode. Counts of modes that no longer exist are dropped.
    mutating func record(_ type: WorkflowType, existing modes: [WorkflowType]) {
        let keys = Set(modes.map(Self.key(for:)))
        counts = counts.filter { keys.contains($0.key) }
        let key = Self.key(for: type)
        guard keys.contains(key) else { return }
        let current = counts[key] ?? 0
        counts[key] = current == Int.max ? current : current + 1
    }

    /// The rows of the main page and the modes behind "Weitere Modi".
    ///
    /// The main page gets the most used modes; equal counts keep the order of `modes`,
    /// so a new install shows the first ones. Both parts keep the order of `modes`: a mode
    /// that gets used more only moves when it enters or leaves the main page, rows never
    /// swap places among themselves. One mode more than fits shows on the main page
    /// instead of a "Weitere Modi" row for a single mode (same height).
    func split(_ modes: [WorkflowType], rows: Int = mainPageRows) -> (main: [WorkflowType], more: [WorkflowType]) {
        guard modes.count > rows + 1 else { return (modes, []) }
        let ranked = modes.enumerated().sorted { lhs, rhs in
            let left = count(for: lhs.element), right = count(for: rhs.element)
            return left != right ? left > right : lhs.offset < rhs.offset
        }
        let chosen = Set(ranked.prefix(rows).map(\.offset))
        let main = modes.enumerated().filter { chosen.contains($0.offset) }.map(\.element)
        let more = modes.enumerated().filter { !chosen.contains($0.offset) }.map(\.element)
        return (main, more)
    }

    static func load(from defaults: UserDefaults = .standard) -> ModeUsage {
        let stored = defaults.dictionary(forKey: defaultsKey) ?? [:]
        return ModeUsage(counts: stored.compactMapValues { ($0 as? NSNumber)?.intValue })
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(counts, forKey: Self.defaultsKey)
    }
}
