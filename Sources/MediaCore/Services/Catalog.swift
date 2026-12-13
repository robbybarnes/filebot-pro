import Foundation
import MachO

struct Catalog {
    let entries: [Substring]
    let byYear: [Int: [Substring]]
    let anime: Bool

    init(anime: Bool) throws {
        let file = anime ? "anidb.txt" : "moviedb.txt"
        // argv[0] can be just "filebot-native" when launched through PATH.
        // Resolve the running Mach-O image before looking for its sibling Resources folder.
        var length: UInt32 = 0
        _ = _NSGetExecutablePath(nil, &length)
        var buffer = [CChar](repeating: 0, count: Int(length))
        guard _NSGetExecutablePath(&buffer, &length) == 0 else { throw MediaError("Cannot locate this executable.") }
        let executable = buffer.withUnsafeBufferPointer {
            URL(fileURLWithFileSystemRepresentation: $0.baseAddress!, isDirectory: false, relativeTo: nil)
        }.resolvingSymlinksInPath()
        let candidates = [
            Bundle.main.resourceURL?.appendingPathComponent(file),
            executable.deletingLastPathComponent().deletingLastPathComponent().appending(path: "Resources/" + file),
        ]
        guard let url = candidates.compactMap({ $0 }).first(where: { FileManager.default.fileExists(atPath: $0.path) })
        else {
            throw MediaError("Catalog unavailable. Build the app with script/build_and_run.sh.")
        }
        let contents = try String(contentsOf: url, encoding: .utf8)
        self.init(contents: contents, anime: anime)
    }

    init(contents: String, anime: Bool) {
        entries = contents.split(whereSeparator: \.isNewline)
        var years = [Int: [Substring]]()
        if !anime {
            for entry in entries {
                let columns = entry.split(separator: "\t", maxSplits: 3, omittingEmptySubsequences: false)
                if columns.count > 2, let year = Int(columns[2]) { years[year, default: []].append(entry) }
            }
        }
        byYear = years
        self.anime = anime
    }

    func search(_ query: String, year: Int?, id: String? = nil) throws -> [Media] {
        let term = query.lookupKey
        var exact = [Media]()
        var partial = [Media]()
        let offset = anime ? 1 : 3
        let needle = term.components(separatedBy: " ").max { $0.count < $1.count } ?? term
        let rows = !anime ? (year.map { byYear[$0] ?? [] } ?? entries) : entries
        for line in rows {
            try Task.checkCancellation()
            if id == nil && line.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive]) == nil {
                continue
            }
            let fields = line.split(separator: Character("\t"), omittingEmptySubsequences: false)
            guard fields.count > offset else { continue }
            let identifier = String(fields[anime ? 0 : 1])
            let released = anime ? nil : Int(fields[2])
            if let id, identifier != id { continue }
            if !anime, let year, year != released { continue }
            let names = fields[offset...].map { String($0).lookupKey }
            let match = id != nil || names.contains(term)
            if !match && (partial.count >= 30 || !names.contains(where: { $0.contains(term) })) { continue }
            var m = Media(anime ? .anime : .movie, String(fields[offset]), year: released)
            if match, names.first != term { m.matchedAlias = query }
            m.provider = anime ? .anime : .catalog
            m.providerID = identifier == "0" ? "" : identifier
            if match { exact.append(m) } else { partial.append(m) }
        }
        return exact + partial
    }
}
