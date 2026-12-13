import Foundation

/// A session observes one input tree. The caller controls the polling interval.
/// Stamps are sampled twice and checked again after matching, before writing.
public struct WatchFolder: Sendable {
    public let source: URL
    public let output: URL
    private let sourceFolder: Stamp
    private let outputFolder: Stamp
    private var previous = [URL: Stamp]()
    private var reported = [URL: Stamp]()

    public init(source: URL, output: URL) throws {
        self.source = source.standardizedFileURL.resolvingSymlinksInPath()
        self.output = output.standardizedFileURL.resolvingSymlinksInPath()
        sourceFolder = try Stamp(self.source)
        outputFolder = try Stamp(self.output)
        let a = self.source.pathComponents.map { $0.lowercased() }
        let b = self.output.pathComponents.map { $0.lowercased() }
        guard sourceFolder.mode == S_IFDIR, outputFolder.mode == S_IFDIR,
            !sourceFolder.sameObject(outputFolder), !a.starts(with: b), !b.starts(with: a)
        else {
            throw MediaError("Choose separate, non-overlapping input and output folders.")
        }
    }

    public mutating func poll(recursive: Bool = true) throws -> [URL] {
        try checkFolders()
        let files = try Discovery.scan([source], recursive: recursive)
        var now = [URL: Stamp]()
        var ready = [URL]()
        for file in files {
            let ext = file.pathExtension.lowercased()
            guard Discovery.video.contains(ext) || Discovery.audio.contains(ext) || Discovery.subtitles.contains(ext)
            else { continue }
            let stamp = try Stamp(file)
            guard stamp.mode == S_IFREG, stamp.size > 0 else { continue }
            now[file] = stamp
            if stamp == previous[file], stamp != reported[file] {
                ready.append(file)
                reported[file] = stamp
            }
        }
        previous = now
        reported = reported.filter { now[$0.key] == $0.value }
        return ready
    }

    private func checkFolders() throws {
        guard try sourceFolder.sameObject(Stamp(source)), try outputFolder.sameObject(Stamp(output)) else {
            throw MediaError("A watched folder has changed. Check your volumes and restart the watcher.")
        }
    }

    public func validate(_ plan: Proposal) throws {
        try checkFolders()
        guard reported[plan.source] == plan.sourceStamp, plan.rootStamp.sameObject(outputFolder) else {
            throw MediaError("The file changed during matching or the output folder changed.")
        }
        try plan.validate()
    }
}
