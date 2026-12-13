import Foundation

public struct MediaError: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public enum Kind: String, CaseIterable, Codable, Sendable {
    case movie = "Movie"
    case episode = "TV"
    case anime = "Anime"
    case music = "Music"
    case file = "File"
}

public enum Provider: String, CaseIterable, Codable, Sendable {
    case catalog = "Local catalog"
    case tvmaze = "TVmaze"
    case tmdb = "TMDB"
    case tvdb = "TheTVDB"
    case omdb = "OMDb"
    case anime = "AniDB index"
    case subtitles = "OpenSubtitles"
    case acoustID = "AcoustID"

    public var needsKey: Bool { [.tmdb, .tvdb, .omdb, .subtitles, .acoustID].contains(self) }
    public var tag: String? {
        switch self {
        case .catalog, .tmdb: "tmdb"
        case .tvdb: "tvdb"
        case .omdb: "imdb"
        default: nil
        }
    }
}

public struct Media: Codable, Hashable, Sendable {
    public var kind: Kind
    public var name: String
    public var year: Int?
    public var season: Int?
    public var episode: Int?
    public var lastEpisode: Int?
    public var title = ""
    public var provider: Provider?
    public var providerID = ""
    var matchedAlias: String?
    public var suffix = ""
    public var resolution = ""
    public var artist = ""
    public var album = ""
    public var track: Int?

    public init(_ kind: Kind, _ name: String, year: Int? = nil, season: Int? = nil, episode: Int? = nil) {
        self.kind = kind
        self.name = name
        self.year = year
        self.season = season
        self.episode = episode
    }

    public var code: String {
        guard let season, let episode else { return "" }
        var value = String(format: "S%02dE%02d", season, episode)
        if let lastEpisode, lastEpisode > episode { value += String(format: "-E%02d", lastEpisode) }
        return value
    }

    public var displayName: String {
        [name, year.map { "(\($0))" }, code, title].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
    }

    public var idTag: String {
        guard let tag = provider?.tag, !providerID.isEmpty else { return "" }
        return " {\(tag)-\(providerID)}"
    }
}

extension String {
    public var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }

    public func replacingPattern(_ pattern: String, with replacement: String = "") -> String {
        replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
    }

    public func captures(_ pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
            let result = regex.firstMatch(in: self, range: NSRange(startIndex..., in: self))
        else { return nil }
        return (0..<result.numberOfRanges).map { i in
            Range(result.range(at: i), in: self).map { String(self[$0]) } ?? ""
        }
    }

    public var lookupKey: String {
        folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
        .replacingPattern(#"[^\p{L}\p{N}]+"#, with: " ").trimmed
    }
}

public enum Discovery {
    public static let video: Set<String> = [
        "mkv", "mp4", "m4v", "avi", "mov", "ts", "m2ts", "webm", "mpg", "mpeg", "wmv", "flv", "ogm", "mk3d", "3gp",
        "vob", "iso",
    ]
    public static let subtitles: Set<String> = ["srt", "ass", "ssa", "sub", "idx", "smi", "vtt", "sup", "ttml"]
    public static let audio: Set<String> = ["mp3", "m4a", "aac", "flac", "aiff", "ogg", "opus", "wav", "alac", "wma"]
    public static let sidecars = subtitles.union(["nfo", "srr", "jpg", "jpeg", "png", "webp", "xml", "lrc"])
    public static let media = video.union(sidecars).union(audio)
    public static let archives: Set<String> = ["zip", "tar", "tgz", "gz", "bz2", "xz", "7z", "rar"]

    public static func scan(_ roots: [URL], recursive: Bool = true, all: Bool = false) throws -> [URL] {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .isPackageKey]
        var result = Set<URL>()
        var explicit = Set<URL>()
        for root in roots {
            try Task.checkCancellation()
            let info = try root.resourceValues(forKeys: keys)
            if info.isSymbolicLink == true { continue }
            if info.isRegularFile == true {
                result.insert(root.standardizedFileURL)
                explicit.insert(root.standardizedFileURL)
                continue
            }
            guard info.isDirectory == true, info.isPackage != true else { continue }
            var options: FileManager.DirectoryEnumerationOptions = [.skipsHiddenFiles, .skipsPackageDescendants]
            if !recursive { options.insert(.skipsSubdirectoryDescendants) }
            var failure: Error?
            guard
                let files = fm.enumerator(
                    at: root, includingPropertiesForKeys: Array(keys), options: options,
                    errorHandler: { _, error in
                        failure = error
                        return false
                    })
            else {
                throw MediaError("Cannot read \(root.path)")
            }
            for case let url as URL in files {
                try Task.checkCancellation()
                let attrs = try url.resourceValues(forKeys: keys)
                // DirectoryEnumerator never follows symlinks. skipDescendants() on a
                // leaf can skip the sibling directory that comes after it.
                if attrs.isSymbolicLink == true { continue }
                if !all && attrs.isDirectory == true
                    && ["sample", "samples"].contains(url.lastPathComponent.lowercased())
                {
                    files.skipDescendants()
                    continue
                }
                guard attrs.isRegularFile == true else { continue }
                if !all,
                    url.deletingPathExtension().lastPathComponent.captures(#"(?:^|[._-])sample(?:[._-]?\d+)?$"#) != nil
                {
                    continue
                }
                if all || media.contains(url.pathExtension.lowercased()) { result.insert(url.standardizedFileURL) }
            }
            if let failure { throw failure }
        }
        if !all {
            // Keep folder artwork and unrelated XML out of a recursive rename.
            let companionsOnly = sidecars.subtracting(subtitles)
            let extra = result.filter {
                companionsOnly.contains($0.pathExtension.lowercased()) && !explicit.contains($0)
            }
            if !extra.isEmpty {
                let companions = BatchItem.companions(result.map(BatchItem.init))
                result.subtract(extra.filter { companions[$0] == nil })
            }
        }
        return result.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }
}
