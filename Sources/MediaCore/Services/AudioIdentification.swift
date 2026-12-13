import Foundation

extension Metadata {
    public func identifyMusic(_ file: URL, fallback: Media) async throws -> Media {
        guard
            let fpcalc = ["/opt/homebrew/bin/fpcalc", "/usr/local/bin/fpcalc"].first(
                where: FileManager.default.isExecutableFile)
        else {
            throw MediaError("Install fpcalc or turn off AcoustID in the matching menu to use local audio tags.")
        }
        let result = try MediaTools.run(fpcalc, ["-json", file.path])
        let audio = try Self.decode(Data(result.utf8))
        guard let duration = audio["duration"] as? NSNumber, duration.intValue > 0,
            !audio.string("fingerprint").isEmpty
        else { throw MediaError("Could not fingerprint this track.") }
        return try await identify(
            fingerprint: audio.string("fingerprint"), seconds: duration.intValue, fallback: fallback)
    }

    func identify(fingerprint: String, seconds: Int, fallback: Media) async throws -> Media {
        var form = URLComponents()
        form.queryItems = [
            URLQueryItem(name: "client", value: try readKey(.acoustID)),
            URLQueryItem(name: "duration", value: String(seconds)),
            URLQueryItem(name: "fingerprint", value: fingerprint),
            URLQueryItem(name: "meta", value: "recordings releasegroups releases tracks compress"),
        ]
        var request = URLRequest(url: URL(string: "https://api.acoustid.org/v2/lookup")!, timeoutInterval: 25)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        let (data, response) = try await session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw MediaError("AcoustID lookup failed.") }
        let json = try Self.decode(data)
        guard json.string("status") == "ok" else { throw MediaError("AcoustID rejected the request.") }
        var candidates = [String: Media]()
        for result in json.rows("results") where (Double(result.string("score")) ?? 0) >= 0.9 {
            for track in result.rows("recordings") {
                let title = track.string("title")
                let artists = track.rows("artists").map { $0.string("name") }.joined(separator: ", ")
                guard !title.isEmpty, !artists.isEmpty else { continue }
                if let length = Double(track.string("duration")), abs(length - Double(seconds)) > 5 { continue }
                var song = fallback
                song.name = title
                song.artist = artists
                song.provider = .acoustID
                song.providerID = result.string("id")
                let albums = track.rows("releasegroups").filter { $0.string("type") == "Album" }
                if albums.count == 1, let album = albums.first {
                    if !album.string("title").isEmpty { song.album = album.string("title") }
                    if let release = album.rows("releases").first {
                        song.year = release.object("date").number("year")
                        song.track =
                            release.rows("mediums").first?.rows("tracks").first?.number("position") ?? song.track
                    }
                }
                candidates[artists.lookupKey + "|" + title.lookupKey] = song
            }
        }
        guard candidates.count == 1, let song = candidates.values.first else {
            throw MediaError("No unique AcoustID match. Edit the track or use local music tags.")
        }
        return song
    }
}
