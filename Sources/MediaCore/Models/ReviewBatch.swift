import Foundation

/// Capture precisely the files presented in the sheet. An existing file is skipped
/// until the user opts into replacing that specific reviewed destination.
public struct ReviewBatch: Identifiable, Sendable {
    public let id = UUID()
    public let action: FileAction
    public let rows: [Proposal]
    public let total: Int
    public var overwrite = Set<URL>()
    private let parents: [URL: URL]
    private let collisions: Set<URL>

    public init(_ items: [BatchItem], action: FileAction) {
        self.action = action
        total = items.count
        let grouped = BatchItem.companions(items)
        parents = grouped
        let eligible = items.filter { $0.included && $0.problem == nil }.compactMap(\.plan)
        collisions = Set(eligible.filter(\.requiresOverwrite).map(\.source))
        // Write the actual media first, even if a subtitle sorts ahead of it.
        rows = eligible.filter { grouped[$0.source] == nil } + eligible.filter { grouped[$0.source] != nil }
    }

    public func skippingParent(_ plan: Proposal) -> Bool {
        guard let parent = parents[plan.source] else { return false }
        return collisions.contains(parent) && !overwrite.contains(parent)
    }

    public var approved: [Proposal] {
        rows.filter { !skippingParent($0) && (!$0.requiresOverwrite || overwrite.contains($0.source)) }
    }
}
