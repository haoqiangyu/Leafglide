import Foundation
import SQLite3
import ReaderCore

/// Only explicit edits write to disk. Each row is version checked so an old
/// popover in a second window cannot overwrite edits made in the first.
package final class MarkStore {
    package enum Failure: Error { case storage, conflict }
    private let queue = DispatchQueue(label: "Leafglide.Marks")
    private let file: URL
    private var db: OpaquePointer?
    package init(file: URL) { self.file = file }
    deinit { sqlite3_close(db) }

    private func open() throws {
        if db != nil { return }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var conn: OpaquePointer?
        guard sqlite3_open(file.path, &conn) == SQLITE_OK else { sqlite3_close(conn); throw Failure.storage }
        let schema = """
        CREATE TABLE IF NOT EXISTS marks (
            id TEXT PRIMARY KEY, path TEXT NOT NULL, identity TEXT, version REAL NOT NULL,
            searchable TEXT NOT NULL, payload BLOB NOT NULL);
        CREATE INDEX IF NOT EXISTS by_path_version ON marks(path,version DESC);
        CREATE INDEX IF NOT EXISTS by_version ON marks(version DESC);
        CREATE INDEX IF NOT EXISTS by_identity ON marks(identity);
        CREATE TABLE IF NOT EXISTS mark_locations (
            id TEXT PRIMARY KEY, version REAL NOT NULL, revision TEXT NOT NULL,
            page INTEGER NOT NULL, position INTEGER NOT NULL, length INTEGER NOT NULL);
        CREATE TRIGGER IF NOT EXISTS clear_location AFTER DELETE ON marks BEGIN
            DELETE FROM mark_locations WHERE id=old.id;
        END;
        """
        sqlite3_busy_timeout(conn, 500)
        guard sqlite3_exec(conn, schema, nil, nil, nil) == SQLITE_OK else {
            sqlite3_close(conn)
            throw Failure.storage
        }
        db = conn
    }

    private func statement(_ sql: String, _ args: [String] = [], run: (OpaquePointer) throws -> Void) throws {
        try open()
        var s: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &s, nil) == SQLITE_OK, let s else { throw Failure.storage }
        defer { sqlite3_finalize(s) }
        for (i, arg) in args.enumerated() {
            guard sqlite3_bind_text(s, Int32(i + 1), arg, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK
            else { throw Failure.storage }
        }
        try run(s)
    }

    private static func key(_ string: String) -> String {
        string.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }

    /// Finder can rename a closed file while reading history is disabled.
    /// Require *both* a matching file ID and revision, and never merge copies
    /// or replace a path which already has its own marks.
    package func reconnect(_ doc: Snapshot) throws -> Bool {
        let url = doc.source.url
        let previous: String? = try queue.sync {
            guard db != nil || FileManager.default.fileExists(atPath: file.path),
                  let id = Stamp(url)?.markFileID else { return nil }
            var candidate: String?
            try statement("SELECT path,payload FROM marks WHERE identity=? AND path<>?", [id, url.path]) { s in
                while sqlite3_step(s) == SQLITE_ROW {
                    guard let name = sqlite3_column_text(s, 0), let bytes = sqlite3_column_blob(s, 1) else { break }
                    let path = String(cString: name)
                    let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(s, 1)))
                    let old = try JSONDecoder().decode(ReadingMark.self, from: data)
                    guard old.point.anchor?.matchesRevision(of: doc.source) == true else { continue }
                    if let known = candidate, known != path { candidate = nil; break }
                    candidate = path
                }
            }
            return candidate
        }
        guard let previous, !FileManager.default.fileExists(atPath: previous) else { return false }
        let old = URL(fileURLWithPath: previous)
        guard let id = Stamp(url)?.markFileID else { return false }
        return try queue.sync {
            try statement("""
                UPDATE marks SET path=?,searchable=? || substr(searchable,length(?)+1)
                WHERE path=? AND identity=? AND NOT EXISTS (SELECT 1 FROM marks WHERE path=?)
                """, [url.path, Self.key(url.path), Self.key(old.path), old.path, id, url.path]) { s in
                guard sqlite3_step(s) == SQLITE_DONE else { throw Failure.storage }
            }
            return sqlite3_changes(db) > 0
        }
    }

    package func list(path: String? = nil, query: String = "", limit: Int? = nil,
                      cancelled: @escaping () -> Bool = { false }) throws -> [ReadingMark] {
        let payloads: [(Data, String)] = try queue.sync {
            if cancelled() || db == nil && !FileManager.default.fileExists(atPath: file.path) { return [] }
            var args = [String](), conditions = [String]()
            if let path { args.append(path); conditions.append("path=?") }
            for token in query.split(whereSeparator: \.isWhitespace).prefix(16) {
                conditions.append("instr(searchable,?)>0")
                args.append(Self.key(String(token)))
            }
            let filter = conditions.isEmpty ? "" : " WHERE " + conditions.joined(separator: " AND ")
            let sql = "SELECT payload, path FROM marks" + filter + " ORDER BY version DESC" +
                (limit.map { " LIMIT \(max(0, $0))" } ?? "")
            var rows = [(Data, String)]()
            try statement(sql, args) { s in
                // A search returning no matches may never yield a row.
                // Release the writer promptly when the user keeps typing.
                var check = cancelled
                try withUnsafeMutablePointer(to: &check) { pointer in
                    sqlite3_progress_handler(db, 1000, { raw in
                        guard let raw else { return 0 }
                        return raw.assumingMemoryBound(to: (() -> Bool).self).pointee() ? 1 : 0
                    }, pointer)
                    defer { sqlite3_progress_handler(db, 0, nil, nil) }
                    while !cancelled() {
                        let result = sqlite3_step(s)
                        if result == SQLITE_DONE || result == SQLITE_INTERRUPT && cancelled() { break }
                        guard result == SQLITE_ROW, let bytes = sqlite3_column_blob(s, 0),
                              let name = sqlite3_column_text(s, 1) else { throw Failure.storage }
                        rows.append((Data(bytes: bytes, count: Int(sqlite3_column_bytes(s, 0))), String(cString: name)))
                    }
                }
            }
            return rows
        }
        // JSON decoding for a background reload must not hold the writer lock.
        let decoder = JSONDecoder()
        var rows = [ReadingMark]()
        rows.reserveCapacity(payloads.count)
        for (data, path) in payloads {
            if cancelled() { return [] }
            var row = try decoder.decode(ReadingMark.self, from: data)
            row.path = path
            rows.append(row)
        }
        return rows
    }

    // A derived result belongs to one file revision and one version of
    // the mark. Keep it separate from user edits, drafts and undo history.
    package func streamLocations(path: String, revision: String) throws -> [UUID: StreamLocation] {
        try queue.sync {
            var locations = [UUID: StreamLocation]()
            try statement("""
                SELECT m.id,l.page,l.position,l.length FROM marks m JOIN mark_locations l
                ON m.id=l.id AND m.version=l.version WHERE m.path=? AND l.revision=?
                """, [path, revision]) { s in
                while sqlite3_step(s) == SQLITE_ROW {
                    guard let id = UUID(uuidString: String(cString: sqlite3_column_text(s, 0))) else { continue }
                    let page = Int(sqlite3_column_int64(s, 1))
                    let pos = Int(sqlite3_column_int64(s, 2))
                    let length = Int(sqlite3_column_int64(s, 3))
                    if page == -1 { locations[id] = StreamLocation() }
                    else if page >= 0, pos >= 0, (1...4096).contains(length), pos <= Int.max - length {
                        locations[id] = StreamLocation(page: page, resolution: .found(NSRange(location: pos, length: length)))
                    }
                }
            }
            return locations
        }
    }

    package func cacheLocations(_ rows: [(ReadingMark, StreamLocation)], revision: String,
                                cancelled: () -> Bool = { false }) throws {
        for start in stride(from: 0, to: rows.count, by: 64) {
            if cancelled() { return }
            try queue.sync {
                try open()
                guard sqlite3_exec(db, "BEGIN", nil, nil, nil) == SQLITE_OK else { throw Failure.storage }
                do {
                    try statement("""
                        INSERT OR REPLACE INTO mark_locations(id,version,revision,page,position,length)
                        SELECT id,version,?1,?2,?3,?4 FROM marks WHERE id=?5 AND version=?6
                        """, [revision]) { s in
                        for (mark, hit) in rows[start..<min(start + 64, rows.count)] {
                            let r = hit.resolution.range
                            sqlite3_reset(s)
                            sqlite3_bind_int64(s, 2, Int64(hit.page ?? -1))
                            sqlite3_bind_int64(s, 3, Int64(r?.location ?? 0))
                            sqlite3_bind_int64(s, 4, Int64(r?.length ?? 0))
                            sqlite3_bind_text(s, 5, mark.id.uuidString, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                            sqlite3_bind_double(s, 6, mark.updated.timeIntervalSinceReferenceDate)
                            guard sqlite3_step(s) == SQLITE_DONE else { throw Failure.storage }
                        }
                    }
                    guard sqlite3_exec(db, "COMMIT", nil, nil, nil) == SQLITE_OK else { throw Failure.storage }
                } catch {
                    sqlite3_exec(db, "ROLLBACK", nil, nil, nil)
                    throw error
                }
            }
        }
    }

    package func replace(_ old: ReadingMark?, with mark: ReadingMark?) throws {
        try queue.sync {
            guard let id = mark?.id ?? old?.id, old == nil || mark == nil || old?.id == id else { throw Failure.conflict }
            if let mark {
                let data = try JSONEncoder().encode(mark)
                let identity = Stamp(URL(fileURLWithPath: mark.path))?.markFileID ?? ""
                let index = Self.key([mark.path, mark.title, mark.point.quote, mark.original, mark.preview ?? "", mark.note ?? ""].joined(separator: "\n"))
                let sql = old == nil
                    ? "INSERT OR IGNORE INTO marks(path,identity,searchable,id,version,payload) VALUES(?,?,?,?,?,?)"
                    : "UPDATE marks SET path=?1,identity=?2,searchable=?3,version=?5,payload=?6 WHERE id=?4 AND version=?7 AND path=?8"
                try statement(sql, [mark.path, identity, index, id.uuidString]) { s in
                    sqlite3_bind_double(s, 5, mark.updated.timeIntervalSinceReferenceDate)
                    try data.withUnsafeBytes { bytes in
                        guard sqlite3_bind_blob(s, 6, bytes.baseAddress, Int32(bytes.count), unsafeBitCast(-1, to: sqlite3_destructor_type.self)) == SQLITE_OK
                        else { throw Failure.storage }
                    }
                    if let old {
                        sqlite3_bind_double(s, 7, old.updated.timeIntervalSinceReferenceDate)
                        sqlite3_bind_text(s, 8, old.path, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                    }
                    guard sqlite3_step(s) == SQLITE_DONE else { throw Failure.storage }
                }
            } else if let old {
                try statement("DELETE FROM marks WHERE id=? AND path=? AND version=?", [id.uuidString, old.path]) { s in
                    sqlite3_bind_double(s, 3, old.updated.timeIntervalSinceReferenceDate)
                    guard sqlite3_step(s) == SQLITE_DONE else { throw Failure.storage }
                }
            }
            guard sqlite3_changes(db) == 1 else { throw Failure.conflict }
        }
    }

    /// Only rebind after the document recovery / file watch code has confirmed
    /// a move. No security-scoped URL data is kept in this database.
    package func move(_ old: URL, to url: URL) throws {
        try queue.sync {
            guard old != url, db != nil || FileManager.default.fileExists(atPath: file.path) else { return }
            let identity = Stamp(url)?.markFileID ?? ""
            try statement("UPDATE marks SET path=?,identity=?,searchable=? || substr(searchable,length(?)+1) WHERE path=?",
                          [url.path, identity, Self.key(url.path), Self.key(old.path), old.path]) { s in
                guard sqlite3_step(s) == SQLITE_DONE else { throw Failure.storage }
            }
        }
    }
}
