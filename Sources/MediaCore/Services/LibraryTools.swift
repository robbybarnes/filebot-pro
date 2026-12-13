import AVFoundation
import Foundation

public enum LibraryTools {
    public static func sequence(from: Int, to: Int, pattern: String) throws -> [String] {
        guard from >= 0, to >= from, to <= 999_999, to - from < 10000 else {
            throw MediaError("Choose up to 10,000 numbers in ascending order between 0 and 999999.")
        }
        let placeholder = URL(fileURLWithPath: "/item")
        return try (from...to).map { i in
            try Naming.relative(placeholder, Media(.file, ""), layout: .custom, pattern: pattern, index: i)
        }
    }

    public static func partitions(_ urls: [URL], capacity: Int64) throws -> [[URL]] {
        guard capacity > 0 else { throw MediaError("Choose a positive volume size.") }
        var result = [[URL]]()
        var remaining: Int64 = 0
        for file in urls {
            let size = try Stamp(file).size
            guard size <= capacity else { throw MediaError("\(file.lastPathComponent) exceeds the part size.") }
            if result.isEmpty || size > remaining {
                remaining = capacity
                result.append([])
            }
            result[result.count - 1].append(file)
            remaining -= size
        }
        return result
    }

    public static func music(_ url: URL, fallback: Media) async throws -> Media {
        let fields = try await AVURLAsset(url: url).load(.commonMetadata)
        var media = fallback
        for field in fields {
            guard let value = try? await field.load(.stringValue), !value.trimmed.isEmpty else { continue }
            switch field.commonKey {
            case .commonKeyTitle: media.name = value
            case .commonKeyArtist: media.artist = value
            case .commonKeyAlbumName: media.album = value
            default: break
            }
        }
        return media
    }

    public static func nfo(_ media: Media) throws -> Data {
        let episode = media.kind == .episode || media.kind == .anime
        guard episode || media.kind == .movie else { throw MediaError("Select a movie or episode.") }
        let root = XMLElement(name: episode ? "episodedetails" : "movie")
        func add(_ key: String, _ value: String) {
            if !value.isEmpty { root.addChild(XMLElement(name: key, stringValue: value)) }
        }
        add("title", episode ? media.title : media.name)
        if let year = media.year { add("year", String(year)) }
        if episode {
            add("showtitle", media.name)
            if let season = media.season { add("season", String(season)) }
            if let number = media.episode { add("episode", String(number)) }
        } else if let tag = media.provider?.tag, !media.providerID.isEmpty {
            let id = XMLElement(name: "uniqueid", stringValue: media.providerID)
            if let attribute = XMLNode.attribute(withName: "type", stringValue: tag) as? XMLNode {
                id.addAttribute(attribute)
            }
            root.addChild(id)
        }
        let doc = XMLDocument(rootElement: root)
        doc.characterEncoding = "UTF-8"
        return doc.xmlData(options: .nodePrettyPrint)
    }
}

extension Metadata {
    public func poster(for media: Media) async throws -> Data {
        guard let id = Int(media.providerID), id > 0 else { throw MediaError("Match the file first.") }
        let resource: URL?
        switch media.provider {
        case .catalog, .tmdb:
            let category = media.kind == .movie ? "movie" : "tv"
            let info = try await request(.tmdb, "\(category)/\(id)")
            let poster = info.string("poster_path")
            guard !poster.isEmpty else { throw MediaError("No poster found.") }
            resource = URL(string: "https://image.tmdb.org/t/p/original" + poster)
        case .tvmaze:
            let info = try await request(.tvmaze, "shows/\(id)")
            resource = URL(string: info.object("image").string("original"))
        case .tvdb:
            let info = try await request(.tvdb, "series/\(id)")
            resource = URL(string: info.object("data").string("image"))
        default: throw MediaError("Use a TMDB, TVmaze or TheTVDB match.")
        }
        guard let url = resource, url.scheme == "https" else { throw MediaError("No poster URL found.") }
        let (bytes, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200, bytes.starts(with: [0xff, 0xd8]),
            bytes.count < 32_000_000
        else { throw MediaError("No JPEG poster available.") }
        return bytes
    }
}
