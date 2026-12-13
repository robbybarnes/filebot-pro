import Darwin
import Foundation

/// One lookup per TV library (and season) during a preview. All lookups are read-only.
struct PlexLibrary {
    private struct Series {
        let folder: String
        let stem: String
        let tag: String?
        let year: Int?

        init(_ folder: String) {
            self.folder = folder
            let id = folder.captures(#"\s*\{((?:tmdb|tvdb|imdb)-(?:tt)?\d+)\}\s*$"#)
            tag = id?[1].lowercased()
            let title = id.map { String(folder.dropLast($0[0].count)) } ?? folder
            let date = title.captures(#"\s+\((\d{4})\)\s*$"#)
            year = date.flatMap { Int($0[1]) }
            stem = (date.map { String(title.dropLast($0[0].count)) } ?? title).trimmed
        }
    }

    private var series: [String: [Series]]?
    private var seasons = [URL: [String]]()

    private func names(_ url: URL) throws -> [String] {
        var info = stat()
        if lstat(url.path, &info) != 0 {
            if errno == ENOENT { return [] }
            throw ioError(url)
        }
        guard info.st_mode & S_IFMT == S_IFDIR else { throw MediaError("Expected a real directory at \(url.path).") }
        return try FileManager.default.contentsOfDirectory(atPath: url.path).filter { !$0.hasPrefix(".") }
    }

    private mutating func existingSeries(_ media: Media, in tv: URL) throws -> Series? {
        if series == nil {
            let folders = try names(tv).map(Series.init)
            series = Dictionary(grouping: folders, by: { $0.stem.lookupKey })
        }
        var matches = series?[media.name.lookupKey] ?? []
        if let year = media.year {
            matches = matches.filter { $0.year == nil || $0.year == year }
            if matches.contains(where: { $0.year == year }) { matches.removeAll { $0.year == nil } }
        }
        if let provider = media.provider?.tag, !media.providerID.isEmpty {
            let id = provider + "-" + media.providerID
            matches.removeAll { $0.tag?.hasPrefix(provider + "-") == true && $0.tag != id }
            if matches.contains(where: { $0.tag == id }) { matches.removeAll { $0.tag != id } }
        }
        // Prefer an identified Plex series over an untagged folder from an earlier filename-only run.
        if matches.contains(where: { $0.tag != nil }) { matches.removeAll { $0.tag == nil } }
        guard matches.count <= 1 else { throw MediaError("Multiple Plex folders match. Choose a series ID or year.") }
        return matches.first
    }

    mutating func relative(_ source: URL, media: Media, layout: Layout, root: URL) throws -> String {
        let directlyInTV = root.lastPathComponent.lowercased() == "tv shows"
        let tv = directlyInTV ? root : root.appending(path: "TV Shows")
        let match = try existingSeries(media, in: tv)
        var info = media
        info.name = match?.stem ?? media.name.replacingOccurrences(of: ": ", with: " - ")
        let path = try Naming.relative(source, info, layout: layout)
        var parts = path.components(separatedBy: "/")
        guard parts.count == 4 else { throw MediaError("Invalid Plex episode layout.") }
        if let match { parts[1] = match.folder }
        let folder = tv.appending(path: parts[1])
        let season = folder.appending(path: parts[2])
        if match != nil {
            // Do not follow a symlink into another library when looking up an episode.
            guard try Stamp(folder).mode == S_IFDIR else { throw MediaError("Expected a series folder.") }
            if seasons[season] == nil { seasons[season] = try names(season) }
            let existing = (seasons[season] ?? []).filter { name in
                let file = URL(filePath: name)
                guard Discovery.video.contains(file.pathExtension.lowercased()),
                    name.lowercased().contains(media.code.lowercased())
                else { return false }
                let parsed = Parser.parse(file)
                return parsed.code == media.code && parsed.name.lookupKey == info.name.lookupKey
            }
            guard existing.count <= 1 else {
                throw MediaError("Multiple versions of \(info.code) exist. Review the season folder.")
            }
            if let current = existing.first {
                let ext = source.pathExtension.lowercased()
                let file = URL(filePath: current)
                if Discovery.video.contains(ext) {
                    guard ext == file.pathExtension.lowercased() else {
                        throw MediaError(
                            "\(info.code) already exists in a different video format. Review the season folder.")
                    }
                    parts[3] = current
                } else {
                    parts[3] = file.deletingPathExtension().lastPathComponent + media.suffix + "." + ext
                }
            }
        }
        return parts.dropFirst(directlyInTV ? 1 : 0).joined(separator: "/")
    }
}
