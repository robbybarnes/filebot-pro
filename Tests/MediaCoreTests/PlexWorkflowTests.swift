import Foundation
import Testing

@testable import MediaCore

private let release = "dexter.resurrection.s02e07.hdr.2160p.web.h265-cakes"
private let series = "Dexter - Resurrection {tmdb-259909}"

@Test func releaseFolderScan() throws {
    let f = try Fixture()
    defer { f.cleanup() }
    let inbox = f.folder.appending(path: "Episode")
    let samples = inbox.appending(path: "Sample")
    try FileManager.default.createDirectory(at: samples, withIntermediateDirectories: true)
    let files = ["mkv", "srr", "nfo"].map { inbox.appending(path: release + "." + $0) }
    let clip = samples.appending(path: release + "-sample.mkv")
    let trailer = inbox.appending(path: release + ".Sample.mkv")
    for file in files + [clip, trailer] { try Data("test".utf8).write(to: file) }
    #expect(try Set(Discovery.scan([inbox])) == Set(files))
    #expect(try Discovery.scan([inbox], all: true).count == 5)
    #expect(try Discovery.scan([clip]) == [clip])
    #expect(Parser.parse(files[0]).title.isEmpty)
}

@Test func plexUsesTaggedFolderAndFilename() async throws {
    let f = try Fixture()
    defer { f.cleanup() }
    let tv = f.folder.appending(path: "TV Shows")
    for folder in [series, "dexter resurrection"] {
        try FileManager.default.createDirectory(
            at: tv.appending(path: folder + "/Season 02"), withIntermediateDirectories: true)
    }
    var row = BatchItem(f.input)
    row.media = Media(.episode, "Dexter: Resurrection", year: 2025, season: 2, episode: 7)
    row.media.title = "Game On"
    row.media.provider = .tvmaze
    var recipe = Recipe()
    for root in [f.folder, tv] {
        recipe.root = root
        let preview = try await recipe.preview([row])
        let destination = try #require(preview.first?.plan?.destination)
        #expect(
            destination.path
                == tv.appending(path: series + "/Season 02/Dexter - Resurrection - S02E07 - Game On.mkv").path)
    }
}

@Test func blockedVideoBlocksItsCompanions() async throws {
    let f = try Fixture()
    defer { f.cleanup() }
    let nfo = f.folder.appending(path: "Original.nfo")
    try Data("metadata".utf8).write(to: nfo)
    var recipe = Recipe()
    recipe.root = f.folder
    var video = BatchItem(f.input)
    video.media = Media(.movie, "Film", year: 2025)
    let companion = BatchItem(nfo)
    let first = try await recipe.preview([video, companion])
    let plan = try #require(first.first?.plan)
    try f.journal.apply(plan, operation: .copy)
    let blocked = try await recipe.preview([video, companion])
    #expect(blocked.allSatisfy { !$0.ready })
    video.included = false
    let excluded = try await recipe.preview([video, companion])
    #expect(excluded.allSatisfy { !$0.ready })
}

@Test func sameEpisodeDifferentTitleStillRequiresReview() async throws {
    let f = try Fixture()
    defer { f.cleanup() }
    let season = f.folder.appending(path: "TV Shows/" + series + "/Season 02")
    try FileManager.default.createDirectory(at: season, withIntermediateDirectories: true)
    let existing = season.appending(path: "Dexter - Resurrection - S02E07 - Different Title.mkv")
    try Data("existing episode".utf8).write(to: existing)
    var recipe = Recipe()
    recipe.root = f.folder
    recipe.action = .move
    var video = BatchItem(f.input)
    video.media = Media(.episode, "Dexter: Resurrection", season: 2, episode: 7)
    video.media.title = "Game On"
    let preview = try await recipe.preview([video], reviewExisting: true)
    let plan = try #require(preview.first?.plan)
    #expect(plan.destination.path == existing.path)
    #expect(plan.requiresOverwrite)
    #expect(ReviewBatch(preview, action: .move).approved.isEmpty)
    let cli = try await recipe.preview([video])
    #expect(cli.first?.plan == nil)
}

@Test func ambiguousLibraryAndConflictingInputs() async throws {
    let f = try Fixture()
    defer { f.cleanup() }
    let tv = f.folder.appending(path: "TV Shows")
    for name in ["Show {tmdb-1}", "Show {tmdb-2}"] {
        try FileManager.default.createDirectory(at: tv.appending(path: name), withIntermediateDirectories: true)
    }
    var episode = BatchItem(f.input)
    episode.media = Media(.episode, "Show", season: 1, episode: 2)
    var recipe = Recipe()
    recipe.root = f.folder
    let ambiguous = try await recipe.preview([episode], reviewExisting: true)
    #expect(ambiguous.first?.plan == nil)
    episode.media.provider = .tmdb
    episode.media.providerID = "1"
    let one = try await recipe.preview([episode])
    #expect(one.first?.destination.contains("Show {tmdb-1}") == true)
    try Data().write(to: f.output)
    var other = BatchItem(f.output)
    other.media = episode.media
    let two = try await recipe.preview([episode, other], reviewExisting: true)
    #expect(two.allSatisfy { $0.plan == nil })
}
