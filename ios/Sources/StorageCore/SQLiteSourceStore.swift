// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CSQLite
import SourceCore
import SigmaCore

public struct StorageError: Error, LocalizedError {
    public let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// Opens a separate connection for each operation. Writes use SQLite transactions.
public struct SQLiteSourceStore: Sendable {
    public let file: URL
    public let legacyFile: URL?
    public init(file: URL, legacyFile: URL? = nil) {
        self.file = file
        self.legacyFile = legacyFile
    }

    public func load() throws -> [SourceDocument] {
        try withDatabase { db in
            try migrate(db)
            return try read(db)
        }
    }
    /// Atomic merge; does not overwrite unrelated records or lose concurrent imports.
    public func merge(_ incoming: [SourceDocument]) throws -> [SourceDocument] {
        try withDatabase { db in
            try migrate(db)
            return try transaction(db) {
                let current = try read(db)
                let merged = SourceStore.merge(current, incoming)
                let existing = Dictionary(uniqueKeysWithValues: current.map { ($0.id, $0) })
                let changes = merged.enumerated().filter { existing[$0.element.id] != $0.element }
                try upsert(db, changes.map { ($0.offset, $0.element) })
                return merged
            }
        }
    }
    private func withDatabase<T>(_ body: (OpaquePointer) throws -> T) throws -> T {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var handle: OpaquePointer?
        let rc = sqlite3_open_v2(file.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard rc == SQLITE_OK, let db = handle else {
            if let handle { sqlite3_close(handle) }
            throw StorageError("Cannot open source database (\(rc))")
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 5000)
        try execute(db, "PRAGMA journal_mode=WAL")
        try execute(db, "PRAGMA foreign_keys=ON")
        try execute(db, "CREATE TABLE IF NOT EXISTS sources (id TEXT PRIMARY KEY NOT NULL, position INTEGER NOT NULL, payload BLOB NOT NULL)")
        try execute(db, "CREATE TABLE IF NOT EXISTS metadata (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL)")
        try execute(db, "CREATE TABLE IF NOT EXISTS library_books (id TEXT PRIMARY KEY NOT NULL, payload BLOB NOT NULL)")
        try execute(db, "CREATE TABLE IF NOT EXISTS library_chapters (book_id TEXT NOT NULL REFERENCES library_books(id) ON DELETE CASCADE, url TEXT NOT NULL, ordinal INTEGER NOT NULL CHECK(ordinal >= 0), payload BLOB NOT NULL, PRIMARY KEY(book_id,url), UNIQUE(book_id,ordinal))")
        try execute(db, "CREATE TABLE IF NOT EXISTS script_variables (source_id TEXT PRIMARY KEY NOT NULL, revision INTEGER NOT NULL CHECK(revision > 0), payload BLOB NOT NULL)")
        return try body(db)
    }
    private func migrate(_ db: OpaquePointer) throws {
        try transaction(db) {
            let exists = try statement(db, "SELECT 1 FROM metadata WHERE key='legacy_import_v1'") { stmt in
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_ROW { return true }
                guard rc == SQLITE_DONE else { throw failure(db) }
                return false
            }
            guard !exists else { return }
            if let legacyFile, FileManager.default.fileExists(atPath: legacyFile.path) {
                let old = try SourceStore(file: legacyFile).load()
                try replace(db, SourceStore.merge(old, try read(db)))
            }
            // Keep legacy JSON intact as a recovery copy. Mark only after successful import.
            try execute(db, "INSERT INTO metadata(key,value) VALUES('legacy_import_v1','done')")
        }
    }
    private func read(_ db: OpaquePointer) throws -> [SourceDocument] {
        try statement(db, "SELECT payload FROM sources ORDER BY position, id") { stmt in
            var result: [SourceDocument] = []
            while true {
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_DONE { return result }
                guard rc == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 0) else { throw failure(db) }
                let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 0)))
                let docs = try SourceCodec.decode(data)
                guard docs.count == 1, let doc = docs.first else { throw StorageError("Invalid source record") }
                result.append(doc)
            }
        }
    }
    private func replace(_ db: OpaquePointer, _ docs: [SourceDocument]) throws {
        try execute(db, "DELETE FROM sources")
        try upsert(db, Array(docs.enumerated()).map { ($0.offset, $0.element) })
    }
    private func upsert(_ db: OpaquePointer, _ docs: [(Int, SourceDocument)]) throws {
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        try statement(db, "INSERT INTO sources(id,position,payload) VALUES(?,?,?) ON CONFLICT(id) DO UPDATE SET position=excluded.position,payload=excluded.payload") { stmt in
            for (index, doc) in docs {
                let data = try SourceCodec.encode([doc])
                guard data.count <= 32 * 1024 * 1024 else { throw SourceImportError.tooLarge }
                guard sqlite3_bind_text(stmt, 1, doc.id, -1, transient) == SQLITE_OK,
                      sqlite3_bind_int64(stmt, 2, Int64(index)) == SQLITE_OK else { throw failure(db) }
                let rc = data.withUnsafeBytes { sqlite3_bind_blob(stmt, 3, $0.baseAddress, Int32($0.count), transient) }
                guard rc == SQLITE_OK, sqlite3_step(stmt) == SQLITE_DONE else { throw failure(db) }
                guard sqlite3_reset(stmt) == SQLITE_OK, sqlite3_clear_bindings(stmt) == SQLITE_OK else { throw failure(db) }
            }
        }
    }
    private func transaction<T>(_ db: OpaquePointer, _ body: () throws -> T) throws -> T {
        try execute(db, "BEGIN IMMEDIATE")
        do {
            let value = try body()
            try execute(db, "COMMIT")
            return value
        } catch {
            try? execute(db, "ROLLBACK")
            throw error
        }
    }
    private func execute(_ db: OpaquePointer, _ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw failure(db) }
    }
    private func statement<T>(_ db: OpaquePointer, _ sql: String, _ body: (OpaquePointer) throws -> T) throws -> T {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { throw failure(db) }
        defer { sqlite3_finalize(stmt) }
        return try body(stmt)
    }
    private func failure(_ db: OpaquePointer) -> StorageError { StorageError(String(cString: sqlite3_errmsg(db))) }
}

