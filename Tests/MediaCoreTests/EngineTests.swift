import Foundation
import Testing

@testable import MediaCore

struct Fixture {
    let folder: URL
    let input: URL
    let output: URL
    let journal: Journal
    let plan: Proposal
    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        input = folder.appending(path: "Original.mkv")
        output = folder.appending(path: "Renamed.mkv")
        try Data("hello".utf8).write(to: input)
        plan = try Proposal(source: input, root: folder, relative: "Renamed.mkv")
        journal = Journal(directory: folder.appending(path: "history"))
    }
    func cleanup() { try? FileManager.default.removeItem(at: folder) }
}

@Test(arguments: FileAction.allCases)
func lateCollision(_ action: FileAction) throws {
    let f = try Fixture()
    defer { f.cleanup() }
    try Data("keep".utf8).write(to: f.output)
    #expect(throws: MediaError.self) { try f.journal.apply(f.plan, operation: action) }
    #expect(try Data(contentsOf: f.output) == Data("keep".utf8))
    #expect(try Data(contentsOf: f.input) == Data("hello".utf8))
    #expect(try f.journal.entries().isEmpty)
}

@Test func changedSource() throws {
    let f = try Fixture()
    defer { f.cleanup() }
    try Data("different".utf8).write(to: f.input)
    #expect(throws: MediaError.self) { try f.journal.apply(f.plan, operation: .move) }
    #expect(!FileManager.default.fileExists(atPath: f.output.path))
}

@Test func noSymlinkDestinations() throws {
    let f = try Fixture()
    defer { f.cleanup() }
    try FileManager.default.createSymbolicLink(atPath: f.output.path, withDestinationPath: "missing")
    #expect(throws: MediaError.self) { try f.journal.apply(f.plan, operation: .copy) }
    #expect(throws: MediaError.self) {
        try Proposal(source: f.input, root: f.folder, relative: "Renamed.mkv/sub/movie")
    }
    #expect(throws: MediaError.self) { try Proposal(source: f.input, root: f.folder, relative: "../movie") }
}

@Test func lostRoot() throws {
    let f = try Fixture()
    defer { f.cleanup() }
    let root = f.folder.appending(path: "mount")
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    let plan = try Proposal(source: f.input, root: root, relative: "Movies/Movie.mkv")
    try FileManager.default.moveItem(at: root, to: f.folder.appending(path: "disconnected"))
    #expect(throws: MediaError.self) { try f.journal.apply(plan, operation: .copy) }
    #expect(!FileManager.default.fileExists(atPath: root.path))
}

@Test(arguments: [FileAction.move, .keeplink])
func reversibleMove(_ operation: FileAction) throws {
    let f = try Fixture()
    defer { f.cleanup() }
    try f.journal.apply(f.plan, operation: operation)
    let receipt = try #require(f.journal.entries().first)
    try f.journal.undo(receipt)
    #expect(try Data(contentsOf: f.input) == Data("hello".utf8))
    #expect(!FileManager.default.fileExists(atPath: f.output.path))
    #expect(try f.journal.entries().first?.undone == true)
    #expect(throws: MediaError.self) { try f.journal.undo(receipt) }
}

@Test func undoPreservesReusedPath() throws {
    let f = try Fixture()
    defer { f.cleanup() }
    let receipt = try f.journal.apply(f.plan, operation: .move)
    try Data("new".utf8).write(to: f.input)
    #expect(throws: MediaError.self) { try f.journal.undo(receipt) }
    #expect(try Data(contentsOf: f.input) == Data("new".utf8))
    #expect(try Data(contentsOf: f.output) == Data("hello".utf8))
}

@Test func verifiedCopy() throws {
    let f = try Fixture()
    defer { f.cleanup() }
    let receipt = try f.journal.apply(f.plan, operation: .copy)
    #expect(receipt.sha256 == "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824")
    #expect(try Digest.sfv.compute(f.input) == "3610A686")
    try Data("changed".utf8).write(to: f.output)
    #expect(throws: MediaError.self) { try f.journal.undo(receipt) }
    #expect(try Data(contentsOf: f.output) == Data("changed".utf8))
}

@Test func aliasConflict() throws {
    let f = try Fixture()
    defer { f.cleanup() }
    let second = f.folder.appending(path: "second.mkv")
    try Data().write(to: second)
    let other = try Proposal(source: second, root: f.folder, relative: "RENAMED.mkv")
    #expect(Proposal.conflicts([f.plan, other]).count == 2)
}

@Test func parsingAndSidecars() throws {
    let file = URL(filePath: "/in/Breaking.Bad.S01E01-E02.1080p.WEB-DL.en.forced.srt")
    let parsed = Parser.parse(file)
    #expect(parsed.code == "S01E01-E02")
    #expect(parsed.suffix == ".en.forced")
    #expect(parsed.title.isEmpty)
    #expect(
        try Naming.relative(file, parsed, layout: .plexID)
            == "TV Shows/Breaking Bad/Season 01/Breaking Bad - S01E01-E02.en.forced.srt")
    let special = URL(filePath: "/in/Example.S00E04.The.Holiday.mkv")
    #expect(
        try Naming.relative(special, Parser.parse(special), layout: .plex)
            == "TV Shows/Example/Specials/Example - S00E04 - The Holiday.mkv")
    let movie = URL(filePath: "/in/The.Matrix.1999.2160p.mkv")
    var info = Parser.parse(movie)
    info.provider = .catalog
    info.providerID = "603"
    #expect(
        try Naming.relative(movie, info, layout: .plexID) == "Movies/The Matrix (1999) {tmdb-603}/The Matrix (1999).mkv"
    )
    #expect(
        try Naming.relative(movie, info, layout: .custom, pattern: "{n} ({y}) [{vf}]")
            == "The Matrix (1999) [2160p].mkv")
    for pattern in ["../{fn}", "/{n}", "{unknown}", "{t}", "folder//{n}"] {
        #expect(throws: MediaError.self) { try Naming.relative(movie, info, layout: .custom, pattern: pattern) }
    }
}
