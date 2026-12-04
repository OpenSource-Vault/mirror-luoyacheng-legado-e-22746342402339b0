// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CSQLite
import SourceCore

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
                let merged = SourceStore.merge(try read(db), incoming)
                try replace(db, merged)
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
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        try statement(db, "INSERT INTO sources(id,position,payload) VALUES(?,?,?)") { stmt in
            for (index, doc) in docs.enumerated() {
                let data = try SourceCodec.encode([doc])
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
