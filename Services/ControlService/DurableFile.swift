import Foundation
import Darwin

// Replacing a record so that a crash or power loss cannot take it back (B-49), in the shape signalbox-worker
// uses for its own records (its B-38). Control keeps its own copy: the two apps share no storage code.
//
// `Data.write(options: .atomic)` renames a temporary file into place but never syncs it, and leaves its mode to the
// umask. After a power loss such a record can come back torn, empty, as the old one or not at all. Even `fsync` is
// not enough on macOS: it hands the bytes to the drive, which may still hold them in its own cache, and the rename
// lives in the folder, which nothing flushed. `fcntl(F_FULLFSYNC)` asks the drive to write its cache out, and the
// folder is flushed after the rename.

/// Replaces one file in a folder whole, privately (mode 0600). When a replacement succeeds the new bytes and the new
/// name survive a power loss; until the rename, the old file is untouched.
struct DurableFile: Sendable {
    /// The calls whose order makes a replacement durable. Production uses the system's own; tests record them.
    struct Calls: Sendable {
        /// `fcntl(descriptor, F_FULLFSYNC)`: writes the data out of the drive's own cache.
        var fullSync: @Sendable (_ descriptor: Int32) -> Int32
        /// `fsync(descriptor)`, for a file system that refuses `F_FULLFSYNC`.
        var sync: @Sendable (_ descriptor: Int32) -> Int32
        /// `renameat` within one folder.
        var rename: @Sendable (_ folder: Int32, _ from: String, _ to: String) -> Int32
    }
    /// A replacement that did not complete. `replace(_:with:)` throws it; the file then holds its previous bytes,
    /// unless the folder flush alone failed, when it holds the new ones but they may not survive a power loss.
    enum Failure: Error, Equatable { case notReplaced }

    static let system = DurableFile(calls: .init(fullSync: { fcntl($0, F_FULLFSYNC) }, sync: { fsync($0) },
                                                 rename: { renameat($0, $1, $0, $2) }))
    let calls: Calls

    /// Flushes an open file or folder through to the drive: `F_FULLFSYNC`, or `fsync` when that fails.
    func flush(_ descriptor: Int32) -> Bool {
        calls.fullSync(descriptor) == 0 || calls.sync(descriptor) == 0
    }

    /// Flushes the folder holding `file`, so that a name just created or renamed there survives a power loss.
    func flushFolder(of file: URL) -> Bool {
        let folder = Darwin.open(file.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard folder >= 0 else { return false }
        defer { close(folder) }
        return flush(folder)
    }

    /// Writes `bytes` to a new private (0600) file named `temporary` in `folder`, flushes it, renames it over
    /// `name` and flushes `folder`. False when any step fails. A failure before the rename removes the temporary
    /// file and leaves `name` as it was. A failure flushing the folder comes after the rename: `name` then holds
    /// the new bytes, but they may not survive a power loss, so the caller must not act on them.
    func replace(in folder: Int32, _ name: String, temporary: String, with bytes: Data) -> Bool {
        let descriptor = openat(folder, temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return false }
        let flushed = Self.write(descriptor, bytes) && fchmod(descriptor, 0o600) == 0 && flush(descriptor)
        close(descriptor)
        guard flushed, calls.rename(folder, temporary, name) == 0 else { unlinkat(folder, temporary, 0); return false }
        return flush(folder)
    }

    /// `replace(in:_:temporary:with:)` for the file at `file`, through a hidden temporary file beside it. The folder
    /// must already exist. A file already there with a wider mode ends up 0600.
    func replace(_ file: URL, with bytes: Data) throws {
        let folder = Darwin.open(file.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard folder >= 0 else { throw Failure.notReplaced }
        defer { close(folder) }
        let name = file.lastPathComponent
        guard replace(in: folder, name, temporary: ".\(name).\(UUID().uuidString).tmp", with: bytes) else { throw Failure.notReplaced }
    }

    private static func write(_ descriptor: Int32, _ bytes: Data) -> Bool {
        var offset = 0
        while offset < bytes.count {
            let count = bytes.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress! + offset, bytes.count - offset) }
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { return false }
            offset += count
        }
        return true
    }
}
