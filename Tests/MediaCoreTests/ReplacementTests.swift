import Foundation
import Testing

@testable import MediaCore

private func exerciseMoves(in parent: URL) throws {
    let fm = FileManager.default
    let base = parent.appending(path: ".filebot-native-tests-" + UUID().uuidString)
    try fm.createDirectory(at: base, withIntermediateDirectories: false)
    defer { try? fm.removeItem(at: base) }
    let incoming = base.appending(path: "Input")
    let library = base.appending(path: "Library")
    for folder in [incoming, library] { try fm.createDirectory(at: folder, withIntermediateDirectories: false) }
    let journal = Journal(directory: base.appending(path: "Receipts"))
    let src = incoming.appending(path: "Original.mkv")
    let relative = "Test Series/Season 02/Episode.mkv"
    let dst = library.appending(path: relative)
    let new = Data("New episode".utf8)
    let old = Data("Old episode".utf8)
    try new.write(to: src)
    let plan = try Proposal(source: src, root: library, relative: relative)
    let moved = try journal.apply(plan, operation: .move)
    #expect(!fm.fileExists(atPath: src.path))
    #expect(try Data(contentsOf: dst) == new)
    try journal.undo(moved)
    #expect(try Data(contentsOf: src) == new)
    #expect(!fm.fileExists(atPath: dst.path))

    try old.write(to: dst)
    // Read the newly written fixture back before snapshotting it. SMB can publish
    // the server's final modification time only on the first subsequent open.
    #expect(try Data(contentsOf: dst) == old)
    let collision = try Proposal(source: src, root: library, relative: relative, reviewExisting: true)
    #expect(collision.requiresOverwrite)
    #expect(throws: MediaError.self) { try journal.apply(collision, operation: .move) }
    #expect(try Data(contentsOf: dst) == old)
    let replaced = try journal.apply(collision, operation: .move, overwrite: true)
    let backup = try #require(replaced.backup)
    #expect(try Data(contentsOf: dst) == new)
    #expect(try Data(contentsOf: backup) == old)
    #expect(!fm.fileExists(atPath: src.path))
    try journal.undo(replaced)
    #expect(try Data(contentsOf: src) == new)
    #expect(try Data(contentsOf: dst) == old)
    #expect(!fm.fileExists(atPath: backup.path))
}

@Test func moveAndReplaceRoundTrip() throws {
    try exerciseMoves(in: FileManager.default.temporaryDirectory.resolvingSymlinksInPath())
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["FILEBOT_NATIVE_TEST_VOLUME"] != nil))
func mountedVolumeRoundTrip() throws {
    let root = try #require(ProcessInfo.processInfo.environment["FILEBOT_NATIVE_TEST_VOLUME"])
    try exerciseMoves(in: URL(filePath: root))
}

@Test func staleOverwriteConsent() throws {
    let f = try Fixture()
    defer { f.cleanup() }
    try Data("one".utf8).write(to: f.output)
    let plan = try Proposal(source: f.input, root: f.folder, relative: "Renamed.mkv", reviewExisting: true)
    try Data("edited".utf8).write(to: f.output)
    #expect(throws: MediaError.self) { try f.journal.apply(plan, operation: .move, overwrite: true) }
    #expect(try Data(contentsOf: f.output) == Data("edited".utf8))
    #expect(try f.journal.entries().isEmpty)
    #expect(throws: MediaError.self) {
        try Proposal(source: f.input, root: f.folder, relative: "Original.mkv", reviewExisting: true)
    }
}

@Test func copyOverwriteAndChangedBackup() throws {
    let f = try Fixture()
    defer { f.cleanup() }
    try Data("previous".utf8).write(to: f.output)
    let plan = try Proposal(source: f.input, root: f.folder, relative: "Renamed.mkv", reviewExisting: true)
    let receipt = try f.journal.apply(plan, operation: .copy, overwrite: true)
    let backup = try #require(receipt.backup)
    #expect(try Data(contentsOf: backup) == Data("previous".utf8))
    try Data("modified backup".utf8).write(to: backup)
    #expect(throws: MediaError.self) { try f.journal.undo(receipt) }
    #expect(try Data(contentsOf: f.output) == Data("hello".utf8))
}

@Test func skipVideoSkipsAssociatedFiles() async throws {
    let f = try Fixture()
    defer { f.cleanup() }
    var recipe = Recipe()
    recipe.action = .move
    recipe.layout = .custom
    recipe.pattern = "Renamed"
    let sibling = f.folder.appending(path: "Original.nfo")
    try Data().write(to: sibling)
    try Data("Existing".utf8).write(to: f.output)
    let items = try await recipe.preview([BatchItem(sibling), BatchItem(f.input)], reviewExisting: true)
    var review = ReviewBatch(items, action: recipe.action)
    #expect(review.rows.count == 2)
    #expect(review.approved.isEmpty)
    review.overwrite.insert(f.input)
    #expect(review.approved.map(\.source) == [f.input, sibling])
}

@Test func reservationRefusesLateCollision() throws {
    let f = try Fixture()
    defer { f.cleanup() }
    try Data("keep".utf8).write(to: f.output)
    #expect(throws: MediaError.self) {
        try ExclusiveMove.reservedRename(f.input, f.output, expecting: f.plan.sourceStamp)
    }
    #expect(try Data(contentsOf: f.output) == Data("keep".utf8))
    #expect(try Data(contentsOf: f.input) == Data("hello".utf8))
}
