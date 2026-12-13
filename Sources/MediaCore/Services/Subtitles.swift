import Foundation

public struct Subtitle: Identifiable, Sendable {
    public let id: Int
    public let name: String
    public let language: String
    public let downloads: Int
    public let hearingImpaired: Bool
}

extension Metadata {
    public func subtitles(_ query: String, language: String, video: URL? = nil) async throws -> [Subtitle] {
        var params = ["languages": language.lowercased(), "query": query.trimmed.lowercased()]
        if let video, let hash = try SubtitleTools.movieHash(video) { params["moviehash"] = hash }
        let response = try await request(.subtitles, "subtitles", params)
        return response.rows("data").flatMap { item -> [Subtitle] in
            let info = item.object("attributes")
            return info.rows("files").compactMap { file in
                guard let id = file.number("file_id") else { return nil }
                return Subtitle(
                    id: id, name: file.string("file_name"), language: info.string("language"),
                    downloads: info.number("download_count") ?? 0,
                    hearingImpaired: info["hearing_impaired"] as? Bool ?? false)
            }
        }
    }

    public func download(_ result: Subtitle, to output: URL) async throws {
        try requireVacant(output)
        let response = try await request(.subtitles, "download", body: ["file_id": result.id, "sub_format": "srt"])
        guard let link = URL(string: response.string("link")), link.scheme == "https" else {
            throw MediaError("The service did not return a download.")
        }
        let (data, reply) = try await URLSession(configuration: .ephemeral).data(from: link)
        guard (reply as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty, data.count < 16_000_000,
            data.range(of: Data("-->".utf8)) != nil
        else { throw MediaError("Expected an SRT subtitle.") }
        try data.write(to: output, options: .withoutOverwriting)
    }
}

public enum SubtitleTools {
    public static func movieHash(_ file: URL) throws -> String? {
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        let size = try input.seekToEnd()
        guard size >= 131072 else { return nil }
        var hash = size
        for offset in [0, size - 65536] {
            try input.seek(toOffset: offset)
            guard let part = try input.read(upToCount: 65536), part.count == 65536 else { return nil }
            part.withUnsafeBytes { data in
                for index in stride(from: 0, to: 65536, by: 8) {
                    hash &+= UInt64(littleEndian: data.loadUnaligned(fromByteOffset: index, as: UInt64.self))
                }
            }
        }
        return String(format: "%016llx", hash)
    }

    public static func convert(_ input: String, toVTT: Bool, shift: Double) throws -> String {
        guard shift.isFinite, abs(shift) <= 86400 else { throw MediaError("Choose an offset within one day.") }
        let blocks = input.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n\n")
        var result = [String]()
        func timestamp(_ value: String) throws -> String {
            guard let groups = value.captures(#"^(?:(\d{1,3}):)?(\d{2}):(\d{2})[,.](\d{3})"#) else {
                throw MediaError("Unsupported subtitle timestamp.")
            }
            let ms = groups.dropFirst().reduce(0) { $0 * ($1.count == 3 ? 1000 : 60) + (Int($1) ?? 0) }
            let time = max(0, ms + Int((shift * 1000).rounded()))
            return String(
                format: toVTT ? "%02d:%02d:%02d.%03d" : "%02d:%02d:%02d,%03d",
                time / 3_600_000, time / 60000 % 60, time / 1000 % 60, time % 1000)
        }
        for block in blocks {
            let lines = block.components(separatedBy: "\n")
            guard let i = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let pair = lines[i].components(separatedBy: "-->").map(\.trimmed)
            guard pair.count == 2 else { throw MediaError("Malformed subtitle cue.") }
            let timing = try timestamp(pair[0]) + " --> " + timestamp(pair[1])
            result.append("\(result.count + 1)\n\(timing)\n" + lines.dropFirst(i + 1).joined(separator: "\n").trimmed)
        }
        guard !result.isEmpty else { throw MediaError("Choose an SRT or WebVTT subtitle.") }
        return (toVTT ? "WEBVTT\n\n" : "") + result.joined(separator: "\n\n") + "\n"
    }
}
