import CryptoKit
import Foundation
import zlib

public enum Digest: String, CaseIterable, Codable, Sendable {
    case sha256, sha512, sha384, sha3, sha1, md5, sfv

    public func compute(_ file: URL) throws -> String {
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        switch self {
        case .sha256: return try hash(input, SHA256())
        case .sha384: return try hash(input, SHA384())
        case .sha3:
            #if compiler(>=6.2)
                if #available(macOS 26, *) { return try hash(input, SHA3_384()) }
            #endif
            throw MediaError("SHA3-384 requires macOS 26 and an Xcode 26 build.")
        case .sha512: return try hash(input, SHA512())
        case .sha1: return try hash(input, Insecure.SHA1())
        case .md5: return try hash(input, Insecure.MD5())
        case .sfv:
            var crc: uLong = 0
            while let data = try input.read(upToCount: 1 << 20), !data.isEmpty {
                try Task.checkCancellation()
                crc = data.withUnsafeBytes { crc32(crc, $0.bindMemory(to: UInt8.self).baseAddress, uInt(data.count)) }
            }
            return String(format: "%08X", UInt32(crc))
        }
    }

    private func hash<H: HashFunction>(_ input: FileHandle, _ algorithm: H) throws -> String {
        var state = algorithm
        while let bytes = try input.read(upToCount: 1 << 20), !bytes.isEmpty {
            try Task.checkCancellation()
            state.update(data: bytes)
        }
        return state.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public func line(_ url: URL) throws -> String {
        let name = url.lastPathComponent
        guard !name.contains(where: \.isNewline) else { throw MediaError("Filename contains a newline.") }
        let value = try compute(url)
        return self == .sfv ? "\(name) \(value)" : "\(value)  \(name)"
    }

    public func verify(_ manifest: URL) throws -> [String] {
        let base = manifest.deletingLastPathComponent().resolvingSymlinksInPath()
        let lines = try String(contentsOf: manifest, encoding: .utf8).split(whereSeparator: \.isNewline)
        var results = [String]()
        for row in lines where !row.hasPrefix(";") && !row.hasPrefix("#") {
            let regex = self == .sfv ? #"^(.+)\s+([a-f0-9]{8})$"# : #"^([a-f0-9]+) [ *](.+)$"#
            guard let groups = String(row).captures(regex) else { throw MediaError("Invalid checksum entry.") }
            let name = groups[self == .sfv ? 1 : 2]
            let expected = groups[self == .sfv ? 2 : 1]
            let item = base.appendingPathComponent(name).standardizedFileURL.resolvingSymlinksInPath()
            guard item.path.hasPrefix(base.path + "/"), !name.hasPrefix("/"),
                try item.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
            else {
                throw MediaError("Expected a file within the checksum folder.")
            }
            let ok = try compute(item).caseInsensitiveCompare(expected) == .orderedSame
            results.append((ok ? "OK  " : "MISMATCH  ") + name)
        }
        guard !results.isEmpty else { throw MediaError("No checksums found.") }
        return results
    }
}
