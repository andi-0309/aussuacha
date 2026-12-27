import Darwin
import Foundation
import SQLite3

// A gallery with an explicitly writable Unix group should remain usable
// by that group. Only adjust newly created files in the same group. Existing
// sidecars retain their original permissions and inherited ACLs still apply.
enum ProjectAccess {
    static func inheritGroup(_ fd: Int32, in parent: URL) {
        var folder = stat(), item = stat()
        guard lstat(parent.path, &folder) == 0, folder.st_mode & S_IFMT == S_IFDIR,
              folder.st_mode & 0o070 == 0o070, fstat(fd, &item) == 0,
              item.st_gid == folder.st_gid, item.st_uid == geteuid() else { return }
        let group: mode_t = item.st_mode & S_IFMT == S_IFDIR ? 0o070 : 0o060
        _ = fchmod(fd, (item.st_mode & 0o777) | group)
    }
}

/// A disposable, project-relative index. The file list and the XMP sidecars
/// always come from the selected directory, never from paths supplied by SQLite.
struct GalleryRow: Codable {
    let stamp: String
    let info: CameraInfo
    let analysis: Analysis?
    let sidecar: String
    let revision: String?
    let state: XMPState

    init(_ shot: Shot) {
        stamp = shot.source.stamp
        info = shot.info
        analysis = shot.analysis
        sidecar = shot.source.sidecar.lastPathComponent
        revision = shot.issue == nil ? shot.sidecarRevision : nil
        state = shot.xmp
    }

    /// The folder may come from another computer. Reject malformed values
    /// before they reach the zoom controls, rating keys or prediction model.
    static func decode(_ data: Data, with decoder: PropertyListDecoder) -> GalleryRow? {
        guard let row = try? decoder.decode(GalleryRow.self, from: data), row.valid else { return nil }
        return row
    }

    /// Keep a private decoder per partition and join in listing order.
    /// Small batches, including the first visible strip, stay on one worker.
    static func decodeBatch(_ payloads: [Data?], cancelled: () -> Bool) -> [GalleryRow?] {
        final class Part { var values: [GalleryRow?] = [] }
        let count = payloads.count < 64 ? 1 : 4
        let parts = (0..<count).map { _ in Part() }
        DispatchQueue.concurrentPerform(iterations: count) { i in
            let decoder = PropertyListDecoder()
            let range = (i * payloads.count / count)..<((i + 1) * payloads.count / count)
            var rows = [GalleryRow?]()
            for payload in payloads[range] {
                guard !cancelled() else { return }
                rows.append(payload.flatMap { decode($0, with: decoder) })
            }
            parts[i].values = rows
        }
        return parts.flatMap(\.values)
    }

    private var valid: Bool {
        guard (0...1_000_000).contains(info.width), (0...1_000_000).contains(info.height),
              (-1...5).contains(state.rating ?? 0),
              revision != "missing" || state == XMPState(),
              [info.date, state.date].compactMap({ $0 }).allSatisfy({
                  abs($0.timeIntervalSinceReferenceDate) < 300_000_000_000
              }) else { return false }
        guard let a = analysis else { return true }
        func validRect(_ r: CGRect) -> Bool {
            !r.isEmpty && [r.minX, r.minY, r.maxX, r.maxY].allSatisfy { (-0.01...1.01).contains($0) }
        }
        return (0...1).contains(a.score) && (10...512).contains(a.features.count)
            && (a.features + a.descriptor).allSatisfy { abs($0) < 1_000 }
            && a.regions.allSatisfy { region in
                validRect(region.rect) && (region.meteringRect.map(validRect) ?? true)
                    && [region.sharpness, region.eyeValue, region.smile, region.eyeSharpness]
                        .compactMap { $0 }.allSatisfy { abs($0) < 100 }
            }
    }
}

/// A short-lived SQLite connection for one read or one batch. Use normal
/// rollback journals, so a shared project doesn't require a WAL shared-memory file.
final class GalleryDatabase {
    private enum Failure: Error { case unavailable }
    private var db: OpaquePointer?
    private static let identifier: Int32 = 0x41555347 // AUSG
    private static let format: Int32 = 1

    static func location(_ root: URL) -> URL {
        root.appending(path: "aussuacha", directoryHint: .isDirectory).appending(path: "gallery.sqlite")
    }

    // Version 1.10.0 used a dot directory. Only rename a dedicated project
    // directory. Never expose unrelated hidden files or replace a destination.
    static func migrateLegacyIndex(in root: URL) {
        let target = location(root).deletingLastPathComponent()
        let legacy = root.appending(path: ".aussuacha", directoryHint: .isDirectory)
        var info = stat()
        guard lstat(target.path, &info) == -1, errno == ENOENT,
              lstat(legacy.path, &info) == 0, info.st_mode & S_IFMT == S_IFDIR,
              legacy.resolvingSymlinksInPath().path == legacy.path else { return }
        let file = legacy.appending(path: "gallery.sqlite")
        guard let db = try? GalleryDatabase(file, create: false) else { return }
        do {
            // Hold the old database lock across the exclusive directory rename.
            // If another Mac has already migrated, open the visible index as usual.
            try db.execute("BEGIN EXCLUSIVE")
            defer { try? db.execute("ROLLBACK") }
            let items = try FileManager.default.contentsOfDirectory(atPath: legacy.path)
            var current = stat()
            guard items.filter({ $0 != ".DS_Store" }) == ["gallery.sqlite"],
                  lstat(legacy.path, &current) == 0,
                  info.st_dev == current.st_dev, info.st_ino == current.st_ino else { return }
            _ = renamex_np(legacy.path, target.path, UInt32(RENAME_EXCL))
        } catch {
            // An unavailable index is rebuilt from the photos and sidecars.
            return
        }
    }

