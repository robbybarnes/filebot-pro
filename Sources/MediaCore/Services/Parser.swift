import Foundation

public enum Parser {
    private static let year = #"(?:^|[ ._(\[])(19\d{2}|20\d{2})(?:[ ._)\]]|$)"#
    private static let noise =
        #"(?i)(?:^|[\s.\[_-])(?:[48]k|(?:480|576|720|1080|1440|2160)[pi]|uhd|blu[- .]?ray|b[dr]rip|hdtv|dvd(?:rip)?|web(?:[ .-]?dl|rip)?|remux|[hx][ .]?26[45]|hevc|av1|aac|dts|ddp?\d|atmos|hdr(?:10)?|dolby|proper|repack|multi)\b.*$"#
    private static let episode =
        #"^(.*?)(?:^|[ ._\-\[])(?:s(\d{1,3})[ ._-]*e|(\d{1,3})x)(\d{1,4})(?:(?:[ ._]*-[ ._]*e?|e)(\d{1,4}))?(?:\b|_)(.*)$"#

    private static func clean(_ raw: String) -> String {
        raw.replacingPattern(noise).replacingPattern(#"[._]+"#, with: " ")
            .replacingPattern(#"\s+"#, with: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -_[]()"))
    }

    public static func parse(_ file: URL) -> Media {
        let ext = file.pathExtension.lowercased()
        var stem = file.deletingPathExtension().lastPathComponent
        var suffix = ""
        if Discovery.sidecars.contains(ext) {
            let pattern =
                #"((?:\.(?:[a-z]{2}|eng|spa|fra|fre|deu|ger|ita|jpn|zho|chi|kor|por|dut|nld|ara|rus|hin)(?:-[a-z]{2,4})?)?(?:\.(?:forced|default|sdh|signs|commentary|poster|fanart|thumb))*)$"#
            if let s = stem.captures(pattern), !s[1].isEmpty {
                suffix = s[1].lowercased()
                stem.removeLast(s[1].count)
            }
        }
        var result = parseStem(stem, ext: ext, folder: file.deletingLastPathComponent())
        result.suffix = suffix
        result.resolution = stem.captures(#"\b((?:480|576|720|1080|1440|2160)[pi])\b"#)?[1].lowercased() ?? ""
        let folder = file.deletingLastPathComponent()
        let context =
            folder.lastPathComponent.captures(#"^(?:season[ ._-]*\d+|specials)$"#) == nil
            ? folder.lastPathComponent : folder.deletingLastPathComponent().lastPathComponent
        let tagPattern = #"\{(tmdb|tvdb|imdb)[-=](tt\d+|\d+)\}"#
        if let tag = stem.captures(tagPattern) ?? context.captures(tagPattern) {
            result.provider = tag[1].lowercased() == "tmdb" ? .tmdb : tag[1].lowercased() == "tvdb" ? .tvdb : .omdb
            result.providerID = tag[2]
            result.name = result.name.replacingOccurrences(of: tag[0], with: "").trimmed
        }
        return result
    }

    private static func parseStem(_ raw: String, ext: String, folder: URL) -> Media {
        if Discovery.audio.contains(ext) {
            let fields = raw.components(separatedBy: " - ")
            var music = Media(.music, fields.last ?? raw)
            if fields.count >= 2 {
                music.track = Int(fields[0])
                music.artist = music.track == nil ? fields[0] : folder.deletingLastPathComponent().lastPathComponent
                music.album = folder.lastPathComponent
            }
            return music
        }
        guard Discovery.video.contains(ext) || Discovery.sidecars.contains(ext) else { return Media(.file, raw) }
        let stem = raw.replacingPattern(#"^\[[^\]]+\]\s*"#)
        if let m = stem.captures(episode) {
            var show = m[1]
            if show.trimmed.isEmpty {
                show =
                    folder.lastPathComponent.captures(#"^(?:season[ ._-]*\d+|specials)$"#) == nil
                    ? folder.lastPathComponent : folder.deletingLastPathComponent().lastPathComponent
            }
            let date = show.captures(year)
            if let date, !show.hasPrefix(date[1]) { show = show.replacingOccurrences(of: date[0], with: " ") }
            var result = Media(
                .episode, clean(show), year: date.flatMap { Int($0[1]) },
                season: Int(m[2]) ?? Int(m[3]), episode: Int(m[4]))
            result.lastEpisode = Int(m[5])
            result.title = clean(m[6])
            return result
        }
        if let m = stem.captures(#"^(.+?)\s+-\s+((?!(?:19|20)\d{2}\b)\d{1,4})(?:v\d+)?(?:\s|$)"#) {
            return Media(.anime, clean(m[1]), season: 1, episode: Int(m[2]))
        }
        if let m = stem.captures(#"^(.+)[ ._\[(\-](19\d{2}|20\d{2})(?=[ ._\])\-]|$)"#) {
            return Media(.movie, clean(m[1]), year: Int(m[2]))
        }
        return Media(.movie, clean(stem))
    }
}
