import Foundation
import Testing

@testable import MediaCore

@Test func stableFilesOnly() throws {
    let f = try Fixture()
    defer { f.cleanup() }
    let downloads = f.folder.appending(path: "Completed")
    let output = f.folder.appending(path: "Library")
    let file = downloads.appending(path: "episode.mkv")
    let fm = FileManager.default
    for url in [downloads, output] { try fm.createDirectory(at: url, withIntermediateDirectories: false) }
    try Data("partial".utf8).write(to: file)
    try Data("poster".utf8).write(to: downloads.appending(path: "poster.jpg"))
    try Data().write(to: downloads.appending(path: "empty.mkv"))
    var inbox = try WatchFolder(source: downloads, output: output)
    #expect(try inbox.poll().isEmpty)
    try Data("complete".utf8).write(to: file)
    #expect(try inbox.poll().isEmpty)
    #expect(try inbox.poll().map(\.path) == [file.path])
    #expect(try inbox.poll().isEmpty)
    let plan = try Proposal(source: file, root: output, relative: "new.mkv")
    try inbox.validate(plan)
    try Data("changed again".utf8).write(to: file)
    let changed = try Proposal(source: file, root: output, relative: "new.mkv")
    #expect(throws: MediaError.self) { try inbox.validate(changed) }
    #expect(try inbox.poll().isEmpty)
    #expect(try inbox.poll().count == 1)
    try inbox.validate(changed)
    try fm.moveItem(at: output, to: f.folder.appending(path: "Old"))
    try fm.createDirectory(at: output, withIntermediateDirectories: false)
    #expect(throws: MediaError.self) { try inbox.poll() }
}

@Test func nestedFoldersRefused() throws {
    let f = try Fixture()
    defer { f.cleanup() }
    let sub = f.folder.appending(path: "Library")
    try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: false)
    #expect(throws: MediaError.self) { try WatchFolder(source: f.folder, output: sub) }
    #expect(throws: MediaError.self) { try WatchFolder(source: sub, output: f.folder) }
    #expect(throws: MediaError.self) { try WatchFolder(source: sub, output: sub) }
}
