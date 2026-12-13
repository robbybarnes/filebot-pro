import MediaCore
import SwiftUI
import UniformTypeIdentifiers

enum SectionID: String, CaseIterable, Identifiable {
    case rename = "Rename"
    case episodes = "Episodes"
    case subtitles = "Subtitles"
    case filter = "Filter"
    case list = "List"
    case checksums = "Checksums"
    case history = "History"
    var id: Self { self }
    var icon: String {
        switch self {
        case .rename: "character.cursor.ibeam"
        case .episodes: "tv"
        case .subtitles: "captions.bubble"
        case .filter: "line.3.horizontal.decrease.circle"
        case .list: "list.number"
        case .checksums: "checkmark.shield"
        case .history: "clock.arrow.circlepath"
        }
    }
}

@MainActor
enum Panels {
    static func open(_ title: String, files: Bool = true, folders: Bool = true, many: Bool = true) -> [URL] {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseFiles = files
        panel.canChooseDirectories = folders
        panel.allowsMultipleSelection = many
        return panel.runModal() == .OK ? panel.urls : []
    }

    static func save(_ name: String) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        return panel.runModal() == .OK ? panel.url : nil
    }
}

@Observable @MainActor
final class Workspace {
    var section: SectionID? = .rename
    var items = [BatchItem]()
    var selected = Set<URL>()
    var recipe = Recipe() { didSet { if recipe != oldValue { refresh() } } }
    var presets = [String: Recipe]()
    var busy = false
    var previewing = false
    var progress = ""
    var error: String?
    var notice = ""
    var lastOutputs = [URL]()
    var history = [Receipt]()
    var active: Task<Void, Never>?
    var pendingURLs = [URL]()
    private var previewTask: Task<Void, Never>?
    let journal = Journal()

    init() {
        if let data = UserDefaults.standard.data(forKey: "presets"),
            let saved = try? JSONDecoder().decode([String: Recipe].self, from: data)
        {
            presets = saved
        }
    }

    var reviewCount: Int { items.filter { $0.included && $0.plan != nil && $0.problem == nil }.count }
    var selectedItems: [BatchItem] { items.filter { selected.contains($0.id) } }
    var focused: [BatchItem] { selected.isEmpty ? items : selectedItems }

    func savePreset(_ name: String, delete: Bool = false) {
        guard !name.trimmed.isEmpty else { return }
        presets[name.trimmed] = delete ? nil : recipe
        UserDefaults.standard.set(try? JSONEncoder().encode(presets), forKey: "presets")
    }

    func run(_ title: String, body: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        progress = title
        notice = ""
        lastOutputs = []
        active = Task {
            defer {
                busy = false
                progress = ""
                active = nil
                if !pendingURLs.isEmpty {
                    let pending = pendingURLs
                    pendingURLs = []
                    add(pending)
                }
            }
            do { try await body() } catch is CancellationError {
                notice = "Stopped. Check History for completed work."
            } catch { self.error = error.localizedDescription }
        }
    }

    func add(_ urls: [URL], organize: Bool = false) {
        guard !urls.isEmpty else { return }
        if busy {
            pendingURLs += urls
            return
        }
        let all = section == .filter || section == .checksums || section == .list
        let recursive = UserDefaults.standard.object(forKey: "recursive") as? Bool ?? true
        run("Reading files…") {
            let paths = try await Task.detached { try Discovery.scan(urls, recursive: recursive, all: all) }.value
            try Task.checkCancellation()
            let existing = Set(self.items.map(\.id))
            let fresh = paths.filter { !existing.contains($0) }
            let rows = await Task.detached { fresh.map(BatchItem.init) }.value
            self.items += rows
            self.selected = []
            self.notice = "\(rows.count) files added"
            defer { self.refresh() }
            if organize { try await self.prepareEpisodes() }
        }
    }

    func organizeEpisodes() {
        guard !busy else { return }
        if items.isEmpty {
            add(Panels.open("Choose TV episode files or release folders"), organize: true)
            return
        }
        run("Preparing Plex episodes…") {
            defer { self.refresh() }
            try await self.prepareEpisodes()
        }
    }

    private func prepareEpisodes() async throws {
        let videos = items.indices.filter { i in
            let row = items[i]
            return row.included && row.media.kind == .episode
                && Discovery.video.contains(row.id.pathExtension.lowercased())
        }
        guard !videos.isEmpty else {
            throw MediaError("No checked TV videos. Check a video and use Edit Match to set the season and episode.")
        }
        var settings = recipe
        settings.action = .move
        settings.layout = .plexID
        if settings.root == nil {
            settings.root = UserDefaults.standard.url(forKey: "episodeRoot")
            if settings.root == nil {
                let journal = journal
                settings.root = await Task.detached {
                    try? journal.entries().first(where: { $0.complete && !$0.undone && $0.plexRoot != nil })?.plexRoot
                }.value
            }
        }
        if settings.root == nil {
            settings.root = Panels.open("Choose the Plex library or TV Shows folder", files: false, many: false).first
        }
        guard let root = settings.root else { return }
        UserDefaults.standard.set(root, forKey: "episodeRoot")
        recipe = settings
        previewTask?.cancel()
        let companions = BatchItem.companions(items)
        let sources = Set(videos.map { items[$0].id })
        for index in items.indices {
            let file = items[index].id
            if !sources.contains(companions[file] ?? file) { items[index].included = false }
        }
        for (number, index) in videos.enumerated() {
            try Task.checkCancellation()
            progress = "Matching Plex episode \(number + 1) of \(videos.count)…"
            let row = items[index]
            if !row.independent { items[index] = await settings.match(row) }
        }
        let errors = videos.filter { items[$0].issue != nil }.count
        notice =
            errors == 0
            ? "Check the Plex paths, then choose Review." : "\(errors) unmatched. Use Edit Match to correct them."
    }

