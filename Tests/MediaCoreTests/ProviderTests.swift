import Foundation
import Testing

@testable import MediaCore

/// No provider keys, Keychain access or external network calls in these tests.
private final class FixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let url = request.url else { return }
        let header = request.value(forHTTPHeaderField: "Authorization")
        let json: String
        switch (url.host, url.path) {
        case ("api.tvmaze.com", "/search/shows"):
            json =
                #"[{"show":{"name":"Series","id":1,"premiered":"1999-01-01"}},{"show":{"name":"Series","id":2,"premiered":"2010-01-01"}}]"#
        case ("api.tvmaze.com", "/shows/1/episodes"):
            json = #"[{"season":1,"number":1,"name":"Pilot"},{"season":1,"number":2,"name":"Second"}]"#
        case ("api.themoviedb.org", "/3/tv/8/episode_groups") where header == "Bearer mock.token":
            json = #"{"results":[{"id":"dvd-group","type":3,"episode_count":1}]}"#
        case ("api.themoviedb.org", "/3/tv/episode_group/dvd-group") where header == "Bearer mock.token":
            json = #"{"groups":[{"order":1,"episodes":[{"order":0,"name":"DVD premiere"}]}]}"#
        case ("api.themoviedb.org", "/3/movie/7") where header == "Bearer mock.token":
            json = #"{"title":"Movie","id":7,"release_date":"2021-02-01"}"#
        case ("api4.thetvdb.com", "/v4/login") where request.httpMethod == "POST":
            json = #"{"data":{"token":"fixture"}}"#
        case ("api4.thetvdb.com", "/v4/series/4/episodes/dvd") where header == "Bearer fixture":
            if url.query == "page=0" {
                json =
                    #"{"data":{"episodes":[{"seasonNumber":2,"number":1,"name":"Part 1"}]},"links":{"next":"page-two"}}"#
            } else if url.query == "page=1" {
                json = #"{"data":{"episodes":[{"seasonNumber":2,"number":2,"name":"Part 2"}]},"links":{"next":null}}"#
            } else {
                json = "{}"
            }
        case ("www.omdbapi.com", "/") where url.query?.contains("apikey=fixture") == true:
            json = #"{"Search":[{"Title":"Film","imdbID":"tt2000","Year":"2000"}]}"#
        case ("api.opensubtitles.com", "/api/v1/subtitles")
        where request.value(forHTTPHeaderField: "Api-Key") == "fixture":
            json =
                #"{"data":[{"attributes":{"language":"en","hearing_impaired":true,"download_count":17,"files":[{"file_id":555,"file_name":"Sample.srt"}]}}]}"#
        case ("api.acoustid.org", "/v2/lookup") where request.httpMethod == "POST":
            json =
                #"{"status":"ok","results":[{"score":0.99,"id":"track","recordings":[{"title":"Song","duration":200,"artists":[{"name":"Artist"}],"releasegroups":[{"type":"Album","title":"Record"}]}]}]}"#
        default:
            client?.urlProtocol(self, didFailWithError: MediaError("Unexpected fixture request \(url.path)"))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private func fixtureService() -> Metadata {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [FixtureProtocol.self]
    return Metadata(session: URLSession(configuration: config), readKey: { $0 == .tmdb ? "mock.token" : "fixture" })
}

@Test func ambiguousAndMultipleEpisodes() async throws {
    let service = fixtureService()
    let row = Media(.episode, "Series", season: 1, episode: 1)
    await #expect(throws: MediaError.self) { try await service.resolve(row, using: .tvmaze) }
    var explicit = row
    explicit.year = 1999
    explicit.lastEpisode = 2
    let show = try await service.resolve(explicit, using: .tvmaze)
    #expect(show.title == "Pilot + Second")
    #expect(show.providerID == "1")
    await #expect(throws: MediaError.self) { try await service.episodes(show, order: .dvd) }
}

@Test func metadataProviders() async throws {
    let service = fixtureService()
    let film = try await service.lookup(id: "7", provider: .tmdb, kind: .movie)
    #expect(film.idTag.trimmed == "{tmdb-7}")
    #expect(film.year == 2021)
    let imdb = try await service.search("Film", provider: .omdb, kind: .movie)
    #expect(imdb.first?.providerID == "tt2000")
    var series = Media(.episode, "Series")
    series.provider = .tmdb
    series.providerID = "8"
    let dvd = try await service.episodes(series, order: .dvd)
    #expect(dvd.first?.title == "DVD premiere")
    await #expect(throws: MediaError.self) { try await service.episodes(series, order: .story) }
    series.provider = .tvdb
    series.providerID = "4"
    let paged = try await service.episodes(series, order: .dvd)
    #expect(paged.map(\.code) == ["S02E01", "S02E02"])
}

@Test func subtitleAndMusicProviders() async throws {
    let service = fixtureService()
    let subtitles = try await service.subtitles("Example", language: "en")
    #expect(subtitles.first?.id == 555)
    #expect(subtitles.first?.hearingImpaired == true)
    let track = try await service.identify(fingerprint: "sample", seconds: 200, fallback: Media(.music, "Unknown"))
    #expect(track.artist == "Artist")
    #expect(track.name == "Song")
    #expect(track.album == "Record")
    await #expect(throws: MediaError.self) {
        try await service.identify(fingerprint: "sample", seconds: 400, fallback: Media(.music, "Unknown"))
    }
}
