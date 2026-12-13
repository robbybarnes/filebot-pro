import Foundation

typealias Object = [String: Any]
extension Dictionary where Key == String, Value == Any {
    func string(_ key: String) -> String { self[key] as? String ?? (self[key] as? NSNumber)?.stringValue ?? "" }
    func number(_ key: String) -> Int? { Int(string(key)) }
    func object(_ key: String) -> Object { self[key] as? Object ?? [:] }
    func rows(_ key: String) -> [Object] { self[key] as? [Object] ?? [] }
}

public enum EpisodeOrder: String, CaseIterable, Codable, Sendable {
    case official, dvd, absolute, digital, story, production

    var tvdbPath: String {
        switch self {
        case .official: "official"
        case .dvd: "dvd"
        case .absolute: "default"
        case .digital: "alternate"
        case .story: "altdvd"
        case .production: "regional"
        }
    }

    var tmdbGroup: Int? {
        switch self {
        case .official: nil
        case .absolute: 2
        case .dvd: 3
        case .digital: 4
        case .story: 5
        case .production: 6
        }
    }
}

public actor Metadata {
    public static let shared = Metadata()
    let session: URLSession
    let readKey: @Sendable (Provider) throws -> String
    private var catalogs = [Provider: Catalog]()
    private var cache = [String: Data]()
    private var token: String?
    private var searches = [String: [Media]]()

    public init(
        session: URLSession = URLSession(configuration: .ephemeral),
        readKey: @escaping @Sendable (Provider) throws -> String = Credentials.key
    ) {
        self.session = session
        self.readKey = readKey
    }

    public func clear() {
        token = nil
        searches.removeAll()
        cache.removeAll()
    }

    func request(_ provider: Provider, _ path: String, _ query: [String: String] = [:], body: Object? = nil)
        async throws -> Object
    {
        try Task.checkCancellation()
        let base: String
        switch provider {
        case .tvmaze: base = "https://api.tvmaze.com/"
        case .tmdb: base = "https://api.themoviedb.org/3/"
        case .tvdb: base = "https://api4.thetvdb.com/v4/"
        case .subtitles: base = "https://api.opensubtitles.com/api/v1/"
        case .omdb: base = "https://www.omdbapi.com/"
        default: throw MediaError("Choose an online provider.")
        }
        let cacheKey = base + path + query.sorted { $0.key < $1.key }.description
        if body == nil, let data = cache[cacheKey] { return try Self.decode(data) }
        var params = query
        var headers = ["User-Agent": "FileBotNative v1.0", "Accept": "application/json"]
        if provider.needsKey {
            let key = try readKey(provider)
            switch provider {
            case .tmdb:
                if key.contains(".") { headers["Authorization"] = "Bearer " + key } else { params["api_key"] = key }
            case .tvdb where path != "login":
                if token == nil {
                    let result = try await request(.tvdb, "login", body: ["apikey": key])
                    let value = result.object("data").string("token")
                    guard !value.isEmpty else { throw MediaError("TheTVDB login failed.") }
                    token = value
                }
                headers["Authorization"] = "Bearer " + (token ?? "")
            case .subtitles: headers["Api-Key"] = key
            case .omdb: params["apikey"] = key
            default: break
            }
        }
        guard var parts = URLComponents(string: base + path) else { throw MediaError("Invalid provider path.") }
        if !params.isEmpty {
            parts.queryItems = params.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = parts.url else { throw MediaError("Invalid provider request.") }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.allHTTPHeaderFields = headers
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, response) = try await session.data(for: request)
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            if code == 401 { token = nil }
            throw MediaError("\(provider.rawValue) returned HTTP \(code).")
        }
        let json = try Self.decode(data)
        if body == nil {
            if cache.count >= 80 { cache.removeAll() }
            cache[cacheKey] = data
        }
        return json
    }

    static func decode(_ data: Data) throws -> Object {
        let raw = try JSONSerialization.jsonObject(with: data)
        if let rows = raw as? [Object] { return ["results": rows] }
        guard let json = raw as? Object else { throw MediaError("Unexpected provider response.") }
        return json
    }

    public func search(
        _ query: String, provider: Provider, kind: Kind = .episode, year: Int? = nil,
        language: String = "en"
    ) async throws -> [Media] {
        let term = query.trimmed
        guard !term.isEmpty else { throw MediaError("Enter a title to search.") }
        let key = "\(provider)|\(kind)|\(year ?? 0)|\(language)|\(term)"
        if let hit = searches[key] { return hit }
        let movie = kind == .movie
        var matches = [Media]()
        switch provider {
        case .catalog, .anime:
            if catalogs[provider] == nil { catalogs[provider] = try Catalog(anime: provider == .anime) }
            matches = try catalogs[provider]?.search(term, year: year) ?? []
        case .tvmaze, .tmdb, .tvdb, .omdb:
            let rows: [Object]
            switch provider {
            case .tvmaze:
                rows = try await request(.tvmaze, "search/shows", ["q": term]).rows("results").map { $0.object("show") }
            case .tmdb:
                var params = ["query": term, "language": language]
                if let year { params[movie ? "year" : "first_air_date_year"] = String(year) }
                rows = try await request(.tmdb, movie ? "search/movie" : "search/tv", params).rows("results")
            case .tvdb:
                rows = try await request(.tvdb, "search", ["query": term, "type": "series"]).rows("data")
            default:
                var params = ["s": term, "type": "movie"]
                if let year { params["y"] = String(year) }
                let json = try await request(.omdb, "", params)
                if json.string("Response") == "False" { throw MediaError(json.string("Error")) }
                rows = json.rows("Search")
            }
            for row in rows {
                let name = row.string(provider == .omdb ? "Title" : movie ? "title" : "name")
                let identifier = row.string(provider == .omdb ? "imdbID" : provider == .tvdb ? "tvdb_id" : "id")
                let date = ["premiered", "release_date", "first_air_date", "first_air_time", "year", "Year"]
                    .map { row.string($0) }.first { !$0.isEmpty }
                guard !name.isEmpty, !identifier.isEmpty else { continue }
                var item = Media(kind, name, year: date.flatMap { Int($0.prefix(4)) })
                item.provider = provider
                item.providerID = identifier
                matches.append(item)
            }
        default: throw MediaError("Use the Subtitles workspace.")
        }
        if searches.count > 300 { searches.removeAll() }
        searches[key] = matches
        return matches
    }

    public func lookup(id: String, provider: Provider, kind: Kind, language: String = "en") async throws -> Media {
        let movie = kind == .movie
        guard provider == .omdb ? id.captures(#"^tt[0-9]+$"#) != nil : (Int(id) ?? 0) > 0 else {
            throw MediaError("Enter a valid \(provider.rawValue) ID.")
        }
        let row: Object
        switch provider {
        case .catalog, .anime:
            if catalogs[provider] == nil { catalogs[provider] = try Catalog(anime: provider == .anime) }
            guard let result = try catalogs[provider]?.search("", year: nil, id: id).first else {
                throw MediaError("ID missing from the offline catalog.")
            }
            return result
        case .tvmaze: row = try await request(.tvmaze, "shows/\(id)")
        case .tmdb: row = try await request(.tmdb, "\(movie ? "movie" : "tv")/\(id)", ["language": language])
        case .tvdb: row = try await request(.tvdb, "series/\(id)").object("data")
        case .omdb: row = try await request(.omdb, "", ["i": id])
        default: throw MediaError("Use a movie or series provider.")
        }
        let name = row.string(provider == .omdb ? "Title" : movie ? "title" : "name")
        guard !name.isEmpty else { throw MediaError("No title found for this ID.") }
        let date = ["premiered", "release_date", "first_air_date", "firstAired", "year", "Year"]
            .map { row.string($0) }.first { !$0.isEmpty }
        var item = Media(kind, name, year: date.flatMap { Int($0.prefix(4)) })
        item.provider = provider
        item.providerID = id
        return item
    }

    public func episodes(_ series: Media, season: Int? = nil, order: EpisodeOrder = .official, language: String = "en")
        async throws -> [Media]
    {
        guard let id = Int(series.providerID), id > 0 else { throw MediaError("Select a series first.") }
        guard order == .official || series.provider == .tvdb || series.provider == .tmdb else {
            throw MediaError("Choose TMDB or TheTVDB for alternate order.")
        }
        var rows = [Object]()
        switch series.provider {
        case .tvmaze:
            rows = try await request(.tvmaze, "shows/\(id)/episodes", ["specials": "1"]).rows("results")
        case .tmdb:
            if let type = order.tmdbGroup {
                let groups = try await request(.tmdb, "tv/\(id)/episode_groups", ["language": language]).rows("results")
                let available = groups.filter { $0.number("type") == type }
                guard
                    let best = available.max(by: {
                        ($0.number("episode_count") ?? 0) < ($1.number("episode_count") ?? 0)
                    }),
                    let groupID = best["id"] as? String, !groupID.isEmpty
                else {
                    throw MediaError("TMDB has no \(order.rawValue) episode group for this series.")
                }
                let group = try await request(.tmdb, "tv/episode_group/\(groupID)", ["language": language])
                return Self.groupEpisodes(
                    group.rows("groups"), series: series, season: season, absolute: order == .absolute)
            }
            let seasons: [Int]
            if let season {
                seasons = [season]
            } else {
                seasons = try await request(.tmdb, "tv/\(id)").rows("seasons").compactMap { $0.number("season_number") }
            }
            for s in seasons {
                rows += try await request(.tmdb, "tv/\(id)/season/\(s)", ["language": language]).rows("episodes")
            }
        case .tvdb:
            for page in 0..<100 {
                let response = try await request(
                    .tvdb, "series/\(id)/episodes/\(order.tvdbPath)", ["page": String(page)])
                rows += response.object("data").rows("episodes")
                if response.object("links").string("next").isEmpty { break }
            }
        default: throw MediaError("Select an episode provider.")
        }
        return rows.compactMap { row in
            guard var s = row.number("season") ?? row.number("seasonNumber") ?? row.number("season_number"),
                var e = row.number("number") ?? row.number("episode_number")
            else { return nil }
            if order == .absolute, s != 0 {
                guard let number = row.number("absoluteNumber"), number > 0 else { return nil }
                s = 1
                e = number
            }
            guard season == nil || s == season else { return nil }
            var media = series
            media.season = s
            media.episode = e
            media.title = row.string("name")
            return media
        }
    }

    static func groupEpisodes(_ groups: [Object], series: Media, season: Int?, absolute: Bool) -> [Media] {
        func byOrder(_ a: Object, _ b: Object) -> Bool { (a.number("order") ?? 0) < (b.number("order") ?? 0) }
        var results = [Media]()
        var counts = [Int: Int]()
        for group in groups.sorted(by: byOrder) {
            guard let number = group.number("order") else { continue }
            let s = absolute && number > 0 ? 1 : number
            if let season, s != season { continue }
            for row in group.rows("episodes").sorted(by: byOrder) {
                counts[s, default: 0] += 1
                var episode = series
                episode.season = s
                episode.episode = counts[s]
                episode.title = row.string("name")
                results.append(episode)
            }
        }
        return results
    }

    public func resolve(
        _ item: Media, using provider: Provider, order: EpisodeOrder = .official, language: String = "en"
    ) async throws -> Media {
        if !item.providerID.isEmpty,
            item.provider == provider || (provider.tag != nil && provider.tag == item.provider?.tag)
        {
            let chosen = try await lookup(id: item.providerID, provider: provider, kind: item.kind, language: language)
            return try await applying(chosen, to: item, order: order, language: language)
        }
        let candidates = try await search(
            item.name, provider: provider, kind: item.kind, year: item.year, language: language)
        let exact = candidates.filter {
            ($0.name.lookupKey == item.name.lookupKey || $0.matchedAlias?.lookupKey == item.name.lookupKey)
                && (item.year == nil || item.year == $0.year)
        }
        guard exact.count == 1, let match = exact.first else {
            throw MediaError("Found \(exact.count) exact matches for \(item.name). Review the title and year.")
        }
        return try await applying(match, to: item, order: order, language: language)
    }

    public func applying(_ match: Media, to item: Media, order: EpisodeOrder = .official, language: String = "en")
        async throws -> Media
    {
        var result = item
        result.provider = match.provider
        result.providerID = match.providerID
        result.name = match.name
        result.year = match.year ?? item.year
        if item.kind == .episode || (item.kind == .anime && match.provider != .anime) {
            guard let season = item.season, let first = item.episode else {
                throw MediaError("Enter a season and episode.")
            }
            let last = item.lastEpisode ?? first
            guard last >= first, last <= 9999, first >= 0 else { throw MediaError("Check the episode range.") }
            let choices = try await episodes(match, season: season, order: order, language: language)
            let titles = try (first...last).map { n -> String in
                let options = choices.filter { $0.episode == n }
                guard options.count == 1, let title = options.first?.title, !title.isEmpty else {
                    throw MediaError("No unique episode for \(match.name) S\(season)E\(n).")
                }
                return title
            }
            result.title = titles.joined(separator: " + ")
        }
        return result
    }
}