    func refresh() {
        previewTask?.cancel()
        guard !items.isEmpty else {
            previewing = false
            return
        }
        previewing = true
        let current = items
        let settings = recipe
        previewTask = Task {
            do {
                try await Task.sleep(for: .milliseconds(110))
                let preview = try await settings.preview(current, reviewExisting: true)
                try Task.checkCancellation()
                items = preview
                previewing = false
            } catch is CancellationError {} catch {
                previewing = false
                self.error = error.localizedDescription
            }
        }
    }

    func removeSelected() {
        items.removeAll { selected.contains($0.id) }
        selected.removeAll()
        refresh()
    }

    func shiftSelection(up: Bool) {
        guard !busy, !items.isEmpty else { return }
        let indexes = up ? Array(items.indices) : Array(items.indices.reversed())
        for i in indexes where selected.contains(items[i].id) {
            let neighbor = i + (up ? -1 : 1)
            guard items.indices.contains(neighbor), !selected.contains(items[neighbor].id) else { continue }
            items.swapAt(i, neighbor)
        }
        refresh()
    }

    func assign(_ episodes: [Media]) {
        let indexes = items.indices.filter { selected.contains(items[$0].id) }
        guard !episodes.isEmpty, indexes.count == episodes.count, !busy else { return }
        for (i, episode) in zip(indexes, episodes) {
            var match = episode
            match.suffix = items[i].media.suffix
            match.resolution = items[i].media.resolution
            items[i].media = match
            items[i].issue = nil
            items[i].independent = true
        }
        refresh()
        section = .rename
        notice = "Assigned \(episodes.count) episodes in queue order. Check each match."
    }

    func update(_ url: URL, _ media: Media) {
        guard let index = items.firstIndex(where: { $0.id == url }) else { return }
        items[index].media = media
        items[index].issue = nil
        items[index].independent = true
        refresh()
    }

    func match() {
        let companions = BatchItem.companions(items)
        let scope = focused.filter { $0.included && companions[$0.id] == nil }
        let settings = recipe
        previewTask?.cancel()
        run("Matching…") {
            defer { self.refresh() }
            for (i, item) in scope.enumerated() {
                try Task.checkCancellation()
                self.progress = "Matching \(i+1) of \(scope.count)"
                let next = await settings.match(item)
                try Task.checkCancellation()
                if let idx = self.items.firstIndex(where: { $0.id == item.id }) { self.items[idx] = next }
            }
            self.notice = "Review the proposed names before applying."
        }
    }

    func apply(_ batch: ReviewBatch) {
        guard !previewing && !busy else { return }
        let plans = batch.approved
        let action = batch.action
        let history = journal
        run("Checking files…") {
            defer {
                self.refresh()
                self.reloadHistory()
            }
            try await Task.detached { for plan in plans { try plan.validate() } }.value
            for (i, plan) in plans.enumerated() {
                try Task.checkCancellation()
                self.progress = "\(action.rawValue) · \(i+1) of \(plans.count) · \(plan.source.lastPathComponent)"
                let replace = batch.overwrite.contains(plan.source)
                try await Task.detached { _ = try history.apply(plan, operation: action, overwrite: replace) }.value
                self.lastOutputs.append(plan.destination)
                self.items.removeAll { $0.id == plan.source }
                self.selected.remove(plan.source)
            }
            let reviewed = Set(batch.rows.map(\.source))
            self.items.removeAll { reviewed.contains($0.id) }
            self.selected.subtract(reviewed)
            let videos = plans.filter { Discovery.video.contains($0.source.pathExtension.lowercased()) }.count
            let verb = action == .move ? "Moved" : action == .copy ? "Copied" : "Processed"
            let count = plans.count
            self.notice =
                count == 0
                ? "Skipped all files. Nothing changed."
                : "\(verb) \(count) \(count == 1 ? "file" : "files") · \(videos) \(videos == 1 ? "video" : "videos") · \(batch.total - count) skipped"
        }
    }

    func reloadHistory() {
        let store = journal
        Task {
            do { history = try await Task.detached { try store.entries() }.value } catch {
                self.error = error.localizedDescription
            }
        }
    }

    func undo(_ receipt: Receipt) {
        let store = journal
        run("Checking the recorded files…") {
            try await Task.detached { try store.undo(receipt) }.value
            self.reloadHistory()
            self.refresh()
            self.notice = "Undid \(receipt.operation.rawValue.lowercased())."
        }
    }
}
