import Foundation

public struct BatchItem: Identifiable, Sendable {
    public let id: URL
    public var media: Media
    public var issue: String?
    public var included = true
    public var plan: Proposal?
    public var destination = ""
    public var conflict: String?
    public var independent = false
    public internal(set) var companionOf: URL?

    public init(_ url: URL) {
        id = url
        media = Parser.parse(url)
    }

    public var problem: String? { issue ?? conflict }
    public var ready: Bool { included && plan?.requiresOverwrite == false && problem == nil }

    /// Pair only unambiguous siblings. A user-edited subtitle keeps its independent match.
    public static func companions(_ items: [BatchItem]) -> [URL: URL] {
        let main = items.filter { row in
            let ext = row.id.pathExtension.lowercased()
            return Discovery.video.contains(ext) || Discovery.audio.contains(ext)
        }
        let stems = Dictionary(grouping: main, by: { $0.id.deletingPathExtension().path.lowercased() })
        var map = [URL: URL]()
        for row in items where !row.independent && Discovery.sidecars.contains(row.id.pathExtension.lowercased()) {
            let path = row.id.deletingPathExtension().path.lowercased()
            let key = String(path.dropLast(row.media.suffix.count))
            if let group = stems[key], group.count == 1 { map[row.id] = group[0].id }
        }
        return map
    }
}

public struct Recipe: Codable, Sendable, Equatable {
    public var layout = Layout.plexID
    public var pattern = "{n} - {s00e00} - {t}"
    public var action = FileAction.copy
    public var root: URL?
    public var movieProvider = Provider.catalog
    public var episodeProvider = Provider.tvmaze
    public var order = EpisodeOrder.official
    public var language = "en"
    public var fingerprintMusic: Bool?

    public init() {}

    public func provider(for item: Media) -> Provider? {
        switch item.kind {
        case .episode: episodeProvider
        case .movie: movieProvider
        case .anime: .anime
        default: nil
        }
    }

    public func match(_ item: BatchItem) async -> BatchItem {
        var copy = item
        do {
            if item.media.kind == .music, fingerprintMusic == true {
                copy.media = try await Metadata.shared.identifyMusic(item.id, fallback: item.media)
            } else if item.media.kind == .music {
                copy.media = try await LibraryTools.music(item.id, fallback: item.media)
            } else if let provider = provider(for: item.media) {
                copy.media = try await Metadata.shared.resolve(
                    item.media, using: provider, order: order, language: language)
            }
            copy.issue = nil
        } catch { copy.issue = error.localizedDescription }
        return copy
    }

    public func preview(_ inputs: [BatchItem], reviewExisting: Bool = false) async throws -> [BatchItem] {
        var result = inputs
        let companions = BatchItem.companions(inputs)
        let originals = Dictionary(inputs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var nextNumber = 1
        var library = PlexLibrary()
        for i in result.indices {
            try Task.checkCancellation()
            let src = result[i].id
            result[i].companionOf = companions[src]
            if let main = companions[src], let item = originals[main] {
                let suffix = result[i].media.suffix
                result[i].media = item.media
                result[i].media.suffix = suffix
                result[i].issue = item.issue
            }
            result[i].plan = nil
            result[i].conflict = nil
            result[i].destination = ""
            do {
                let number = nextNumber
                if result[i].included { nextNumber += 1 }
                let relative: String
                if let root, layout == .plexID || layout == .plex, result[i].media.kind == .episode {
                    relative = try library.relative(src, media: result[i].media, layout: layout, root: root)
                } else {
                    relative = try Naming.relative(
                        src, result[i].media, layout: layout, pattern: pattern, index: number)
                }
                result[i].destination = relative
                guard result[i].included, result[i].issue == nil else { continue }
                guard let root = root ?? (layout == .flat || layout == .custom ? src.deletingLastPathComponent() : nil)
                else { throw MediaError("Choose a destination folder.") }
                let plan = try Proposal(
                    source: src, root: root, relative: relative,
                    reviewExisting: reviewExisting && (action == .move || action == .copy))
                if plan.requiresOverwrite && originals[plan.destination] != nil {
                    throw MediaError("Another input is at this destination.")
                }
                result[i].plan = plan
            } catch { result[i].conflict = error.localizedDescription }
        }
        let conflicts = Proposal.conflicts(result.compactMap(\.plan))
        for i in result.indices where conflicts.contains(result[i].id) {
            result[i].conflict = "Duplicate destination in this batch."
            result[i].plan = nil
        }
        let planned = Set(result.compactMap { $0.plan?.source })
        for i in result.indices where result[i].included {
            if let parent = result[i].companionOf, !planned.contains(parent) {
                result[i].conflict = "Skipped with its media file."
                result[i].plan = nil
            }
        }
        return result
    }
}
