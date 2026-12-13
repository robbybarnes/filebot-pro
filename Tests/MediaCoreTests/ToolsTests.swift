import Foundation
import Testing

@testable import MediaCore

@Test func subtitleConversion() throws {
    let vtt = try SubtitleTools.convert("1\r\n00:00:01,000 --> 00:00:02,500\r\nHello\r\n", toVTT: true, shift: -0.5)
    #expect(vtt == "WEBVTT\n\n1\n00:00:00.500 --> 00:00:02.000\nHello\n")
    #expect(try SubtitleTools.convert(vtt, toVTT: false, shift: 0.5) == "1\n00:00:01,000 --> 00:00:02,500\nHello\n")
    #expect(throws: MediaError.self) { try SubtitleTools.convert(vtt, toVTT: false, shift: .infinity) }
    #expect(throws: MediaError.self) { try SubtitleTools.convert("Invalid", toVTT: true, shift: 0) }
}

@Test func subtitleHash() throws {
    let f = try Fixture()
    defer { f.cleanup() }
    #expect(try SubtitleTools.movieHash(f.input) == nil)
    var data = Data(count: 131072)
    data[0] = 1
    data[65537] = 1
    try data.write(to: f.input)
    #expect(try SubtitleTools.movieHash(f.input) == "0000000000020101")
}

@Test(arguments: Digest.allCases)
func checksumRoundtrip(_ digest: Digest) throws {
    if digest == .sha3 {
        #if compiler(>=6.2)
            guard #available(macOS 26, *) else { return }
        #else
            return
        #endif
    }
    let f = try Fixture()
    defer { f.cleanup() }
    let manifest = f.folder.appending(path: "Checksums." + digest.rawValue)
    let line = try digest.line(f.input)
    try Data((line + "\n").utf8).write(to: manifest)
    #expect(try digest.verify(manifest) == ["OK  Original.mkv"])
    try Data("different".utf8).write(to: f.input)
    #expect(try digest.verify(manifest) == ["MISMATCH  Original.mkv"])
}

@Test func namingAndPartitioning() throws {
    #expect(try LibraryTools.sequence(from: 9, to: 10, pattern: "Part {i.pad(2)}") == ["Part 09", "Part 10"])
    #expect(throws: MediaError.self) { try LibraryTools.sequence(from: 0, to: 10_000, pattern: "{i}") }
    let f = try Fixture()
    defer { f.cleanup() }
    try Data("world".utf8).write(to: f.output)
    let files = [f.input, f.output]
    #expect(try LibraryTools.partitions(files, capacity: 10) == [files])
    #expect(try LibraryTools.partitions(files, capacity: 7) == [[f.input], [f.output]])
    #expect(throws: MediaError.self) { try LibraryTools.partitions(files, capacity: 4) }
    #expect(try MediaTools.duplicates(files).isEmpty)
    try Data("hello".utf8).write(to: f.output)
    #expect(try MediaTools.duplicates(files) == [files])
}

@Test func nfoEscaping() throws {
    var movie = Media(.movie, "A & B <C>", year: 2004)
    movie.provider = .catalog
    movie.providerID = "77"
    let xml = try XMLDocument(data: LibraryTools.nfo(movie))
    #expect(try xml.nodes(forXPath: "/movie/title").first?.stringValue == movie.name)
    #expect(try xml.nodes(forXPath: "/movie/uniqueid[@type='tmdb']").first?.stringValue == "77")
    #expect(throws: MediaError.self) { try LibraryTools.nfo(Media(.file, "Text")) }
}

@Test func episodeGroups() {
    let series = Media(.episode, "Series")
    let groups: [Object] = [
        ["order": 2, "episodes": [["order": 0, "name": "Third"]]],
        ["order": 0, "episodes": [["order": 0, "name": "Special"]]],
        ["order": 1, "episodes": [["order": 1, "name": "Second"], ["order": 0, "name": "First"]]],
    ]
    let all = Metadata.groupEpisodes(groups, series: series, season: nil, absolute: false)
    #expect(all.map(\.title) == ["Special", "First", "Second", "Third"])
    #expect(all.map(\.code) == ["S00E01", "S01E01", "S01E02", "S02E01"])
    let absolute = Metadata.groupEpisodes(groups, series: series, season: 1, absolute: true)
    #expect(absolute.map(\.code) == ["S01E01", "S01E02", "S01E03"])
}

@Test func discovery() throws {
    let f = try Fixture()
    defer { f.cleanup() }
    let fm = FileManager.default
    let sub = f.folder.appending(path: "Season 1")
    try fm.createDirectory(at: sub, withIntermediateDirectories: true)
    let episode = sub.appending(path: "S01E02.mkv")
    try Data().write(to: episode)
    try Data().write(to: sub.appending(path: ".hidden.mkv"))
    try fm.createSymbolicLink(at: f.output, withDestinationURL: f.input)
    #expect(try Discovery.scan([f.folder], recursive: false) == [f.input])
    let found = try Discovery.scan([f.folder, f.input])
    #expect(found == [f.input, episode])
}

@Test(arguments: [FileAction.symlink, .duplicate, .hardlink, .clone])
func linkAndClone(_ action: FileAction) throws {
    let f = try Fixture()
    defer { f.cleanup() }
    if action == .clone,
        try f.folder.resourceValues(forKeys: [.volumeSupportsFileCloningKey]).volumeSupportsFileCloning != true
    {
        return
    }
    let receipt = try f.journal.apply(f.plan, operation: action)
    #expect(receipt.complete)
    #expect(try Data(contentsOf: f.output) == Data("hello".utf8))
    if action == .clone {
        #expect(receipt.output?.inode != receipt.input.inode)
        #expect(receipt.sha256 != nil)
    }
    if action == .hardlink { #expect(receipt.output?.inode == receipt.input.inode) }
}

@Test func archiveRoundTrip() throws {
    let f = try Fixture()
    defer { f.cleanup() }
    let archive = f.folder.appending(path: "Test.tar")
    _ = try MediaTools.run("/usr/bin/tar", ["-cf", archive.path, "-C", f.folder.path, f.input.lastPathComponent])
    let extracted = try MediaTools.extract(archive, into: f.folder)
    #expect(try Data(contentsOf: extracted.appendingPathComponent(f.input.lastPathComponent)) == Data("hello".utf8))
    #expect(throws: MediaError.self) { try MediaTools.extract(archive, into: f.folder) }
}
