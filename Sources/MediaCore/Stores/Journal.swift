import Darwin
import Foundation

public struct Receipt: Codable, Identifiable, Sendable {
    public let id: UUID
    public let date: Date
    public let source: URL
    public let destination: URL
    public let operation: FileAction
    let input: Stamp
    let parent: Stamp
    var output: Stamp?
    var link: Stamp?
    var sha256: String?
    public internal(set) var backup: URL?
    var backupStamp: Stamp?
    public internal(set) var undone = false
    public var complete: Bool { output != nil }
    public var plexRoot: URL? {
        let tv = destination.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return tv.lastPathComponent.lowercased() == "tv shows" ? tv.deletingLastPathComponent() : nil
    }

    init(_ plan: Proposal, _ operation: FileAction) throws {
        id = UUID()
        date = Date()
        source = plan.source
        destination = plan.destination
        input = plan.sourceStamp
        parent = try Stamp(source.deletingLastPathComponent().resolvingSymlinksInPath())
        self.operation = operation
    }
}

public struct Journal: Sendable {
    public let directory: URL
    public init(directory: URL? = nil) {
        self.directory = directory ?? URL.applicationSupportDirectory.appending(path: "FileBot Native/History")
    }

    public func entries() throws -> [Receipt] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: directory.path) else { return [] }
        return try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            .filter { $0.pathExtension == "json" }
            .map { try JSONDecoder().decode(Receipt.self, from: Data(contentsOf: $0)) }
            .sorted { $0.date > $1.date }
    }

    func save(_ record: Receipt) throws {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let url = directory.appendingPathComponent(record.id.uuidString + ".json")
        try JSONEncoder().encode(record).write(to: url, options: .atomic)
    }

    private func copy(_ plan: Proposal, clone: Bool) throws -> String {
        let digest = try Digest.sha256.compute(plan.source)
        try plan.validate(create: true)
        let flags = copyfile_flags_t(
            COPYFILE_DATA | COPYFILE_EXCL | COPYFILE_NOFOLLOW | (clone ? COPYFILE_CLONE_FORCE : 0))
        guard copyfile(plan.source.path, plan.destination.path, nil, flags) == 0 else {
            throw ioError(plan.destination)
        }
        guard try Stamp(plan.source) == plan.sourceStamp, try Digest.sha256.compute(plan.destination) == digest else {
            throw MediaError("Verification failed. Both paths were retained for review.")
        }
        return digest
    }

    @discardableResult
    public func apply(_ plan: Proposal, operation: FileAction, overwrite: Bool = false) throws -> Receipt {
        try Task.checkCancellation()
        guard !plan.requiresOverwrite || (overwrite && (operation == .move || operation == .copy)) else {
            throw MediaError("This destination needs an explicit Overwrite choice.")
        }
        try plan.validate(create: false)
        var receipt = try Receipt(plan, operation)
        if plan.requiresOverwrite {
            receipt.backup = plan.destination.deletingLastPathComponent()
                .appending(path: ".filebot-\(receipt.id.uuidString).backup")
        }
        // Write intent before the first change. Interrupted work is visible but cannot be undone blindly.
        try save(receipt)
        try plan.validate(create: true)
        if let old = plan.existingStamp, let backup = receipt.backup {
            try ExclusiveMove.perform(plan.destination, backup, expecting: old)
            do {
                receipt.backupStamp = try Stamp(backup)
                try save(receipt)
                return try write(plan.afterBackup(), operation: operation, receipt: receipt)
            } catch {
                let original = error
                do {
                    try requireVacant(plan.destination)
                    let saved = try Stamp(backup)
                    guard old.sameObject(saved), old.size == saved.size else { throw MediaError("Backup changed.") }
                    try ExclusiveMove.perform(backup, plan.destination, expecting: saved)
                    receipt.backup = nil
                    receipt.backupStamp = nil
                    try save(receipt)
                } catch {
                    throw MediaError(
                        "\(original.localizedDescription) Inspect the destination and backup at \(backup.path).")
                }
                throw original
            }
        }
        return try write(plan, operation: operation, receipt: receipt)
    }

    private func write(_ plan: Proposal, operation: FileAction, receipt initial: Receipt) throws -> Receipt {
        var receipt = initial
        switch operation {
        case .move, .keeplink:
            try ExclusiveMove.perform(plan.source, plan.destination, expecting: plan.sourceStamp)
            if operation == .keeplink {
                do {
                    try FileManager.default.createSymbolicLink(at: plan.source, withDestinationURL: plan.destination)
                    receipt.link = try Stamp(plan.source)
                } catch {
                    try ExclusiveMove.perform(plan.destination, plan.source, expecting: Stamp(plan.destination))
                    throw error
                }
            }
        case .copy, .clone:
            receipt.sha256 = try copy(plan, clone: operation == .clone)
        case .hardlink, .duplicate:
            if link(plan.source.path, plan.destination.path) != 0 {
                guard operation == .duplicate, errno == EXDEV || errno == ENOTSUP || errno == EPERM else {
                    throw ioError(plan.destination)
                }
                receipt.sha256 = try copy(plan, clone: false)
            }
        case .symlink:
            try FileManager.default.createSymbolicLink(at: plan.destination, withDestinationURL: plan.source)
        }
        let output = try Stamp(plan.destination)
        if operation == .symlink {
            guard output.mode == S_IFLNK else { throw MediaError("Unexpected link result.") }
        } else if operation == .move || operation == .keeplink {
            guard plan.sourceStamp.sameObject(output), plan.size == output.size else {
                throw MediaError("Moved file changed. Check History.")
            }
        } else if receipt.sha256 == nil {
            guard output == plan.sourceStamp else { throw MediaError("File identity changed. Review both paths.") }
        } else if output.mode != S_IFREG || output.size != plan.size {
            throw MediaError("Unexpected copy result. Review both paths.")
        }
        if operation == .move { try requireVacant(plan.source) }
        receipt.output = output
        try save(receipt)
        return receipt
    }

    public func undo(_ entry: Receipt) throws {
        let url = directory.appendingPathComponent(entry.id.uuidString + ".json")
        var record = try JSONDecoder().decode(Receipt.self, from: Data(contentsOf: url))
        guard record.id == entry.id, let output = record.output, !record.undone,
            try Stamp(record.destination) == output,
            try record.parent.sameObject(Stamp(record.source.deletingLastPathComponent().resolvingSymlinksInPath()))
        else {
            throw MediaError("The recorded paths changed or the operation is incomplete.")
        }
        let fm = FileManager.default
        if let backup = record.backup {
            guard let saved = record.backupStamp, try Stamp(backup) == saved else {
                throw MediaError("Backup changed. No files were moved.")
            }
        }
        switch record.operation {
        case .move:
            try requireVacant(record.source)
            try ExclusiveMove.perform(record.destination, record.source, expecting: output)
        case .keeplink:
            guard try Stamp(record.source) == record.link,
                try fm.destinationOfSymbolicLink(atPath: record.source.path) == record.destination.path
            else {
                throw MediaError("The original link changed.")
            }
            guard unlink(record.source.path) == 0 else { throw ioError(record.source) }
            do { try ExclusiveMove.perform(record.destination, record.source, expecting: output) } catch {
                try? fm.createSymbolicLink(at: record.source, withDestinationURL: record.destination)
                throw error
            }
        default:
            guard try Stamp(record.source) == record.input else {
                throw MediaError("Original changed. Keeping both files.")
            }
            if let digest = record.sha256 {
                guard try Digest.sha256.compute(record.destination) == digest,
                    try Digest.sha256.compute(record.source) == digest
                else { throw MediaError("Contents changed. Keeping both files.") }
            }
            guard try Stamp(record.destination) == output else { throw MediaError("Destination changed.") }
            try fm.trashItem(at: record.destination, resultingItemURL: nil)
        }
        if let backup = record.backup, let saved = record.backupStamp {
            do {
                try ExclusiveMove.perform(backup, record.destination, expecting: saved)
            } catch {
                throw MediaError(
                    "Undo stopped while restoring the previous file. Check \(backup.path) and \(record.destination.path)."
                )
            }
        }
        record.undone = true
        try save(record)
    }
}
