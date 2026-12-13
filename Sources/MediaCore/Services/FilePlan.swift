import Darwin
import Foundation

public enum FileAction: String, CaseIterable, Codable, Sendable {
    case copy = "Copy"
    case move = "Move"
    case clone = "Clone"
    case hardlink = "Hardlink"
    case symlink = "Symlink"
    case duplicate = "Hardlink or copy"
    case keeplink = "Move and keep link"
}

struct Stamp: Codable, Equatable, Sendable {
    let device: Int32
    let inode: UInt64
    let size: Int64
    let modified: Int
    let nanos: Int
    let mode: UInt16

    init(_ url: URL) throws {
        var s = stat()
        guard lstat(url.path, &s) == 0 else { throw ioError(url) }
        device = s.st_dev
        inode = s.st_ino
        size = s.st_size
        modified = s.st_mtimespec.tv_sec
        nanos = s.st_mtimespec.tv_nsec
        mode = s.st_mode & S_IFMT
    }

    func sameObject(_ other: Self) -> Bool {
        device == other.device && inode == other.inode && mode == other.mode
    }
}

func ioError(_ file: URL) -> MediaError {
    let code = errno
    return MediaError("\(file.lastPathComponent) — \(String(cString: strerror(code)))")
}

func requireVacant(_ url: URL) throws {
    var info = stat()
    if lstat(url.path, &info) == 0 { throw MediaError("Already exists — \(url.lastPathComponent)") }
    if errno != ENOENT { throw ioError(url) }
}

public struct Proposal: Identifiable, Sendable {
    public var id: URL { source }
    public let source: URL
    public let destination: URL
    public let root: URL
    let sourceStamp: Stamp
    let rootStamp: Stamp
    let existingStamp: Stamp?
    public var requiresOverwrite: Bool { existingStamp != nil }
    public var existingSize: Int64? { existingStamp?.size }
    public var size: Int64 { sourceStamp.size }

    public init(source: URL, root: URL, relative: String, reviewExisting: Bool = false) throws {
        let components = relative.components(separatedBy: "/")
        guard components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\0") }) else {
            throw MediaError("Expected a relative file path inside the destination.")
        }
        self.source = source.standardizedFileURL
        self.root = root.standardizedFileURL.resolvingSymlinksInPath()
        destination = self.root.appendingPathComponent(relative, isDirectory: false)
        sourceStamp = try Stamp(self.source)
        rootStamp = try Stamp(self.root)
        guard sourceStamp.mode == S_IFREG, rootStamp.mode == S_IFDIR else {
            throw MediaError("Select a regular input file and an existing output folder.")
        }
        try prepareParent(destination, root: self.root, create: false)
        var status = stat()
        if reviewExisting && lstat(destination.path, &status) == 0 {
            let existing = try Stamp(destination)
            guard existing.mode == S_IFREG, !existing.sameObject(sourceStamp) else {
                throw MediaError("Cannot replace this destination. Check for a link or the original file.")
            }
            existingStamp = existing
        } else {
            existingStamp = nil
        }
        try validate(create: false)
    }

    public func validate(create: Bool = false) throws {
        guard try Stamp(source) == sourceStamp else {
            throw MediaError("Input changed since preview. Refresh the plan.")
        }
        guard try rootStamp.sameObject(Stamp(root)) else { throw MediaError("Destination volume or folder changed.") }
        try prepareParent(destination, root: root, create: create)
        if let existingStamp {
            guard try Stamp(destination) == existingStamp else { throw MediaError("Destination changed since review.") }
        } else {
            try requireVacant(destination)
        }
    }

    func afterBackup() throws -> Proposal {
        let relative = destination.pathComponents.dropFirst(root.pathComponents.count).joined(separator: "/")
        let fresh = try Proposal(source: source, root: root, relative: relative)
        guard fresh.sourceStamp == sourceStamp, fresh.rootStamp.sameObject(rootStamp) else {
            throw MediaError("Source or volume changed during replacement.")
        }
        return fresh
    }

    public static func conflicts(_ plans: [Self]) -> Set<URL> {
        // Treat case and Unicode normalization aliases as collisions even on case-sensitive volumes.
        var targets = [String: [URL]]()
        for plan in plans {
            targets[plan.destination.path.precomposedStringWithCanonicalMapping.lowercased(), default: []].append(
                plan.source)
        }
        var blocked = Set<URL>()
        for (path, files) in targets {
            if files.count > 1 { blocked.formUnion(files) }
            var parent = (path as NSString).deletingLastPathComponent
            while parent.count > 1 {
                if let other = targets[parent] {
                    blocked.formUnion(other)
                    blocked.formUnion(files)
                }
                parent = (parent as NSString).deletingLastPathComponent
            }
        }
        return blocked
    }
}

func prepareParent(_ file: URL, root: URL, create: Bool) throws {
    let base = root.pathComponents
    let path = file.deletingLastPathComponent().pathComponents
    guard path.starts(with: base) else { throw MediaError("Outside the chosen folder.") }
    var current = root
    for component in path.dropFirst(base.count) {
        current.appendPathComponent(component, isDirectory: true)
        var status = stat()
        if lstat(current.path, &status) != 0 {
            guard errno == ENOENT else { throw ioError(current) }
            if !create { return }
            guard mkdir(current.path, 0o755) == 0 || errno == EEXIST else { throw ioError(current) }
        }
        guard try Stamp(current).mode == S_IFDIR else { throw MediaError("A parent is a file or symbolic link.") }
    }
}
