import Foundation
import Testing

@testable import MediaCore

@Test func companionMatchesFollowManualCorrections() async throws {
    let f = try Fixture()
    defer { f.cleanup() }
    let subtitle = f.folder.appending(path: "Original.en.forced.srt")
    let nfo = f.folder.appending(path: "Original.nfo")
    let unrelated = f.folder.appending(path: "poster.jpg")
    for file in [subtitle, nfo, unrelated] { try Data("test".utf8).write(to: file) }
    let urls = try Discovery.scan([f.folder])
    #expect(Set(urls) == Set([f.input, subtitle, nfo]))
    #expect(try Discovery.scan([unrelated]) == [unrelated])
    var row = BatchItem(f.input)
    row.media = Media(.episode, "Series", season: 2, episode: 4)
    row.media.title = "Fourth"
    var recipe = Recipe()
    recipe.root = f.folder
    let items = try await recipe.preview([BatchItem(subtitle), row, BatchItem(nfo)])
    #expect(items.allSatisfy { $0.ready })
    #expect(items[0].destination == "TV Shows/Series/Season 02/Series - S02E04 - Fourth.en.forced.srt")
    #expect(items[2].destination.hasSuffix("Fourth.nfo"))
    var independent = BatchItem(subtitle)
    independent.independent = true
    #expect(BatchItem.companions([independent, row]).isEmpty)
    #expect(
        BatchItem.companions([BatchItem(subtitle), row, BatchItem(f.folder.appending(path: "Original.mp4"))]).isEmpty)
}

@Test func catalogMatches() throws {
    let catalog = Catalog(contents: "1\t603\t1999\tThe Matrix\tMatrix\n2\t600\t2000\tThe Matrix\n", anime: false)
    let results = try catalog.search("Matrix", year: 1999)
    #expect(results.count == 1)
    #expect(results.first?.providerID == "603")
    #expect(results.first?.matchedAlias == "Matrix")
    #expect(try catalog.search("The Matrix", year: nil).count == 2)
    #expect(try catalog.search("The Matrix", year: 2001).isEmpty)
}

@Test func referenceFormats() throws {
    let file = URL(filePath: "/in/Breaking.Bad.S02E03.1080p.x265.eng.forced.srt")
    var m = Parser.parse(file)
    m.year = 2008
    m.title = "Bit by a Dead Bee"
    #expect(
        try Naming.relative(file, m, layout: .kodi)
            == "TV Shows/Breaking Bad (2008)/Season 02/Breaking Bad - 2x03 - Bit by a Dead Bee.eng.forced.srt")
    #expect(
        try Naming.relative(file, m, layout: .custom, pattern: "{n} - {s00e00} - {t} [{vf} {vc}]{subt}")
            == "Breaking Bad - S02E03 - Bit by a Dead Bee [1080p x265].eng.forced.srt")
    let anime = URL(filePath: "/in/[Group] One Piece - 1000 (1080p).mkv")
    #expect(
        try Naming.relative(anime, Parser.parse(anime), layout: .custom, pattern: "{n} - {absolute.pad(3)}")
            == "One Piece - 1000.mkv")
    #expect(Parser.parse(URL(filePath: "/in/The Matrix - 1999.mkv")).kind == .movie)
}

@Test func recipePersistence() throws {
    var recipe = Recipe()
    recipe.order = .dvd
    recipe.episodeProvider = .tvdb
    recipe.root = URL(filePath: "/tmp/Test folder")
    let data = try JSONEncoder().encode(recipe)
    #expect(try JSONDecoder().decode(Recipe.self, from: data) == recipe)
}
