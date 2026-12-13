import AVFoundation
import Foundation

public enum MediaTools {
    public static func details(_ file: URL) async throws -> String {
        let asset = AVURLAsset(url: file)
        let values = try file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        var text = [
            file.path, ByteCountFormatter.string(fromByteCount: Int64(values.fileSize ?? 0), countStyle: .file),
        ]
        if let date = values.contentModificationDate { text.append(date.formatted()) }
        if let time = try? await asset.load(.duration), time.seconds.isFinite {
            text.append(String(format: "%.2f seconds", time.seconds))
        }
        for track in (try? await asset.load(.tracks)) ?? [] {
            var row = track.mediaType.rawValue
            if track.mediaType == .video, let size = try? await track.load(.naturalSize) {
                row += "   \(Int(size.width)) × \(Int(size.height))"
            }
            if let language = try? await track.load(.languageCode) { row += "   " + language }
            text.append(row)
        }
        // Finder launches do not inherit the shell PATH. ffprobe extends Apple's container support.
        if let probe = ["/opt/homebrew/bin/ffprobe", "/usr/local/bin/ffprobe"].first(
            where: FileManager.default.isExecutableFile)
        {
            if let output = try? run(
                probe,
                [
                    "-v", "error", "-protocol_whitelist", "file", "-show_entries",
                    "stream=codec_name,width,height,channels:stream_tags=language:format=duration", file.path,
                ])
            {
                text.append(output)
            }
        }
        return text.joined(separator: "\n")
    }

    public static func extract(_ source: URL, into root: URL) throws -> URL {
        // Use macOS libarchive's regular path checks and a new directory per archive.
        guard Discovery.archives.contains(source.pathExtension.lowercased()) else {
            throw MediaError("Select an archive.")
        }
        let names = try run("/usr/bin/tar", ["-tf", source.path]).split(whereSeparator: \.isNewline)
        let types = try run("/usr/bin/tar", ["-tvf", source.path]).split(whereSeparator: \.isNewline)
        guard !names.isEmpty, names.count == types.count, types.allSatisfy({ $0.first == "-" || $0.first == "d" }),
            names.allSatisfy({ !$0.hasPrefix("/") && !$0.split(separator: "/").contains("..") })
        else {
            throw MediaError("Expected only files and folders inside the archive.")
        }
        let folder = root.appendingPathComponent(
            source.deletingPathExtension().lastPathComponent + " extracted", isDirectory: true)
        try requireVacant(folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        _ = try run(
            "/usr/bin/tar", ["-xkf", source.path, "--no-same-owner", "--no-same-permissions", "-C", folder.path])
        return folder
    }

    static func run(_ path: String, _ args: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let output = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw MediaError("Tool failed. Check the file and any partial output.")
        }
        return String(decoding: output, as: UTF8.self)
    }

    public static func duplicates(_ files: [URL]) throws -> [[URL]] {
        let groups = try Dictionary(grouping: files) { try Stamp($0).size }
        var result = [[URL]]()
        for sameSize in groups.values where sameSize.count > 1 {
            let identical = try Dictionary(grouping: sameSize) { try Digest.sha256.compute($0) }
            result += identical.values.filter { $0.count > 1 }
        }
        return result
    }
}
