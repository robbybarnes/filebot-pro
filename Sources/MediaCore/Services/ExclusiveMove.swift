import Darwin
import Foundation

enum ExclusiveMove {
    static func perform(_ source: URL, _ destination: URL, expecting input: Stamp) throws {
        guard try Stamp(source) == input else { throw MediaError("Source changed before move.") }
        try requireVacant(destination)
        if renamex_np(source.path, destination.path, UInt32(RENAME_EXCL)) != 0 {
            let code = errno
            if code == EXDEV { throw MediaError("Move requires one volume. Use Copy across volumes.") }
            guard code == ENOTSUP || code == EINVAL else { throw ioError(destination) }
            let parent = destination.deletingLastPathComponent()
            guard try Stamp(parent).device == input.device,
                try parent.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal == false
            else { throw MediaError("This volume does not support an exclusive move. Use Copy.") }
            try reservedRename(source, destination, expecting: input)
        }
        // An SMB server can update mtime on rename. Check file identity, size and that
        // the old name disappeared, and let the journal capture the actual new mtime.
        let result = try Stamp(destination)
        guard input.sameObject(result), input.size == result.size else {
            throw MediaError("Move could not be verified. Inspect both paths in History.")
        }
        try requireVacant(source)
    }

    /// A network share may lack RENAME_EXCL and hardlinks. Claim the destination
    /// exclusively, keep the handle open, and rename over only our own empty reservation.
    /// This keeps large media on the server. A reservation is not an atomic rename-if-absent.
    static func reservedRename(_ source: URL, _ destination: URL, expecting input: Stamp) throws {
        let descriptor = open(destination.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw ioError(destination) }
        defer { close(descriptor) }
        var reservation = stat()
        guard fstat(descriptor, &reservation) == 0 else { throw ioError(destination) }
        func stillReserved() -> Bool {
            guard let current = try? Stamp(destination) else { return false }
            return current.device == reservation.st_dev && current.inode == reservation.st_ino
                && current.mode == S_IFREG && current.size == 0
        }
        var moved = false
        defer {
            if !moved && stillReserved() { _ = unlink(destination.path) }
        }
        guard try Stamp(source) == input, stillReserved() else {
            throw MediaError("The file or reserved destination changed. Check both paths.")
        }
        guard rename(source.path, destination.path) == 0 else { throw ioError(destination) }
        moved = true
    }
}
