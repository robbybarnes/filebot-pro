import Foundation

public enum Layout: String, CaseIterable, Codable, Sendable {
    case plex = "Plex"
    case plexID = "Plex + IDs"
    case jellyfin = "Jellyfin"
    case kodi = "Kodi"
    case emby = "Emby"
    case flat = "Names only"
    case original = "Keep names"
    case custom = "Custom"
}

public enum Naming {
    public static let tokens =
        "{plex}  {plex.id}  {n}  {y}  {s00e00}  {s}  {e}  {t}  {fn}  {id}  {vf}  {vc}  {subt}  {i.pad(2)}  {artist}  {album}  {track}"

    static func safe(_ text: String) -> String {
        text.replacingPattern(#"[:/\\|?*\"<>\p{Cc}]+"#, with: " ")
            .replacingPattern(#"\s+"#, with: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ."))
    }

    static func standard(_ m: Media, style: Layout) throws -> String {
        let name = safe(m.name)
        guard !name.isEmpty else { throw MediaError("Enter a title.") }
        let withYear = name + (m.year.map { " (\($0))" } ?? "")
        var tag = safe(m.idTag)
        if style == .kodi { tag = tag.replacingOccurrences(of: "-", with: "=") }
        if style == .jellyfin || style == .emby {
            tag = tag.replacingOccurrences(of: "{", with: "[").replacingOccurrences(of: "}", with: "]")
                .replacingOccurrences(of: "-", with: "id-")
        }
        let id = (style == .plex || style == .flat || tag.isEmpty) ? "" : " " + tag
        var parts: [String]
        switch m.kind {
        case .movie:
            parts = ["Movies", withYear + id, withYear]
        case .episode, .anime:
            guard let s = m.season, let e = m.episode, (0...999).contains(s), (0...9999).contains(e),
                (m.lastEpisode ?? e) >= e, (m.lastEpisode ?? e) <= 9999
            else {
                throw MediaError("Check the season and episode numbers.")
            }
            let series = [.jellyfin, .kodi, .emby].contains(style) ? withYear : name
            let range = m.lastEpisode.flatMap { $0 > e ? String(format: "-%02d", $0) : nil } ?? ""
            let code = style == .kodi ? String(format: "%dx%02d", s, e) + range : m.code
            let file = [name, code, safe(m.title)].filter { !$0.isEmpty }.joined(separator: " - ")
            parts = [
                m.kind == .anime ? "Anime" : "TV Shows", series + id,
                s == 0 ? "Specials" : String(format: "Season %02d", s), file,
            ]
        case .music:
            let prefix = m.track.map { String(format: "%02d - ", $0) } ?? ""
            parts = ["Music", safe(m.artist), safe(m.album), prefix + name]
        case .file:
            parts = [name]
        }
        return style == .flat ? parts.last! : parts.filter { !$0.isEmpty }.joined(separator: "/")
    }

    public static func relative(_ source: URL, _ m: Media, layout: Layout, pattern: String = "", index: Int = 1) throws
        -> String
    {
        if layout == .original { return source.lastPathComponent }
        var stem: String
        if layout == .custom {
            let fn = source.deletingPathExtension().lastPathComponent
            let codec = fn.captures(#"\b([xh][.]?26[45]|hevc|av1|vp9)\b"#)?[1] ?? ""
            var episode = m.episode.map { String(format: "%02d", $0) } ?? ""
            if let last = m.lastEpisode, last > (m.episode ?? last) { episode += String(format: "-%02d", last) }
            let values: [String: String] = [
                "n": m.name, "y": m.year.map { String($0) } ?? "", "s00e00": m.code,
                "s": m.season.map { String($0) } ?? "",
                "e": m.episode.map { String($0) } ?? "", "t": m.kind == .music ? m.name : m.title,
                "id": m.providerID, "vf": m.resolution, "vc": codec, "fn": fn, "i": String(index),
                "artist": m.artist, "albumArtist": m.artist, "album": m.album, "track": m.track.map(String.init) ?? "",
                "pi": m.track.map(String.init) ?? "", "e00": episode,
                "s00": m.season.map { String(format: "%02d", $0) } ?? "",
                "absolute": m.kind == .anime ? (m.episode.map(String.init) ?? "") : "",
                "kodi.id": m.idTag.trimmed.replacingOccurrences(of: "-", with: "="),
                "jellyfin.id": m.idTag.trimmed.replacingOccurrences(of: "-", with: "id-")
                    .replacingOccurrences(of: "{", with: "[").replacingOccurrences(of: "}", with: "]"),
            ]
            stem = ""
            var cursor = pattern[...]
            while let open = cursor.firstIndex(of: "{") {
                let literal = cursor[..<open]
                guard !literal.contains("}"), let end = cursor[open...].firstIndex(of: "}") else {
                    throw MediaError("Check the braces in your format.")
                }
                stem += literal
                let key = String(cursor[cursor.index(after: open)..<end])
                let layouts: [String: Layout] = [
                    "plex": .plex, "plex.id": .plexID, "kodi": .kodi, "jellyfin": .jellyfin, "emby": .emby,
                ]
                if let style = layouts[key] {
                    stem += try standard(m, style: style)
                } else if key == "subt" {
                    stem += m.suffix
                } else if let pad = key.captures(#"^(i|s|e|track|pi|absolute)\.pad\(([1-9])\)$"#),
                    let width = Int(pad[2]), let number = Int(values[pad[1]] ?? "")
                {
                    stem += String(format: "%0*d", width, number)
                } else if let value = values[key] {
                    stem += safe(value)
                } else {
                    throw MediaError("Unknown field {\(key)}.")
                }
                cursor = cursor[cursor.index(after: end)...]
            }
            guard !cursor.contains("}") else { throw MediaError("Check the braces in your format.") }
            stem += cursor
        } else {
            stem = try standard(m, style: layout)
        }
        let components = stem.components(separatedBy: "/")
        guard !components.isEmpty,
            components.allSatisfy({ !$0.hasPrefix(".") && !safe($0).isEmpty && !$0.contains("\\") })
        else {
            throw MediaError("Choose a relative format without empty, hidden or parent folders.")
        }
        let ext = source.pathExtension.lowercased()
        let suffix = layout == .custom && (pattern.contains("{fn}") || pattern.contains("{subt}")) ? "" : m.suffix
        guard suffix.isEmpty || suffix.captures(#"^(?:\.[a-z0-9-]+)+$"#) != nil else {
            throw MediaError("Invalid suffix.")
        }
        let path = components.map(safe).joined(separator: "/") + suffix + (ext.isEmpty ? "" : "." + ext)
        guard path.components(separatedBy: "/").allSatisfy({ $0.utf8.count <= 255 }) else {
            throw MediaError("A folder or filename is longer than 255 bytes.")
        }
        return path
    }
}