    private func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw Failure.unavailable }
    }

    private func statement(_ sql: String) throws -> OpaquePointer {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw Failure.unavailable }
        return stmt
    }

    private func integer(_ sql: String) throws -> Int32 {
        let stmt = try statement(sql)
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { throw Failure.unavailable }
        return sqlite3_column_int(stmt, 0)
    }

    // Never initialise, truncate or migrate an unrelated database. Never
    // follow a link at the cache directory, DB, or journal.
    init(_ file: URL, create: Bool) throws {
        let directory = file.deletingLastPathComponent()
        var parent = stat()
        if create, lstat(directory.path, &parent) != 0, errno == ENOENT {
            let root = directory.deletingLastPathComponent()
            guard root.resolvingSymlinksInPath().path == root.path else { throw Failure.unavailable }
            if mkdir(directory.path, 0o700) == 0 {
                let fd = open(directory.path, O_RDONLY | O_CLOEXEC | O_DIRECTORY | O_NOFOLLOW)
                if fd >= 0 {
                    ProjectAccess.inheritGroup(fd, in: root)
                    close(fd)
                }
            } else if errno != EEXIST { throw Failure.unavailable }
        }
        guard lstat(directory.path, &parent) == 0, parent.st_mode & S_IFMT == S_IFDIR,
              directory.resolvingSymlinksInPath().path == directory.path else { throw Failure.unavailable }
        var fresh = false
        var info = stat()
        if create, lstat(file.path, &info) != 0, errno == ENOENT {
            let fd = open(file.path, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
            if fd >= 0 {
                fresh = true
                ProjectAccess.inheritGroup(fd, in: directory)
                close(fd)
            }
        }
        guard lstat(file.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              info.st_nlink == 1, fresh || info.st_size > 0 else { throw Failure.unavailable }
        for suffix in ["-journal", "-wal", "-shm"] {
            if lstat(file.path + suffix, &info) == 0,
               info.st_mode & S_IFMT != S_IFREG || info.st_nlink != 1 { throw Failure.unavailable }
        }
        let flags = (create ? SQLITE_OPEN_READWRITE : SQLITE_OPEN_READONLY) | SQLITE_OPEN_NOFOLLOW
        // Foundation shortens /private/var to /var. Resolve the vetted
        // directory first so SQLite can still refuse a linked database.
        guard let resolved = realpath(directory.path, nil) else { throw Failure.unavailable }
        defer { free(resolved) }
        let path = String(cString: resolved) + "/" + file.lastPathComponent
        guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK else { throw Failure.unavailable }
        sqlite3_busy_timeout(db, 600)
        sqlite3_limit(db, SQLITE_LIMIT_LENGTH, 2 * 1024 * 1024)
        try execute("PRAGMA trusted_schema = OFF")
        if fresh {
            try execute("""
                BEGIN IMMEDIATE;
                PRAGMA application_id = \(Self.identifier);
                PRAGMA user_version = \(Self.format);
                CREATE TABLE photos(path TEXT PRIMARY KEY, payload BLOB NOT NULL);
                COMMIT;
                """)
        }
        guard try integer("PRAGMA application_id") == Self.identifier,
              try integer("PRAGMA user_version") == Self.format,
              try integer("SELECT count(*) FROM sqlite_schema WHERE type IN ('trigger','view')") == 0
        else { throw Failure.unavailable }
    }

    deinit { sqlite3_close(db) }

    // Release the database read lock before decoding or doing any file I/O.
    func payloads(cancelled: () -> Bool) throws -> [String: Data] {
        let stmt = try statement("SELECT path, payload FROM photos")
        defer { sqlite3_finalize(stmt) }
        var result = [String: Data]()
        while true {
            guard !cancelled() else { throw CancellationError() }
            let code = sqlite3_step(stmt)
            if code == SQLITE_DONE { return result }
            guard code == SQLITE_ROW else { throw Failure.unavailable }
            guard let name = sqlite3_column_text(stmt, 0), let bytes = sqlite3_column_blob(stmt, 1) else { continue }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 1)))
            result[String(cString: name)] = data
        }
    }

    func write(_ rows: [String: (Source, GalleryRow)], removing: Set<String>) throws {
        let put = try statement("INSERT OR REPLACE INTO photos(path, payload) VALUES(?, ?)")
        defer { sqlite3_finalize(put) }
        let remove = try statement("DELETE FROM photos WHERE path = ?")
        defer { sqlite3_finalize(remove) }
        let encoder = PropertyListEncoder()
        let changes = try rows.mapValues { try encoder.encode($0.1) }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        func apply(_ stmt: OpaquePointer, _ path: String, _ payload: Data?) throws {
            sqlite3_reset(stmt)
            guard sqlite3_bind_text(stmt, 1, path, -1, copy) == SQLITE_OK else { throw Failure.unavailable }
            if let payload {
                let rc = payload.withUnsafeBytes { sqlite3_bind_blob(stmt, 2, $0.baseAddress, Int32($0.count), copy) }
                guard rc == SQLITE_OK else { throw Failure.unavailable }
            }
            guard sqlite3_step(stmt) == SQLITE_DONE else { throw Failure.unavailable }
        }
        try execute("BEGIN IMMEDIATE")
        do {
            for path in removing { try apply(remove, path, nil) }
            // An analysis can finish after a second reviewer rated the photo.
            // Recheck the version inside the transaction before replacing a row.
            // Only use URLs from the directory scan for filesystem access.
            for (path, data) in changes {
                guard let (source, row) = rows[path] else { continue }
                if let revision = row.revision, XMPState.revision(source.sidecar) != revision { continue }
                try apply(put, path, data)
            }
            try execute("COMMIT")
        } catch {
            try? execute("ROLLBACK")
            throw error
        }
    }
}