extension SQLiteSourceStore {
    /// The source and library repositories share a database but have separate tables.
    public func saveBook(_ book: LibraryRecord) throws {
        guard validKey(book.id) else { throw StorageError("Invalid book identity") }
        try withDatabase { db in
            try statement(db, "INSERT INTO library_books(id,payload) VALUES(?,?) ON CONFLICT(id) DO UPDATE SET payload=excluded.payload") { stmt in
                try bindText(db, stmt, 1, book.id)
                try bindRecord(db, stmt, 2, book)
                guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure(db) }
            }
        }
    }
    public func books() throws -> [LibraryRecord] {
        try withDatabase { db in
            try statement(db, "SELECT payload FROM library_books ORDER BY id") { stmt in
                try readRecords(db, stmt, as: LibraryRecord.self)
            }
        }
    }
    public func replaceChapters(bookID: String, chapters: [ChapterRecord]) throws {
        guard validKey(bookID), chapters.allSatisfy({ $0.bookURL == bookID && validKey($0.url) && $0.index >= 0 }),
              Set(chapters.map(\.url)).count == chapters.count, Set(chapters.map(\.index)).count == chapters.count else {
            throw StorageError("Invalid or duplicate chapter identity")
        }
        try withDatabase { db in
            try transaction(db) {
                try statement(db, "SELECT 1 FROM library_books WHERE id=?") { stmt in
                    try bindText(db, stmt, 1, bookID)
                    guard sqlite3_step(stmt) == SQLITE_ROW else { throw StorageError("Book not found") }
                }
                try statement(db, "DELETE FROM library_chapters WHERE book_id=?") { stmt in
                    try bindText(db, stmt, 1, bookID)
                    guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure(db) }
                }
                try statement(db, "INSERT INTO library_chapters(book_id,url,ordinal,payload) VALUES(?,?,?,?)") { stmt in
                    for chapter in chapters {
                        try bindText(db, stmt, 1, bookID)
                        try bindText(db, stmt, 2, chapter.url)
                        guard sqlite3_bind_int64(stmt, 3, Int64(chapter.index)) == SQLITE_OK else { throw failure(db) }
                        try bindRecord(db, stmt, 4, chapter)
                        guard sqlite3_step(stmt) == SQLITE_DONE,
                              sqlite3_reset(stmt) == SQLITE_OK, sqlite3_clear_bindings(stmt) == SQLITE_OK else { throw failure(db) }
                    }
                }
            }
        }
    }
    public func chapters(bookID: String) throws -> [ChapterRecord] {
        try withDatabase { db in
            try statement(db, "SELECT payload FROM library_chapters WHERE book_id=? ORDER BY ordinal") { stmt in
                try bindText(db, stmt, 1, bookID)
                return try readRecords(db, stmt, as: ChapterRecord.self)
            }
        }
    }
    public func removeBook(id: String) throws {
        try withDatabase { db in
            try statement(db, "DELETE FROM library_books WHERE id=?") { stmt in
                try bindText(db, stmt, 1, id)
                guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure(db) }
            }
        }
    }
    private func validKey(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !value.contains("\0")
    }
    private func bindText(_ db: OpaquePointer, _ stmt: OpaquePointer, _ index: Int32, _ value: String) throws {
        guard validKey(value) else { throw StorageError("Invalid identifier") }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard sqlite3_bind_text(stmt, index, value, -1, transient) == SQLITE_OK else { throw failure(db) }
    }
    private func bindRecord<T: Encodable>(_ db: OpaquePointer, _ stmt: OpaquePointer, _ index: Int32, _ value: T) throws {
        let data = try JSONEncoder().encode(value)
        guard data.count <= 32 * 1024 * 1024 else { throw StorageError("Record too large") }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        let rc = data.withUnsafeBytes { sqlite3_bind_blob(stmt, index, $0.baseAddress, Int32($0.count), transient) }
        guard rc == SQLITE_OK else { throw failure(db) }
    }
    private func readRecords<T: Decodable>(_ db: OpaquePointer, _ stmt: OpaquePointer, as type: T.Type) throws -> [T] {
        var records: [T] = []
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { return records }
            guard rc == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt, 0) else { throw failure(db) }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 0)))
            records.append(try JSONDecoder().decode(type, from: data))
        }
    }
}

/// Keep file IO and SQLite work off the UI actor.
public actor SourceRepository {
    private let store: SQLiteSourceStore
    public init(store: SQLiteSourceStore) { self.store = store }
    public func load() throws -> [SourceDocument] { try store.load() }
    public func importFile(_ url: URL) throws -> (records: [SourceDocument], imported: Int) {
        #if canImport(Darwin)
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        #endif
        let limit = 32 * 1024 * 1024
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while let part = try handle.read(upToCount: min(65536, limit + 1 - data.count)), !part.isEmpty {
            try Task.checkCancellation()
            data.append(part)
            guard data.count <= limit else { throw SourceImportError.tooLarge }
        }
        let incoming = try SourceCodec.decode(data)
        try Task.checkCancellation()
        return (try store.merge(incoming), incoming.count)
    }
}


/// Opaque versioned state storage. ScriptContextCore owns the payload schema.
public struct ScriptStateRecord: Sendable, Equatable {
    public let revision:Int64
    public let payload:Data
}
extension SQLiteSourceStore {
    public func scriptState(sourceID:String) throws -> ScriptStateRecord? {
        guard validKey(sourceID),sourceID.utf8.count<=8192 else { throw StorageError("Invalid source ID") }
        return try withDatabase { db in try readScriptState(db,sourceID:sourceID) }
    }
    /// Compare-and-swap prevents stale sessions from silently overwriting state.
    public func saveScriptState(sourceID:String,payload:Data,expectedRevision:Int64) throws -> Int64 {
        guard validKey(sourceID),sourceID.utf8.count<=8192,!payload.isEmpty,payload.count<=512*1024,
              expectedRevision>=0,expectedRevision<Int64.max else { throw StorageError("Invalid script state") }
        return try withDatabase { db in
            try transaction(db) {
                let current=try readScriptState(db,sourceID:sourceID)?.revision ?? 0
                guard current==expectedRevision else { throw StorageError("Script state revision conflict") }
                let next=current+1
                try statement(db,"INSERT INTO script_variables(source_id,revision,payload) VALUES(?,?,?) ON CONFLICT(source_id) DO UPDATE SET revision=excluded.revision,payload=excluded.payload") { stmt in
                    try bindText(db,stmt,1,sourceID)
                    let transient=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
                    guard sqlite3_bind_int64(stmt,2,next)==SQLITE_OK else { throw failure(db) }
                    let rc=payload.withUnsafeBytes { sqlite3_bind_blob(stmt,3,$0.baseAddress,Int32($0.count),transient) }
                    guard rc==SQLITE_OK,sqlite3_step(stmt)==SQLITE_DONE else { throw failure(db) }
                }
                return next
            }
        }
    }
    private func readScriptState(_ db:OpaquePointer,sourceID:String)throws->ScriptStateRecord? {
        try statement(db,"SELECT revision,payload FROM script_variables WHERE source_id=?") { stmt in
            try bindText(db,stmt,1,sourceID)
            let rc=sqlite3_step(stmt)
            if rc==SQLITE_DONE { return nil }
            guard rc==SQLITE_ROW,let bytes=sqlite3_column_blob(stmt,1) else { throw failure(db) }
            let count=Int(sqlite3_column_bytes(stmt,1))
            guard count>0,count<=512*1024 else { throw StorageError("Invalid stored script state") }
            return ScriptStateRecord(revision:sqlite3_column_int64(stmt,0),payload:Data(bytes:bytes,count:count))
        }
    }
}
