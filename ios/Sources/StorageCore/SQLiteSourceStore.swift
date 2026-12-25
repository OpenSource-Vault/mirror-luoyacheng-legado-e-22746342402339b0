// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CSQLite
import SourceCore
import SigmaCore
import NetworkCore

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
    public func importManaged(_ incoming:[SourceDocument],mode:SourceImportMode,expected:SourceUpdatePreview?=nil,commitCheck:(@Sendable ()->Bool)?=nil,previewRows:[ImportSourceRow]?=nil,verifyReadback:Bool=false)throws->ManagedImportResult {
        try withDatabase { db in
            try migrate(db)
            return try transaction(db) {
                let current=try read(db)
                let unique=SourceStore.merge([],incoming)
                if let expected{
                    guard unique==expected.incoming,expected.matches(current) else{throw SourceEditError.conflict}
                }
                let existing=Dictionary(uniqueKeysWithValues:current.map{($0.id,$0)})
                if let previewRows{
                    guard previewRows.count==unique.count,Set(previewRows.map(\.id))==Set(unique.map(\.id)),
                          previewRows.allSatisfy({existing[$0.id]==$0.current}) else{throw SourceEditError.conflict}
                }
                let accepted=unique.filter{ if case .replaceExisting=mode { return true };return existing[$0.id]==nil }
                let inserted=accepted.filter{existing[$0.id]==nil}.count
                let updated=accepted.filter{existing[$0.id] != nil && existing[$0.id] != $0}.count
                let merged=SourceStore.merge(current,accepted)
                try upsert(db,merged.enumerated().filter{ existing[$0.element.id] != $0.element }.map{($0.offset,$0.element)})
                if let expected,case .replaceExisting=mode,updated>0{
                    let payload=try expected.rollbackData()
                    try statement(db,"INSERT INTO subscription_rollback(id,payload) VALUES(1,?) ON CONFLICT(id) DO UPDATE SET payload=excluded.payload"){stmt in
                        let transient=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
                        let rc=payload.withUnsafeBytes{sqlite3_bind_blob(stmt,1,$0.baseAddress,Int32($0.count),transient)}
                        guard rc==SQLITE_OK,sqlite3_step(stmt)==SQLITE_DONE else{throw failure(db)}
                    }
                }
                try Task.checkCancellation()
                guard commitCheck?() ?? true else{throw NetworkError.authorizationDenied}
                var resultRecords=merged
                if verifyReadback{
                    // Verify within the same write transaction, so a readback
                    // mismatch rolls back rather than reporting a false success.
                    let persisted=try read(db)
                    let byID=Dictionary(uniqueKeysWithValues:persisted.map{($0.id,$0)})
                    guard persisted.count==merged.count,merged.allSatisfy({byID[$0.id]==$0}) else{
                        throw StorageError("书源保存校验失败，导入已回滚")
                    }
                    resultRecords=persisted
                    try Task.checkCancellation()
                }
                return ManagedImportResult(records:resultRecords,inserted:inserted,replaced:updated,skipped:unique.count-inserted-updated,duplicates:incoming.count-unique.count)
            }
        }
    }
    private func pendingRollback(_ db:OpaquePointer)throws->SourceUpdatePreview?{
        try statement(db,"SELECT payload FROM subscription_rollback WHERE id=1"){stmt in
            let rc=sqlite3_step(stmt)
            if rc==SQLITE_DONE{return nil}
            guard rc==SQLITE_ROW,let bytes=sqlite3_column_blob(stmt,0),sqlite3_column_bytes(stmt,0)<=16*1024*1024 else{throw failure(db)}
            return try SourceUpdatePreview.decodeRollback(Data(bytes:bytes,count:Int(sqlite3_column_bytes(stmt,0))))
        }
    }
    public func hasSubscriptionRollback()throws->Bool{
        try withDatabase{db in try pendingRollback(db) != nil}
    }
    public func restoreSubscriptionRollback()throws->[SourceDocument]{
        try withDatabase{db in try transaction(db){
            guard let preview=try pendingRollback(db) else{throw SourceEditError.missing}
            let current=try read(db)
            guard preview.matches(current) else{throw SourceEditError.conflict}
            let old=Dictionary(uniqueKeysWithValues:current.map{($0.id,$0)})
            let merged=SourceStore.merge(current,preview.incoming)
            try upsert(db,merged.enumerated().filter{old[$0.element.id] != $0.element}.map{($0.offset,$0.element)})
            try execute(db,"DELETE FROM subscription_rollback")
            return merged
        }}
    }
    /// Modify only the current record inside a transaction, never a stale UI copy.
    public func patchSources(ids:Set<String>,patch:SourceMetadataPatch)throws->[SourceDocument] {
        guard !ids.isEmpty else { throw SourceEditError.emptySelection }
        return try withDatabase { db in
            try migrate(db)
            return try transaction(db) {
                let records=try read(db)
                guard ids.isSubset(of:Set(records.map(\.id))) else { throw SourceEditError.missing }
                let next=try records.map{ ids.contains($0.id) ? try $0.updating(patch) : $0 }
                try upsert(db,next.enumerated().filter{ids.contains($0.element.id)}.map{($0.offset,$0.element)})
                return next
            }
        }
    }
    public func changeSourceGroups(ids:Set<String>,groups:String,change:SourceGroupChange)throws->[SourceDocument]{
        guard !ids.isEmpty else{throw SourceEditError.emptySelection}
        return try withDatabase{db in
            try migrate(db)
            return try transaction(db){
                let records=try read(db)
                guard ids.isSubset(of:Set(records.map(\.id))) else{throw SourceEditError.missing}
                let next=try records.map{ids.contains($0.id) ? try $0.changingGroups(groups,change:change):$0}
                try upsert(db,next.enumerated().filter{ids.contains($0.element.id)}.map{($0.offset,$0.element)})
                return next
            }
        }
    }
    public func moveSources(ids:Set<String>,toTop:Bool)throws->[SourceDocument]{
        guard !ids.isEmpty else{throw SourceEditError.emptySelection}
        return try withDatabase{db in
            try migrate(db)
            return try transaction(db){
                let records=try read(db)
                guard ids.isSubset(of:Set(records.map(\.id))),let kind=records.first(where:{ids.contains($0.id)})?.kind,
                      records.filter({ids.contains($0.id)}).allSatisfy({$0.kind==kind}) else{throw SourceEditError.missing}
                let ordered=SourceQuery(kind:kind,sort:.priority).apply(to:records)
                let chosen=ordered.filter{ids.contains($0.id)}
                let others=ordered.filter{!ids.contains($0.id)}
                // Original topSource subtracts index from minOrder; normalize safely
                // without risking overflow from imported customOrder values.
                let sequence=toTop ? Array(chosen.reversed())+others:others+chosen
                let rank=Dictionary(uniqueKeysWithValues:sequence.enumerated().map{($0.element.id,$0.offset)})
                let next=try records.map{record in
                    if let order=rank[record.id]{return try record.updating(SourceMetadataPatch(priority:order))}
                    return record
                }
                try upsert(db,next.enumerated().filter{$0.element.kind==kind}.map{($0.offset,$0.element)})
                return next
            }
        }
    }
    public func saveSource(_ document:SourceDocument,expected:SourceDocument?)throws->[SourceDocument] {
        try withDatabase { db in
            try migrate(db)
            return try transaction(db) {
                var records=try read(db)
                if let expected {
                    guard document.id==expected.id else { throw SourceEditError.identityChanged }
                    guard let i=records.firstIndex(where:{$0.id==document.id}) else { throw SourceEditError.missing }
                    guard records[i]==expected else { throw SourceEditError.conflict }
                    records[i]=document
                    try upsert(db,[(i,document)])
                } else {
                    guard !records.contains(where:{$0.id==document.id}) else { throw SourceEditError.duplicate }
                    try upsert(db,[(records.count,document)])
                    records.append(document)
                }
                return records
            }
        }
    }
    /// Remove definitions and their stored script variables, not books or Keychain login state.
    public func deleteSources(ids:Set<String>)throws->[SourceDocument] {
        guard !ids.isEmpty else { throw SourceEditError.emptySelection }
        return try withDatabase { db in
            try migrate(db)
            return try transaction(db) {
                let current=try read(db)
                guard ids.isSubset(of:Set(current.map(\.id))) else { throw SourceEditError.missing }
                for id in ids {
                    try detachFeedFavorites(db,sourceID:id)
                    for table in ["sources","script_variables"] {
                        let key=table=="sources" ? "id" : "source_id"
                        try statement(db,"DELETE FROM \(table) WHERE \(key)=?") { stmt in
                            try bindText(db,stmt,1,id)
                            guard sqlite3_step(stmt)==SQLITE_DONE else { throw failure(db) }
                        }
                    }
                }
                let next=current.filter{!ids.contains($0.id)}
                // Normalize ordering after deletion so a new insert cannot share an old position.
                try upsert(db,next.enumerated().map{($0.offset,$0.element)})
                return next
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
        try execute(db, "CREATE TABLE IF NOT EXISTS subscription_rollback (id INTEGER PRIMARY KEY CHECK(id=1), payload BLOB NOT NULL)")
        try execute(db, "CREATE TABLE IF NOT EXISTS rss_articles (source_id TEXT PRIMARY KEY NOT NULL REFERENCES sources(id) ON DELETE CASCADE,payload BLOB NOT NULL)")
        try execute(db, "CREATE TABLE IF NOT EXISTS rss_saved_favorites (source_id TEXT PRIMARY KEY NOT NULL,payload BLOB NOT NULL)")
        try execute(db, "CREATE TABLE IF NOT EXISTS metadata (key TEXT PRIMARY KEY NOT NULL, value TEXT NOT NULL)")
        try execute(db, "CREATE TABLE IF NOT EXISTS library_books (id TEXT PRIMARY KEY NOT NULL, payload BLOB NOT NULL)")
        try execute(db, "CREATE TABLE IF NOT EXISTS reader_history (id TEXT PRIMARY KEY NOT NULL,payload BLOB NOT NULL)")
        try execute(db, "CREATE TABLE IF NOT EXISTS reader_activity (id TEXT PRIMARY KEY NOT NULL,payload BLOB NOT NULL)")
        try execute(db, "CREATE TABLE IF NOT EXISTS library_chapters (book_id TEXT NOT NULL REFERENCES library_books(id) ON DELETE CASCADE, url TEXT NOT NULL, ordinal INTEGER NOT NULL CHECK(ordinal >= 0), payload BLOB NOT NULL, PRIMARY KEY(book_id,url), UNIQUE(book_id,ordinal))")
        try execute(db, "CREATE TABLE IF NOT EXISTS offline_jobs (book_id TEXT PRIMARY KEY NOT NULL REFERENCES library_books(id) ON DELETE CASCADE,payload BLOB NOT NULL)")
        try execute(db, "CREATE TABLE IF NOT EXISTS offline_chapters (book_id TEXT NOT NULL,url TEXT NOT NULL,payload BLOB NOT NULL,PRIMARY KEY(book_id,url),FOREIGN KEY(book_id,url) REFERENCES library_chapters(book_id,url) ON DELETE CASCADE)")
        try execute(db, "CREATE TABLE IF NOT EXISTS local_original_txt (book_id TEXT PRIMARY KEY NOT NULL REFERENCES library_books(id) ON DELETE CASCADE,payload BLOB NOT NULL)")
        try execute(db, "CREATE TABLE IF NOT EXISTS local_original_epub (book_id TEXT PRIMARY KEY NOT NULL REFERENCES library_books(id) ON DELETE CASCADE,payload BLOB NOT NULL)")
        try execute(db, "CREATE TABLE IF NOT EXISTS local_book_assets (book_id TEXT NOT NULL REFERENCES library_books(id) ON DELETE CASCADE,asset_id TEXT NOT NULL,payload BLOB NOT NULL,PRIMARY KEY(book_id,asset_id))")
        try execute(db, "CREATE TABLE IF NOT EXISTS local_chapter_text (book_id TEXT NOT NULL,url TEXT NOT NULL,payload BLOB NOT NULL,PRIMARY KEY(book_id,url),FOREIGN KEY(book_id,url) REFERENCES library_chapters(book_id,url) ON DELETE CASCADE)")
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
        for id in try feedSourceIDs(db){try detachFeedFavorites(db,sourceID:id)}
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
    /// Insert a new book and its first TOC atomically. Never overwrite existing reading progress.
    public func addBookWithChapters(_ book:LibraryRecord,chapters:[ChapterRecord],localBodies:[String:String]?=nil,localAssets:[String:Data]=[:],originalEPUB:Data?=nil,originalTXT:Data?=nil,expectedSource:SourceDocument?=nil)throws {
        if let originalTXT{
            guard book.isLocalText,!originalTXT.isEmpty,originalTXT.count<=16*1024*1024,
                  book.id=="reader-local://txt/"+BackupFormat.digest(originalTXT) else{throw StorageError("Invalid original TXT")}
        }
        if let originalEPUB{
            guard book.isLocalEPUB,!originalEPUB.isEmpty,originalEPUB.count<=32*1024*1024,
                  book.id=="reader-local://epub/"+BackupFormat.digest(originalEPUB) else{throw StorageError("Invalid original EPUB")}
        }
        let references=Set(chapters.flatMap(\.localImageAssets)+(book.localCoverAsset.map{[$0]} ?? []))
        guard Set(localAssets.keys)==references,localAssets.count<=128,localAssets.isEmpty || book.isLocalEPUB,
              localAssets.allSatisfy({validKey($0.key) && $0.key.utf8.count<=128 && !$0.value.isEmpty && $0.value.count<=1024*1024}),localAssets.values.reduce(0,{$0+$1.count})<=16*1024*1024 else{throw StorageError("Invalid local assets")}
        if let localBodies {
            guard book.isLocalBook,chapters.count<=4096,Set(localBodies.keys)==Set(chapters.map(\.url)),localBodies.values.allSatisfy({ !$0.isEmpty && $0.utf8.count<=128*1024 }),localBodies.values.reduce(0,{$0+$1.utf8.count})<=32*1024*1024 else{throw StorageError("Invalid local book content")}
        }else if book.isLocalBook{throw StorageError("Missing local chapter content")}
        guard validKey(book.id),!chapters.isEmpty,chapters.allSatisfy({$0.bookURL==book.id && validKey($0.url) && $0.index>=0}),
              Set(chapters.map(\.url)).count==chapters.count,Set(chapters.map(\.index)).count==chapters.count else {throw StorageError("Invalid book or chapters")}
        try withDatabase { db in
            try transaction(db) {
                try Task.checkCancellation()
                if let expectedSource{
                    guard expectedSource.kind == .book,!book.isLocalBook,book.origin==expectedSource.url else{throw ReadingStateError.conflict}
                    try validateScriptSource(db,sourceID:expectedSource.id,expected:expectedSource)
                }
                try statement(db,"INSERT INTO library_books(id,payload) VALUES(?,?)") { stmt in
                    try bindText(db,stmt,1,book.id);try bindRecord(db,stmt,2,book)
                    guard sqlite3_step(stmt)==SQLITE_DONE else {throw StorageError("Book already exists or cannot be saved")}
                }
                try statement(db,"INSERT INTO library_chapters(book_id,url,ordinal,payload) VALUES(?,?,?,?)") { stmt in
                    for chapter in chapters {
                        try bindText(db,stmt,1,book.id);try bindText(db,stmt,2,chapter.url)
                        guard sqlite3_bind_int64(stmt,3,Int64(chapter.index))==SQLITE_OK else {throw failure(db)}
                        try bindRecord(db,stmt,4,chapter)
                        guard sqlite3_step(stmt)==SQLITE_DONE,sqlite3_reset(stmt)==SQLITE_OK,sqlite3_clear_bindings(stmt)==SQLITE_OK else {throw failure(db)}
                    }
                }
                if let localBodies {
                    try statement(db,"INSERT INTO local_chapter_text(book_id,url,payload) VALUES(?,?,?)"){stmt in
                        for chapter in chapters {
                            try Task.checkCancellation()
                            try bindText(db,stmt,1,book.id);try bindText(db,stmt,2,chapter.url)
                            try bindRecord(db,stmt,3,localBodies[chapter.url]!)
                            guard sqlite3_step(stmt)==SQLITE_DONE,sqlite3_reset(stmt)==SQLITE_OK,sqlite3_clear_bindings(stmt)==SQLITE_OK else{throw failure(db)}
                        }
                    }
                }
                if let originalTXT{
                    try statement(db,"INSERT INTO local_original_txt(book_id,payload) VALUES(?,?)"){stmt in
                        try bindText(db,stmt,1,book.id)
                        let transient=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
                        let rc=originalTXT.withUnsafeBytes{sqlite3_bind_blob(stmt,2,$0.baseAddress,Int32($0.count),transient)}
                        guard rc==SQLITE_OK,sqlite3_step(stmt)==SQLITE_DONE else{throw failure(db)}
                    }
                }
                if let originalEPUB{
                    try statement(db,"INSERT INTO local_original_epub(book_id,payload) VALUES(?,?)"){stmt in
                        try bindText(db,stmt,1,book.id)
                        let transient=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
                        let rc=originalEPUB.withUnsafeBytes{sqlite3_bind_blob(stmt,2,$0.baseAddress,Int32($0.count),transient)}
                        guard rc==SQLITE_OK,sqlite3_step(stmt)==SQLITE_DONE else{throw failure(db)}
                    }
                }
                if !localAssets.isEmpty {
                    try statement(db,"INSERT INTO local_book_assets(book_id,asset_id,payload) VALUES(?,?,?)"){stmt in
                        for (key,data) in localAssets{
                            try Task.checkCancellation()
                            try bindText(db,stmt,1,book.id);try bindText(db,stmt,2,key);try bindRecord(db,stmt,3,data)
                            guard sqlite3_step(stmt)==SQLITE_DONE,sqlite3_reset(stmt)==SQLITE_OK,sqlite3_clear_bindings(stmt)==SQLITE_OK else{throw failure(db)}
                        }
                    }
                }
            }
        }
    }
    public func originalEPUB(bookID:String)throws->Data?{
        try withDatabase{db in try statement(db,"SELECT payload FROM local_original_epub WHERE book_id=?"){stmt in
            try bindText(db,stmt,1,bookID)
            let rc=sqlite3_step(stmt)
            if rc==SQLITE_DONE{return nil}
            guard rc==SQLITE_ROW,let blob=sqlite3_column_blob(stmt,0) else{throw failure(db)}
            let count=Int(sqlite3_column_bytes(stmt,0))
            guard count>0,count<=32*1024*1024 else{throw StorageError("Original EPUB size")}
            let data=Data(bytes:blob,count:count)
            guard bookID=="reader-local://epub/"+BackupFormat.digest(data) else{throw StorageError("Original EPUB integrity")}
            return data
        }}
    }
    public func rechapterTXT(expected:LibraryRecord,chapters:[ChapterRecord],bodies:[String:String],encoding:String)throws->LibraryRecord{
        guard expected.isLocalText,!chapters.isEmpty,chapters.count<=4096,
              ["utf8","utf16LE","utf16BE","gb18030","big5"].contains(encoding),
              chapters.enumerated().allSatisfy({$0.offset==$0.element.index && $0.element.bookURL==expected.id && validKey($0.element.url)}),
              Set(chapters.map(\.url)).count==chapters.count,Set(bodies.keys)==Set(chapters.map(\.url)),
              bodies.values.allSatisfy({!$0.isEmpty && $0.utf8.count<=128*1024}),bodies.values.reduce(0,{$0+$1.utf8.count})<=32*1024*1024,
              expected.chapterEdits.isEmpty else{throw StorageError("无效目录，或存在正文修改；请先恢复原文")}
        guard try originalTXT(bookID:expected.id) != nil else{throw StorageError("原始 TXT 不存在")}
        return try withDatabase{db in try transaction(db){
            let current=try statement(db,"SELECT payload FROM library_books WHERE id=?"){stmt in
                try bindText(db,stmt,1,expected.id);return try readRecords(db,stmt,as:LibraryRecord.self).first
            }
            guard current==expected else{throw ReadingStateError.conflict}
            let old=try statement(db,"SELECT payload FROM library_chapters WHERE book_id=? ORDER BY ordinal"){stmt in
                try bindText(db,stmt,1,expected.id);return try readRecords(db,stmt,as:ChapterRecord.self)
            }
            var oldBodies:[String:String]=[:]
            for chapter in old{
                try Task.checkCancellation()
                let body=try statement(db,"SELECT payload FROM local_chapter_text WHERE book_id=? AND url=?"){stmt in
                    try bindText(db,stmt,1,expected.id);try bindText(db,stmt,2,chapter.url);return try readRecords(db,stmt,as:String.self).first
                }
                guard let body else{throw ReadingStateError.conflict};oldBodies[chapter.url]=body
            }
            let oldText=old.compactMap{oldBodies[$0.url]}.joined(),newText=chapters.compactMap{bodies[$0.url]}.joined()
            let unchanged=oldText.utf16.elementsEqual(newText.utf16)
            // Changed encoding may change every character. Do not silently relocate annotations.
            guard unchanged || (expected.readingBookmarks.isEmpty && expected.readingAnnotations.isEmpty) else{throw StorageError("编码改变正文，无法安全迁移书签或摘录")}
            var priorOffsets:[String:Int]=[:],offset=0
            for chapter in old{priorOffsets[chapter.url]=offset;offset+=(oldBodies[chapter.url] ?? "").utf16.count}
            var nextOffsets:[Int]=[];offset=0
            for chapter in chapters{nextOffsets.append(offset);offset+=(bodies[chapter.url] ?? "").utf16.count}
            func map(_ position:ReadingPosition,length:Int=0,quote:String?=nil)throws->ReadingPosition{
                guard unchanged,let oldOffset=priorOffsets[position.chapterURL],let oldBody=oldBodies[position.chapterURL],
                    position.offset<=oldBody.utf16.count,(position.contentDigest.map{$0==BackupFormat.digest(Data(oldBody.utf8))} ?? (length==0)) else{throw StorageError("正文位置无法验证；保留原目录")}
                let absolute=min(max(0,offset-1),oldOffset+position.offset)
                guard let index=nextOffsets.lastIndex(where:{$0<=absolute}),let body=bodies[chapters[index].url] else{throw ReadingStateError.conflict}
                let ns=body as NSString,local=absolute-nextOffsets[index]
                guard local<ns.length,length<=ns.length-local else{throw StorageError("摘录跨越新章节边界；保留原目录")}
                if let quote,ns.substring(with:NSRange(location:local,length:length)) != quote{throw ReadingStateError.conflict}
                return ReadingPosition(chapterURL:chapters[index].url,chapterIndex:chapters[index].index,chapterTitle:chapters[index].title,offset:ns.rangeOfComposedCharacterSequence(at:local).location,contentDigest:BackupFormat.digest(Data(body.utf8)))
            }
            let marks=try expected.readingBookmarks.map{item in ReadingBookmark(id:item.id,position:try map(item.position),note:item.note,created:item.created)}
            let notes=try expected.readingAnnotations.map{item in ReadingAnnotation(id:item.id,position:try map(item.position,length:item.length,quote:item.quote),length:item.length,quote:item.quote,note:item.note,created:item.created)}
            var fields=expected.fields
            fields["readerTXTEncoding"] = .string(encoding);fields["totalChapterNum"] = .integer(Int64(chapters.count))
            fields["readerBookmarks"]=try JSONDecoder().decode(JSONValue.self,from:JSONEncoder().encode(marks))
            fields["readerAnnotations"]=try JSONDecoder().decode(JSONValue.self,from:JSONEncoder().encode(notes))
            let first=chapters[0]
            var pos=ReadingPosition(chapterURL:first.url,chapterIndex:first.index,chapterTitle:first.title,offset:0,contentDigest:BackupFormat.digest(Data(bodies[first.url]!.utf8)))
            if unchanged,let previous=expected.readingPosition{
                // Reading progress may reflect a transformed display; do not guess a text offset.
                pos=(try? map(previous)) ?? pos
            }
            let updated=try LibraryRecord(fields:fields).updatingReading(position:pos)
            guard updated.validAnnotations else{throw ReadingStateError.invalid}
            try statement(db,"DELETE FROM library_chapters WHERE book_id=?"){stmt in
                try bindText(db,stmt,1,expected.id);guard sqlite3_step(stmt)==SQLITE_DONE else{throw failure(db)}
            }
            try statement(db,"INSERT INTO library_chapters(book_id,url,ordinal,payload) VALUES(?,?,?,?)"){stmt in
                for chapter in chapters{
                    try Task.checkCancellation();try bindText(db,stmt,1,expected.id);try bindText(db,stmt,2,chapter.url)
                    guard sqlite3_bind_int64(stmt,3,Int64(chapter.index))==SQLITE_OK else{throw failure(db)}
                    try bindRecord(db,stmt,4,chapter)
                    guard sqlite3_step(stmt)==SQLITE_DONE,sqlite3_reset(stmt)==SQLITE_OK,sqlite3_clear_bindings(stmt)==SQLITE_OK else{throw failure(db)}
                }
            }
            try statement(db,"INSERT INTO local_chapter_text(book_id,url,payload) VALUES(?,?,?)"){stmt in
                for chapter in chapters{
                    try Task.checkCancellation();try bindText(db,stmt,1,expected.id);try bindText(db,stmt,2,chapter.url);try bindRecord(db,stmt,3,bodies[chapter.url]!)
                    guard sqlite3_step(stmt)==SQLITE_DONE,sqlite3_reset(stmt)==SQLITE_OK,sqlite3_clear_bindings(stmt)==SQLITE_OK else{throw failure(db)}
                }
            }
            try statement(db,"UPDATE library_books SET payload=? WHERE id=?"){stmt in
                try bindRecord(db,stmt,1,updated);try bindText(db,stmt,2,expected.id)
                guard sqlite3_step(stmt)==SQLITE_DONE,sqlite3_changes(db)==1 else{throw failure(db)}
            }
            return updated
        }}
    }
    public func originalTXT(bookID:String)throws->Data?{
        try withDatabase{db in try statement(db,"SELECT payload FROM local_original_txt WHERE book_id=?"){stmt in
            try bindText(db,stmt,1,bookID)
            let rc=sqlite3_step(stmt)
            if rc==SQLITE_DONE{return nil}
            guard rc==SQLITE_ROW,let blob=sqlite3_column_blob(stmt,0) else{throw failure(db)}
            let count=Int(sqlite3_column_bytes(stmt,0))
            guard count>0,count<=16*1024*1024 else{throw StorageError("Original TXT size")}
            let data=Data(bytes:blob,count:count)
            guard bookID=="reader-local://txt/"+BackupFormat.digest(data) else{throw StorageError("Original TXT integrity")}
            return data
        }}
    }
    public func localAsset(bookID:String,id:String)throws->Data?{
        try withDatabase{db in try statement(db,"SELECT payload FROM local_book_assets WHERE book_id=? AND asset_id=?"){stmt in
            try bindText(db,stmt,1,bookID);try bindText(db,stmt,2,id)
            return try readRecords(db,stmt,as:Data.self).first
        }}
    }
    public func localChapterText(bookID:String,url:String)throws->String?{
        try withDatabase{db in try statement(db,"SELECT payload FROM local_chapter_text WHERE book_id=? AND url=?"){stmt in
            try bindText(db,stmt,1,bookID);try bindText(db,stmt,2,url)
            return try readRecords(db,stmt,as:String.self).first
        }}
    }
    /// Commit a verified source change atomically; abort if old state changed or target exists.
    public func switchBook(expected:LibraryRecord,replacement:LibraryRecord,chapters:[ChapterRecord],expectedSource:SourceDocument?=nil,keepOriginal:Bool=false)throws {
        guard !expected.isLocalBook,!replacement.isLocalBook,validKey(expected.id),validKey(replacement.id),expected.id != replacement.id,!chapters.isEmpty,
              chapters.allSatisfy({$0.bookURL==replacement.id && validKey($0.url) && $0.index>=0}),
              Set(chapters.map(\.url)).count==chapters.count,Set(chapters.map(\.index)).count==chapters.count,
              chapters.contains(where:{$0.index==replacement.chapterIndex}) else {throw StorageError("Invalid source switch")}
        try withDatabase { db in
            try transaction(db) {
                try Task.checkCancellation()
                if let expectedSource{
                    guard expectedSource.kind == .book,replacement.origin==expectedSource.url else{throw ReadingStateError.conflict}
                    try validateScriptSource(db,sourceID:expectedSource.id,expected:expectedSource)
                }
                let old=try statement(db,"SELECT payload FROM library_books WHERE id=?"){stmt in
                    try bindText(db,stmt,1,expected.id)
                    return try readRecords(db,stmt,as:LibraryRecord.self).first
                }
                guard old==expected else {throw StorageError("Book changed; reload before switching")}
                try statement(db,"INSERT INTO library_books(id,payload) VALUES(?,?)"){stmt in
                    try bindText(db,stmt,1,replacement.id);try bindRecord(db,stmt,2,replacement)
                    guard sqlite3_step(stmt)==SQLITE_DONE else {throw StorageError("Target book already exists or cannot be saved")}
                }
                try statement(db,"INSERT INTO library_chapters(book_id,url,ordinal,payload) VALUES(?,?,?,?)"){stmt in
                    for chapter in chapters {
                        try bindText(db,stmt,1,replacement.id);try bindText(db,stmt,2,chapter.url)
                        guard sqlite3_bind_int64(stmt,3,Int64(chapter.index))==SQLITE_OK else {throw failure(db)}
                        try bindRecord(db,stmt,4,chapter)
                        guard sqlite3_step(stmt)==SQLITE_DONE,sqlite3_reset(stmt)==SQLITE_OK,sqlite3_clear_bindings(stmt)==SQLITE_OK else {throw failure(db)}
                    }
                }
                try Task.checkCancellation()
                // Downloaded chapters reference the original directory with ON DELETE CASCADE.
                if keepOriginal { return }
                let hasDownloads = try statement(db,"SELECT 1 FROM offline_chapters WHERE book_id=? UNION ALL SELECT 1 FROM offline_jobs WHERE book_id=? LIMIT 1") { stmt in
                    try bindText(db,stmt,1,expected.id)
                    try bindText(db,stmt,2,expected.id)
                    let rc = sqlite3_step(stmt)
                    guard rc == SQLITE_ROW || rc == SQLITE_DONE else { throw failure(db) }
                    return rc == SQLITE_ROW
                }
                if hasDownloads { return }
                try statement(db,"DELETE FROM library_books WHERE id=?"){stmt in
                    try bindText(db,stmt,1,expected.id)
                    guard sqlite3_step(stmt)==SQLITE_DONE,sqlite3_changes(db)==1 else {throw failure(db)}
                }
            }
        }
    }
    public func book(id:String)throws->LibraryRecord?{
        try withDatabase { db in try statement(db,"SELECT payload FROM library_books WHERE id=?"){stmt in
            try bindText(db,stmt,1,id)
            return try readRecords(db,stmt,as:LibraryRecord.self).first
        }}
    }
    /// Compare-and-swap against the last observed book. Never recreate deleted books,
    /// overwrite a source switch, or write a position for an obsolete chapter.
    public func editChapter(expected:LibraryRecord,url:String,edit:OriginalChapterEdit?)throws->LibraryRecord{
        try withDatabase{db in try transaction(db){
            let current=try statement(db,"SELECT payload FROM library_books WHERE id=?"){stmt in
                try bindText(db,stmt,1,expected.id);return try readRecords(db,stmt,as:LibraryRecord.self).first
            }
            guard current==expected else{throw ReadingStateError.conflict}
            let exists=try statement(db,"SELECT 1 FROM library_chapters WHERE book_id=? AND url=?"){stmt in
                try bindText(db,stmt,1,expected.id);try bindText(db,stmt,2,url);return sqlite3_step(stmt)==SQLITE_ROW
            }
            guard exists else{throw ReadingStateError.conflict}
            let updated=try expected.updatingChapterEdit(url:url,edit:edit)
            try statement(db,"UPDATE library_books SET payload=? WHERE id=?"){stmt in
                try bindRecord(db,stmt,1,updated);try bindText(db,stmt,2,expected.id)
                guard sqlite3_step(stmt)==SQLITE_DONE,sqlite3_changes(db)==1 else{throw failure(db)}
            }
            return updated
        }}
    }
    public func setReaderPageAnimation(expected:LibraryRecord,value:String?)throws->LibraryRecord{
        try withDatabase{db in try transaction(db){
            let current=try statement(db,"SELECT payload FROM library_books WHERE id=?"){stmt in
                try bindText(db,stmt,1,expected.id);return try readRecords(db,stmt,as:LibraryRecord.self).first
            }
            guard current==expected else{throw ReadingStateError.conflict}
            let updated=try expected.updatingReaderPageAnimation(value)
            try statement(db,"UPDATE library_books SET payload=? WHERE id=?"){stmt in
                try bindRecord(db,stmt,1,updated);try bindText(db,stmt,2,expected.id)
                guard sqlite3_step(stmt)==SQLITE_DONE,sqlite3_changes(db)==1 else{throw failure(db)}
            }
            return updated
        }}
    }
    public func updateReading(expected:LibraryRecord,position:ReadingPosition?,bookmark:BookmarkChange?,completedChapter:ReadingPosition?=nil)throws->LibraryRecord{
        try withDatabase{db in
            try transaction(db){
                let current=try statement(db,"SELECT payload FROM library_books WHERE id=?"){stmt in
                    try bindText(db,stmt,1,expected.id)
                    return try readRecords(db,stmt,as:LibraryRecord.self).first
                }
                guard current==expected else{throw ReadingStateError.conflict}
                func verify(_ value:ReadingPosition)throws{
                    guard value.valid else{throw ReadingStateError.invalid}
                    let exists=try statement(db,"SELECT 1 FROM library_chapters WHERE book_id=? AND url=? AND ordinal=?"){stmt in
                        try bindText(db,stmt,1,expected.id);try bindText(db,stmt,2,value.chapterURL)
                        guard sqlite3_bind_int64(stmt,3,Int64(value.chapterIndex))==SQLITE_OK else{throw failure(db)}
                        return sqlite3_step(stmt)==SQLITE_ROW
                    }
                    guard exists else{throw ReadingStateError.conflict}
                }
                if let position{try verify(position)}
                if let completedChapter{try verify(completedChapter)}
                if case .add(let value)?=bookmark{try verify(value.position)}
                if case .addAnnotation(let value)?=bookmark{try verify(value.position)}
                let updated=try expected.updatingReading(position:position,bookmark:bookmark,completedChapter:completedChapter)
                try statement(db,"UPDATE library_books SET payload=? WHERE id=?"){stmt in
                    try bindRecord(db,stmt,1,updated);try bindText(db,stmt,2,expected.id)
                    guard sqlite3_step(stmt)==SQLITE_DONE,sqlite3_changes(db)==1 else{throw failure(db)}
                }
                return updated
            }
        }
    }
    // Constructed only from the exact SQLite payload after decoding and
    // comparing the entire job. Do not rely on a UUID alone after restore.
    public struct OfflineSnapshot: Sendable {
        fileprivate let job: OfflineJob
        fileprivate let encoded: Data
        fileprivate let selected: Set<String>
    }

    public func offlineSnapshot(for job: OfflineJob) throws -> OfflineSnapshot {
        try withDatabase { db in
            try statement(db,"SELECT payload FROM offline_jobs WHERE book_id=?") { stmt in
                try bindText(db,stmt,1,job.bookID)
                guard sqlite3_step(stmt) == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt,0) else {
                    throw ReadingStateError.conflict
                }
                let encoded = Data(bytes:bytes,count:Int(sqlite3_column_bytes(stmt,0)))
                guard try JSONDecoder().decode(OfflineJob.self,from:encoded) == job else { throw ReadingStateError.conflict }
                return OfflineSnapshot(job:job,encoded:encoded,selected:Set(job.urls))
            }
        }
    }

    private func verifyOfflineSnapshot(_ snapshot: OfflineSnapshot, in db: OpaquePointer) throws {
        try statement(db,"SELECT payload FROM offline_jobs WHERE book_id=?") { stmt in
            try bindText(db,stmt,1,snapshot.job.bookID)
            guard sqlite3_step(stmt) == SQLITE_ROW, let bytes = sqlite3_column_blob(stmt,0),
                  Int(sqlite3_column_bytes(stmt,0)) == snapshot.encoded.count,
                  snapshot.encoded.withUnsafeBytes({ (raw: UnsafeRawBufferPointer) in
                      guard let base = raw.baseAddress else { return false }
                      return memcmp(bytes,base,raw.count) == 0
                  }) else { throw ReadingStateError.conflict }
        }
    }

    public func verifyOfflineSnapshot(_ snapshot: OfflineSnapshot) throws {
        try withDatabase { db in try verifyOfflineSnapshot(snapshot,in:db) }
    }

    private func readOfflineJob(_ db:OpaquePointer,bookID:String)throws->OfflineJob?{
        try statement(db,"SELECT payload FROM offline_jobs WHERE book_id=?"){stmt in
            try bindText(db,stmt,1,bookID);return try readRecords(db,stmt,as:OfflineJob.self).first
        }
    }
    public func offlineJob(bookID:String)throws->OfflineJob?{
        try withDatabase{db in try readOfflineJob(db,bookID:bookID)}
    }
    public func offlineJobs()throws->[OfflineJob]{
        try withDatabase{db in try statement(db,"SELECT payload FROM offline_jobs ORDER BY book_id"){stmt in try readRecords(db,stmt,as:OfflineJob.self)}}
    }
    public func setOfflineJob(_ job:OfflineJob)throws{
        try setOfflineJob(job, expected:nil, compare:false)
    }
    public func replaceOfflineJob(_ job:OfflineJob, expected:OfflineJob?)throws{
        try setOfflineJob(job, expected:expected, compare:true)
    }
    public func cancelOfflineJob(_ job:OfflineJob)throws{
        try withDatabase { db in try transaction(db) {
            guard try readOfflineJob(db, bookID:job.bookID) == job else { throw ReadingStateError.conflict }
            try deleteOfflineJob(db,bookID:job.bookID)
        }}
    }
    private func setOfflineJob(_ job:OfflineJob, expected:OfflineJob?, compare:Bool)throws{
        guard job.batch?.isValid != false,!job.urls.isEmpty,job.urls.count<=OfflineJob.maximumChapters,Set(job.urls).count==job.urls.count,job.urls.allSatisfy({validKey($0) && $0.utf8.count<=8192}) else{throw StorageError("Invalid download selection")}
        try withDatabase{db in try transaction(db){
            try Task.checkCancellation()
            if compare, try readOfflineJob(db,bookID:job.bookID) != expected { throw ReadingStateError.conflict }
            let book=try statement(db,"SELECT payload FROM library_books WHERE id=?"){stmt in
                try bindText(db,stmt,1,job.bookID);return try readRecords(db,stmt,as:LibraryRecord.self).first
            }
            guard let book,!book.isLocalBook,book.isTextBook,book.origin==job.origin else{throw StorageError("Invalid download book")}
            let chapters=try statement(db,"SELECT payload FROM library_chapters WHERE book_id=?"){stmt in
                try bindText(db,stmt,1,job.bookID);return try readRecords(db,stmt,as:ChapterRecord.self)
            }
            guard Set(job.urls).isSubset(of:Set(chapters.filter{$0.fields["isVip"] != .bool(true) && $0.fields["isPay"] != .bool(true) && $0.fields["isVolume"] != .bool(true)}.map(\.url))) else{throw StorageError("Invalid or paid chapter")}
            try statement(db,"INSERT INTO offline_jobs(book_id,payload) VALUES(?,?) ON CONFLICT(book_id) DO UPDATE SET payload=excluded.payload"){stmt in
                try bindText(db,stmt,1,job.bookID);try bindRecord(db,stmt,2,job)
                guard sqlite3_step(stmt)==SQLITE_DONE else{throw failure(db)}
            }
        }}
    }
    /// Persist every eligible range before the first network request. A crash
    /// leaves either the previous queue or the whole new selection. No existing
    /// job is replaced. Decode one chapter at a time, even for a long shelf.
    public func enqueueOfflineBatch(books: [LibraryRecord], sources: [SourceDocument], entire: Bool) throws -> [OfflineJob] {
        guard !books.isEmpty, Set(books.map(\.id)).count == books.count else { throw ReadingStateError.invalid }
        var approved: [String:SourceDocument] = [:]
        for source in sources where source.kind == .book && source.enabled && source.bookType == .text {
            guard approved.updateValue(source,forKey:source.url) == nil else { throw ReadingStateError.conflict }
        }
        let batchID = UUID()
        return try withDatabase { db in
            try transaction(db) {
                var jobs: [OfflineJob] = []
                var digests: [String:String] = [:]
                var payloadBytes = 0
                for (order, initial) in books.enumerated() {
                    try Task.checkCancellation()
                    guard !initial.isLocalBook, initial.isTextBook, let origin = initial.origin,
                          let source = approved[origin], try readOfflineJob(db,bookID:initial.id) == nil else { continue }
                    let current = try statement(db,"SELECT payload FROM library_books WHERE id=?") { stmt in
                        try bindText(db,stmt,1,initial.id)
                        return try readRecords(db,stmt,as:LibraryRecord.self).first
                    }
                    guard let current, current.origin == origin, current.isTextBook, !current.isLocalBook else {
                        throw ReadingStateError.conflict
                    }
                    if digests[origin] == nil {
                        try validateScriptSource(db,sourceID:source.id,expected:source)
                        digests[origin] = BackupFormat.digest(try SourceCodec.encode([source]))
                    }
                    guard let digest = digests[origin] else { throw ReadingStateError.conflict }
                    let first = entire ? 0 : try offlineStart(db,book:current)
                    let urls = try offlineBatchURLs(db,bookID:current.id,first:first)
                    guard !urls.isEmpty else { continue }
                    let member = OfflineBatchMember(id:batchID,order:order,sourceDigest:digest)
                    let job = OfflineJob(bookID:current.id,origin:origin,urls:urls,batch:member)
                    payloadBytes += try JSONEncoder().encode(job).count
                    guard payloadBytes <= 32*1024*1024 else { throw ReadingStateError.limit }
                    try statement(db,"INSERT INTO offline_jobs(book_id,payload) VALUES(?,?)") { stmt in
                        try bindText(db,stmt,1,job.bookID)
                        try bindRecord(db,stmt,2,job)
                        guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure(db) }
                    }
                    jobs.append(job)
                }
                try Task.checkCancellation()
                return jobs
            }
        }
    }

    // A refresh can insert chapters ahead of the saved position. Resolve
    // its stable local key in the same transaction that creates the queue.
    // Only legacy books without a key may fall back to a numeric index.
    private func offlineStart(_ db:OpaquePointer,book:LibraryRecord) throws -> Int {
        guard let key=book.fields["readerChapterURL"]?.string,!key.isEmpty else {
            return max(0,book.chapterIndex)
        }
        return try statement(db,"SELECT ordinal FROM library_chapters WHERE book_id=? AND url=?") { stmt in
            try bindText(db,stmt,1,book.id)
            try bindText(db,stmt,2,key)
            guard sqlite3_step(stmt)==SQLITE_ROW,let ordinal=Int(exactly:sqlite3_column_int64(stmt,0)),ordinal>=0 else {
                throw ReadingStateError.conflict
            }
            return ordinal
        }
    }

    private func offlineBatchURLs(_ db:OpaquePointer, bookID:String, first:Int) throws -> [String] {
        try statement(db,"SELECT url,payload FROM library_chapters WHERE book_id=? AND ordinal>=? ORDER BY ordinal") { stmt in
            try bindText(db,stmt,1,bookID)
            guard sqlite3_bind_int64(stmt,2,Int64(first)) == SQLITE_OK else { throw failure(db) }
            let decoder = JSONDecoder()
            var urls: [String] = []
            var bytes = 0
            while true {
                try Task.checkCancellation()
                let rc = sqlite3_step(stmt)
                if rc == SQLITE_DONE { return urls }
                guard rc == SQLITE_ROW, let key = sqlite3_column_text(stmt,0), let raw = sqlite3_column_blob(stmt,1) else {
                    throw failure(db)
                }
                let item = try decoder.decode(ChapterRecord.self,from:Data(bytes:raw,count:Int(sqlite3_column_bytes(stmt,1))))
                guard item.bookURL == bookID, item.url == String(cString:key), validKey(item.url) else { throw ReadingStateError.conflict }
                if item.fields["isVip"] == .bool(true) || item.fields["isPay"] == .bool(true) || item.fields["isVolume"] == .bool(true) { continue }
                bytes += item.url.utf8.count
                guard urls.count < OfflineJob.maximumChapters, item.url.utf8.count <= 8192, bytes <= 32*1024*1024 else {
                    throw ReadingStateError.limit
                }
                urls.append(item.url)
            }
        }
    }

    /// Only cancel the exact batch members shown in the confirmation. Changes
    /// made by another scene, restore or range replacement roll back the lot.
    public func cancelOfflineBatch(_ jobs: [OfflineJob]) throws {
        guard !jobs.isEmpty, jobs.allSatisfy({ $0.batch != nil }) else { throw ReadingStateError.invalid }
        try withDatabase { db in
            try transaction(db) {
                for job in jobs {
                    try Task.checkCancellation()
                    guard try readOfflineJob(db,bookID:job.bookID) == job else { throw ReadingStateError.conflict }
                    try deleteOfflineJob(db,bookID:job.bookID)
                }
                try Task.checkCancellation()
            }
        }
    }

    private func deleteOfflineJob(_ db:OpaquePointer, bookID:String) throws {
        try statement(db,"DELETE FROM offline_jobs WHERE book_id=?") { stmt in
            try bindText(db,stmt,1,bookID)
            guard sqlite3_step(stmt) == SQLITE_DONE, sqlite3_changes(db) == 1 else { throw ReadingStateError.conflict }
        }
    }

    /// A progress callback alone cannot prove that the selection is durable.
    public func finishOfflineJob(_ job:OfflineJob) throws -> Bool {
        try withDatabase { db in
            try transaction(db) {
                try Task.checkCancellation()
                guard try readOfflineJob(db,bookID:job.bookID) == job else { throw ReadingStateError.conflict }
                let saved = try offlineURLs(db,bookID:job.bookID)
                guard saved.isSuperset(of:job.urls) else { return false }
                try deleteOfflineJob(db,bookID:job.bookID)
                try Task.checkCancellation()
                return true
            }
        }
    }

    public func offlineCounts() throws -> (total:[String:Int],saved:[String:Int]) {
        try withDatabase { db in
            try statement(db,"""
            SELECT c.book_id, COUNT(*), COUNT(d.url)
            FROM library_chapters AS c LEFT JOIN offline_chapters AS d
            ON c.book_id=d.book_id AND c.url=d.url GROUP BY c.book_id
            """) { stmt in
                var total = [String:Int](), saved = [String:Int]()
                while true {
                    try Task.checkCancellation()
                    let rc = sqlite3_step(stmt)
                    if rc == SQLITE_DONE { return (total,saved) }
                    guard rc == SQLITE_ROW, let raw = sqlite3_column_text(stmt,0) else { throw failure(db) }
                    let id = String(cString:raw)
                    total[id] = Int(sqlite3_column_int64(stmt,1))
                    saved[id] = Int(sqlite3_column_int64(stmt,2))
                }
            }
        }
    }

    /// Count only the saved URLs that belong to the queued range. At most
    /// one book's URL set is materialized at a time, off the UI thread.
    public func savedInRanges(_ jobs:[OfflineJob]) throws -> [UUID:Int] {
        try withDatabase { db in
            var counts:[UUID:Int]=[:]
            for job in jobs {
                try Task.checkCancellation()
                let saved=try offlineURLs(db,bookID:job.bookID)
                counts[job.id]=job.urls.reduce(0) { $0 + (saved.contains($1) ? 1:0) }
            }
            return counts
        }
    }

    public func offlineURLs(bookID:String)throws->Set<String>{
        try withDatabase { db in try offlineURLs(db,bookID:bookID) }
    }
    private func offlineURLs(_ db:OpaquePointer,bookID:String)throws->Set<String>{
        try statement(db,"SELECT url FROM offline_chapters WHERE book_id=?"){stmt in
            try bindText(db,stmt,1,bookID)
            var result=Set<String>()
            while true{
                let rc=sqlite3_step(stmt)
                if rc==SQLITE_DONE{return result}
                guard rc==SQLITE_ROW,let raw=sqlite3_column_text(stmt,0) else{throw failure(db)}
                result.insert(String(cString:raw))
            }
        }
    }
    public func offlineChapter(bookID:String,url:String)throws->OfflineChapter?{
        try withDatabase{db in try statement(db,"SELECT payload FROM offline_chapters WHERE book_id=? AND url=?"){stmt in
            try bindText(db,stmt,1,bookID);try bindText(db,stmt,2,url)
            return try readRecords(db,stmt,as:OfflineChapter.self).first
        }}
    }
    public func saveOffline(_ value:OfflineChapter,chapter:ChapterRecord,job:OfflineJob,expectedSource:SourceDocument?=nil,snapshot:OfflineSnapshot?=nil)throws{
        if let snapshot, snapshot.job != job { throw ReadingStateError.conflict }
        guard chapter.bookURL==job.bookID,snapshot?.selected.contains(chapter.url) ?? job.urls.contains(chapter.url),chapter.fields["isVolume"] != .bool(true),
              chapter.fields["isVip"] != .bool(true),chapter.fields["isPay"] != .bool(true),!value.text.isEmpty,value.text.utf8.count<=512*1024,value.title.utf8.count<=8192 else{throw StorageError("Invalid offline content")}
        try withDatabase{db in try transaction(db){
            try Task.checkCancellation()
            if let snapshot { try verifyOfflineSnapshot(snapshot,in:db) }
            else if try readOfflineJob(db,bookID:job.bookID) != job { throw ReadingStateError.conflict }
            if let expectedSource{
                guard expectedSource.url==job.origin else{throw ReadingStateError.conflict}
                try validateScriptSource(db,sourceID:expectedSource.id,expected:expectedSource)
            }
            let current=try statement(db,"SELECT payload FROM library_chapters WHERE book_id=? AND url=?"){stmt in
                try bindText(db,stmt,1,job.bookID);try bindText(db,stmt,2,chapter.url)
                return try readRecords(db,stmt,as:ChapterRecord.self).first
            }
            guard current==chapter else{throw ReadingStateError.conflict}
            let used = try offlineBytesInTransaction(db)
            let size=try JSONEncoder().encode(value).count
            guard used <= 256*1024*1024 - Int64(size) else{throw StorageError("Offline storage limit")}
            try statement(db,"INSERT INTO offline_chapters(book_id,url,payload) VALUES(?,?,?) ON CONFLICT(book_id,url) DO NOTHING"){stmt in
                try bindText(db,stmt,1,job.bookID);try bindText(db,stmt,2,chapter.url);try bindRecord(db,stmt,3,value)
                guard sqlite3_step(stmt)==SQLITE_DONE else{throw failure(db)}
            }
            try Task.checkCancellation()
        }}
    }
    // Before the first use on an older database, count existing payloads once.
    // The triggers and the initial count are installed in one write transaction.
    // They cover cascades, backup restores and directory replacement as well.
    private func offlineBytesInTransaction(_ db:OpaquePointer) throws -> Int64 {
        let amount: Int64? = try statement(db,"SELECT value FROM metadata WHERE key='offline_bytes_v1'") { stmt in
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_DONE { return nil }
            guard rc == SQLITE_ROW, let raw = sqlite3_column_text(stmt,0),
                  let value = Int64(String(cString:raw)), value >= 0 else { throw failure(db) }
            return value
        }
        if let amount { return amount }
        try execute(db, """
        CREATE TRIGGER IF NOT EXISTS offline_bytes_insert AFTER INSERT ON offline_chapters
        BEGIN UPDATE metadata SET value=value+length(NEW.payload) WHERE key='offline_bytes_v1'; END;
        CREATE TRIGGER IF NOT EXISTS offline_bytes_delete AFTER DELETE ON offline_chapters
        BEGIN UPDATE metadata SET value=value-length(OLD.payload) WHERE key='offline_bytes_v1'; END;
        CREATE TRIGGER IF NOT EXISTS offline_bytes_update AFTER UPDATE OF payload ON offline_chapters
        BEGIN UPDATE metadata SET value=value-length(OLD.payload)+length(NEW.payload) WHERE key='offline_bytes_v1'; END;
        INSERT INTO metadata(key,value) SELECT 'offline_bytes_v1',COALESCE(SUM(length(payload)),0) FROM offline_chapters;
        """)
        return try statement(db,"SELECT value FROM metadata WHERE key='offline_bytes_v1'") { stmt in
            guard sqlite3_step(stmt) == SQLITE_ROW else { throw failure(db) }
            return sqlite3_column_int64(stmt,0)
        }
    }

    func offlinePayloadBytes() throws -> Int64 {
        try withDatabase { db in try transaction(db) { try offlineBytesInTransaction(db) } }
    }

    /// Serialize a durable offline commit against revocation and source edits.
    public func saveAuthorizedOffline(_ value:OfflineChapter,chapter:ChapterRecord,job:OfflineJob,source:SourceDocument,lease:SourceAuthorizationLease,capability:SourceAuthorizationCapability = .page,snapshot:OfflineSnapshot?=nil)throws{
        guard source.kind == .book,source.enabled,source.url==job.origin,lease.sourceKey==source.id,capability == .page || capability == .script,let url=URL(string:source.url),lease.allows(SourceRequest(url:url),capability:capability) else{throw NetworkError.authorizationDenied}
        try lease.withAuthorizedCommit(capability:capability){
            try saveOffline(value,chapter:chapter,job:job,expectedSource:source,snapshot:snapshot)
        }
    }
    public func clearOffline(bookID:String,removeContent:Bool)throws{
        try withDatabase{db in try transaction(db){
            for table in removeContent ? ["offline_jobs","offline_chapters"]:["offline_jobs"]{
                try statement(db,"DELETE FROM \(table) WHERE book_id=?"){stmt in
                    try bindText(db,stmt,1,bookID);guard sqlite3_step(stmt)==SQLITE_DONE else{throw failure(db)}
                }
            }
        }}
    }
    public func editShelf(bookID:String,title:String,author:String,group:String)throws{
        try editShelf(bookID:bookID,title:title,author:author,groups:[group])
    }
    public func editShelf(bookID:String,title:String,author:String,groups:[String])throws{
        let title=title.trimmingCharacters(in:.whitespacesAndNewlines)
        guard !title.isEmpty,title.utf8.count<=1024,author.utf8.count<=1024 else{throw StorageError("Invalid shelf metadata")}
        let groups=try ShelfQuery.validatedGroups(groups)
        try withDatabase{db in try transaction(db){
            let current=try statement(db,"SELECT payload FROM library_books WHERE id=?"){stmt in
                try bindText(db,stmt,1,bookID);return try readRecords(db,stmt,as:LibraryRecord.self).first
            }
            guard let current else{throw ReadingStateError.conflict}
            var fields=try ShelfQuery.updatingGroups(current,groups:groups,change:.replace).fields
            // Keep source identity/title untouched for online matching.
            if current.isLocalBook{fields["name"] = .string(title);fields["author"] = .string(author)}
            try statement(db,"UPDATE library_books SET payload=? WHERE id=?"){stmt in
                try bindRecord(db,stmt,1,LibraryRecord(fields:fields));try bindText(db,stmt,2,bookID)
                guard sqlite3_step(stmt)==SQLITE_DONE,sqlite3_changes(db)==1 else{throw failure(db)}
            }
        }}
    }
    /// Store the reader's chosen cover independently of the source's metadata.
    public func setShelfCover(bookID:String,url:String?)throws{
        if let url{
            guard url.utf8.count<=8192,let address=URL(string:url),HTTPSOrigin(address) != nil else{throw StorageError("Invalid cover address")}
        }
        try withDatabase{db in try transaction(db){
            let current=try statement(db,"SELECT payload FROM library_books WHERE id=?"){stmt in
                try bindText(db,stmt,1,bookID);return try readRecords(db,stmt,as:LibraryRecord.self).first
            }
            guard let current,!current.isLocalBook else{throw ReadingStateError.conflict}
            var fields=current.fields
            fields["readerCoverOverride"]=url.map{.string($0)}
            try statement(db,"UPDATE library_books SET payload=? WHERE id=?"){stmt in
                try bindRecord(db,stmt,1,LibraryRecord(fields:fields));try bindText(db,stmt,2,bookID)
                guard sqlite3_step(stmt)==SQLITE_DONE,sqlite3_changes(db)==1 else{throw failure(db)}
            }
        }}
    }
    /// Apply one group to all selected records in a single transaction.
    /// Keep titles, sources, progress and every unknown field intact.
    public func moveShelf(ids:Set<String>,group:String)throws{
        try changeShelfGroups(ids:ids,groups:[group],change:.replace)
    }
    public func changeShelfGroups(ids:Set<String>,groups:[String],change:ShelfGroupChange,expectedGroups:[String:[String]]?=nil)throws{
        guard !ids.isEmpty,ids.count<=4096 else{throw StorageError("Invalid shelf group selection")}
        let groups=try ShelfQuery.validatedGroups(groups)
        try withDatabase{db in try transaction(db){
            for id in ids.sorted(){
                let current=try statement(db,"SELECT payload FROM library_books WHERE id=?"){stmt in
                    try bindText(db,stmt,1,id);return try readRecords(db,stmt,as:LibraryRecord.self).first
                }
                guard let current else{throw ReadingStateError.conflict}
                if let expectedGroups,expectedGroups[id] != current.shelfGroups{throw ReadingStateError.conflict}
                let fields=try ShelfQuery.updatingGroups(current,groups:groups,change:change).fields
                try statement(db,"UPDATE library_books SET payload=? WHERE id=?"){stmt in
                    try bindRecord(db,stmt,1,LibraryRecord(fields:fields));try bindText(db,stmt,2,id)
                    guard sqlite3_step(stmt)==SQLITE_DONE,sqlite3_changes(db)==1 else{throw failure(db)}
                }
            }
        }}
    }
    /// Merge Android group memberships for exact existing book URLs.
    /// All matching records are updated atomically; missing books are not imported.
    public func mergeOriginalShelfGroups(_ plan:OriginalShelfGroupImportPlan,expected:[LibraryRecord])throws->Int{
        guard expected.count<=4096,Set(expected.map(\.id)).count==expected.count else{throw StorageError("Invalid shelf snapshot")}
        let selected=expected.filter{!(plan.memberships[$0.id] ?? []).isEmpty}
        return try withDatabase{db in try transaction(db){
            for old in selected{
                let current=try statement(db,"SELECT payload FROM library_books WHERE id=?"){stmt in
                    try bindText(db,stmt,1,old.id);return try readRecords(db,stmt,as:LibraryRecord.self).first
                }
                guard let current,current.shelfGroups==old.shelfGroups else{throw ReadingStateError.conflict}
                let groups=try ShelfQuery.validatedGroups(plan.memberships[old.id] ?? [])
                let updated=try ShelfQuery.updatingGroups(current,groups:groups,change:.add)
                try statement(db,"UPDATE library_books SET payload=? WHERE id=?"){stmt in
                    try bindRecord(db,stmt,1,updated);try bindText(db,stmt,2,old.id)
                    guard sqlite3_step(stmt)==SQLITE_DONE,sqlite3_changes(db)==1 else{throw failure(db)}
                }
            }
            return selected.count
        }}
    }
    /// Update only global order, checking the snapshot inside the transaction.
    public func reorderShelf(expected:[LibraryRecord],orderedIDs:[String])throws{
        guard !orderedIDs.isEmpty,orderedIDs.count<=4096,
              expected.count==orderedIDs.count,Set(orderedIDs).count==orderedIDs.count,
              Set(expected.map(\.id))==Set(orderedIDs) else{throw StorageError("Invalid shelf order")}
        let baseline=Dictionary(uniqueKeysWithValues:expected.map{($0.id,$0)})
        try withDatabase{db in try transaction(db){
            let current=try statement(db,"SELECT payload FROM library_books"){stmt in try readRecords(db,stmt,as:LibraryRecord.self)}
            guard current.count==expected.count,Set(current.map(\.id))==Set(orderedIDs),
                  current.allSatisfy({$0.fields["order"]==baseline[$0.id]?.fields["order"]}) else{throw ReadingStateError.conflict}
            let records=Dictionary(uniqueKeysWithValues:current.map{($0.id,$0)})
            for (index,id) in orderedIDs.enumerated(){
                guard let book=records[id] else{throw ReadingStateError.conflict}
                var fields=book.fields
                fields["order"] = .integer(Int64(index))
                try statement(db,"UPDATE library_books SET payload=? WHERE id=?"){stmt in
                    try bindRecord(db,stmt,1,LibraryRecord(fields:fields));try bindText(db,stmt,2,id)
                    guard sqlite3_step(stmt)==SQLITE_DONE,sqlite3_changes(db)==1 else{throw failure(db)}
                }
            }
        }}
    }
    public func setShelfCanUpdate(ids:Set<String>,enabled:Bool)throws{
        guard !ids.isEmpty,ids.count<=4096 else{throw StorageError("Invalid shelf selection")}
        try withDatabase{db in try transaction(db){
            for id in ids.sorted(){
                let current=try statement(db,"SELECT payload FROM library_books WHERE id=?"){stmt in
                    try bindText(db,stmt,1,id);return try readRecords(db,stmt,as:LibraryRecord.self).first
                }
                guard let current else{throw ReadingStateError.conflict}
                var fields=current.fields;fields["canUpdate"] = .bool(enabled)
                try statement(db,"UPDATE library_books SET payload=? WHERE id=?"){stmt in
                    try bindRecord(db,stmt,1,LibraryRecord(fields:fields));try bindText(db,stmt,2,id)
                    guard sqlite3_step(stmt)==SQLITE_DONE,sqlite3_changes(db)==1 else{throw failure(db)}
                }
            }
        }}
    }
    public func renameShelfGroup(_ old:String,to new:String?)throws{
        guard !old.isEmpty else{throw StorageError("Invalid shelf group")}
        let target=try ShelfQuery.validatedGroups(new.map{[$0]} ?? [])
        try withDatabase{db in try transaction(db){
            let books=try statement(db,"SELECT payload FROM library_books"){stmt in try readRecords(db,stmt,as:LibraryRecord.self)}
            for book in books where book.shelfGroups.contains(old){
                let groups=book.shelfGroups.flatMap{$0==old ? target:[$0]}
                let updated=try ShelfQuery.updatingGroups(book,groups:groups,change:.replace)
                try statement(db,"UPDATE library_books SET payload=? WHERE id=?"){stmt in
                    try bindRecord(db,stmt,1,updated);try bindText(db,stmt,2,book.id)
                    guard sqlite3_step(stmt)==SQLITE_DONE,sqlite3_changes(db)==1 else{throw failure(db)}
                }
            }
        }}
    }
    public func deleteShelf(ids:Set<String>)throws{
        guard !ids.isEmpty else{return}
        try withDatabase{db in try transaction(db){
            try seedReadingHistory(db)
            for id in ids{
                try statement(db,"DELETE FROM library_books WHERE id=?"){stmt in
                    try bindText(db,stmt,1,id)
                    guard sqlite3_step(stmt)==SQLITE_DONE,sqlite3_changes(db)==1 else{throw ReadingStateError.conflict}
                }
            }
        }}
    }
    private func feedSourceIDs(_ db:OpaquePointer)throws->[String]{
        try statement(db,"SELECT source_id FROM rss_articles UNION SELECT source_id FROM rss_saved_favorites ORDER BY source_id"){stmt in
            var ids:[String]=[]
            while true{
                let rc=sqlite3_step(stmt)
                if rc==SQLITE_DONE{return ids}
                guard rc==SQLITE_ROW,let raw=sqlite3_column_text(stmt,0) else{throw failure(db)}
                ids.append(String(cString:raw))
            }
        }
    }
    private func feedRows(_ db:OpaquePointer,sourceID:String)throws->[FeedArticle]{
        func rows(_ table:BackupTable)throws->[FeedArticle]{
            try statement(db,"SELECT payload FROM \(table.rawValue) WHERE source_id=?"){stmt in
                try bindText(db,stmt,1,sourceID)
                return try readRecords(db,stmt,as:[FeedArticle].self).first ?? []
            }
        }
        let cached=try rows(.rss_articles),saved=try rows(.rss_saved_favorites)
        let ids=Set(cached.map(\.id))
        return cached+saved.filter{!ids.contains($0.id)}
    }
    private func removeFeedRow(_ db:OpaquePointer,table:BackupTable,sourceID:String)throws{
        try statement(db,"DELETE FROM \(table.rawValue) WHERE source_id=?"){stmt in
            try bindText(db,stmt,1,sourceID);guard sqlite3_step(stmt)==SQLITE_DONE else{throw failure(db)}
        }
    }
    /// Archive only favorites when the source is removed. Reattach them by
    /// source identity on the next write, keeping existing feed list ordering.
    private func detachFeedFavorites(_ db:OpaquePointer,sourceID:String)throws{
        let favorites=try feedRows(db,sourceID:sourceID).filter(\.favorite)
        try removeFeedRow(db,table:.rss_articles,sourceID:sourceID)
        try writeFeed(db,sourceID:sourceID,articles:favorites,detached:true)
    }
    private func writeFeed(_ db:OpaquePointer,sourceID:String,articles:[FeedArticle],detached:Bool=false)throws{
        let active=detached ? false:try statement(db,"SELECT 1 FROM sources WHERE id=?"){stmt in
            try bindText(db,stmt,1,sourceID)
            let rc=sqlite3_step(stmt);guard rc==SQLITE_ROW || rc==SQLITE_DONE else{throw failure(db)}
            return rc==SQLITE_ROW
        }
        let rows=active ? articles:articles.filter(\.favorite)
        let target:BackupTable=active ? .rss_articles:.rss_saved_favorites
        let other:BackupTable=active ? .rss_saved_favorites:.rss_articles
        guard rows.count<=400,rows.filter(\.favorite).count<=200,rows.allSatisfy({$0.valid && $0.sourceID==sourceID}),Set(rows.map(\.id)).count==rows.count else{throw StorageError("RSS storage limit")}
        let size=try JSONEncoder().encode(rows).count
        var used:Int64=0
        for table in [BackupTable.rss_articles,.rss_saved_favorites]{
            used+=try statement(db,"SELECT COALESCE(SUM(length(payload)),0) FROM \(table.rawValue) WHERE source_id<>?"){stmt in
                try bindText(db,stmt,1,sourceID)
                guard sqlite3_step(stmt)==SQLITE_ROW else{throw failure(db)}
                return sqlite3_column_int64(stmt,0)
            }
        }
        guard size<=8*1024*1024,used+Int64(size)<=32*1024*1024 else{throw StorageError("RSS storage limit")}
        try removeFeedRow(db,table:other,sourceID:sourceID)
        if rows.isEmpty{try removeFeedRow(db,table:target,sourceID:sourceID);return}
        try statement(db,"INSERT INTO \(target.rawValue)(source_id,payload) VALUES(?,?) ON CONFLICT(source_id) DO UPDATE SET payload=excluded.payload"){stmt in
            try bindText(db,stmt,1,sourceID);try bindRecord(db,stmt,2,rows)
            guard sqlite3_step(stmt)==SQLITE_DONE else{throw failure(db)}
        }
    }
    public func feedArticles()throws->[FeedArticle]{
        try withDatabase{db in try transaction(db){
            try feedSourceIDs(db).flatMap{try feedRows(db,sourceID:$0)}
        }}
    }
    public func mergeFeed(expected:SourceDocument,incoming:[FeedArticle],categoryID:String?=nil)throws{
        guard expected.kind == .rss,expected.enabled,incoming.count<=200,
              incoming.allSatisfy({$0.sourceID==expected.id && $0.valid && $0.belongs(to:categoryID)}),Set(incoming.map(\.id)).count==incoming.count else{throw StorageError("Invalid RSS articles")}
        try withDatabase{db in try transaction(db){
            try Task.checkCancellation()
            guard try read(db).contains(expected) else{throw SourceEditError.conflict}
            let old=try feedRows(db,sourceID:expected.id)
            let lookup=Dictionary(uniqueKeysWithValues:old.map{($0.id,$0)})
            var merged=incoming.map{article -> FeedArticle in
                var item=article
                if let prior=lookup[item.id]{
                    item.isRead=prior.isRead;item.favorite=prior.favorite;item.favoriteGroup=prior.favoriteGroup
                    if item.link==prior.link{item.detailBody=prior.detailBody}
                    let memberships=Set((item.categoryIDs ?? [])+(prior.categoryIDs ?? []))
                    if !memberships.isEmpty{item.categoryIDs=memberships.sorted()}
                }
                return item
            }
            let ids=Set(merged.map(\.id))
            for var item in old where !ids.contains(item.id){
                if let categoryID,!categoryID.isEmpty{item.categoryIDs=item.categoryIDs?.filter{$0 != categoryID}}
                if item.favorite || !(item.categoryIDs?.isEmpty ?? true) || (categoryID != nil && !item.belongs(to:categoryID) && lookup[item.id]?.categoryIDs == nil){merged.append(item)}
            }
            guard merged.count<=400,merged.allSatisfy(\.valid) else{throw StorageError("RSS favorite limit")}
            try writeFeed(db,sourceID:expected.id,articles:merged)
        }}
    }
    public func saveFeedBody(expected:SourceDocument,id:String,link:String?,body:String)throws->FeedArticle{
        guard expected.kind == .rss,expected.enabled,!body.isEmpty,body.utf8.count<=64*1024 else{throw StorageError("Invalid RSS body")}
        return try withDatabase{db in try transaction(db){
            try Task.checkCancellation();guard try read(db).contains(expected) else{throw SourceEditError.conflict}
            var articles=try feedRows(db,sourceID:expected.id)
            guard let index=articles.firstIndex(where:{$0.id==id && $0.link==link}) else{throw SourceEditError.missing}
            articles[index].detailBody=body
            guard articles[index].valid else{throw StorageError("Invalid RSS body")}
            try writeFeed(db,sourceID:expected.id,articles:articles);return articles[index]
        }}
    }
    public func setFeedState(sourceID:String,id:String,read:Bool?,favorite:Bool?)throws{
        try withDatabase{db in try transaction(db){
            var articles=try feedRows(db,sourceID:sourceID)
            guard let i=articles.firstIndex(where:{$0.id==id}) else{throw SourceEditError.missing}
            if let read{articles[i].isRead=read}
            if let favorite{articles[i].favorite=favorite;if !favorite{articles[i].favoriteGroup=nil}}
            guard articles.filter(\.favorite).count<=200 else{throw StorageError("RSS favorite limit")}
            try writeFeed(db,sourceID:sourceID,articles:articles)
        }}
    }
    public func moveFeedFavorite(sourceID:String,id:String,group:String)throws{
        let name=group.trimmingCharacters(in:.whitespacesAndNewlines)
        guard FeedArticle.validFavoriteGroup(name) else{throw StorageError("Invalid RSS favorite group")}
        try withDatabase{db in try transaction(db){
            var items=try feedRows(db,sourceID:sourceID)
            guard let index=items.firstIndex(where:{$0.id==id && $0.favorite}) else{throw SourceEditError.missing}
            items[index].favoriteGroup=name;try writeFeed(db,sourceID:sourceID,articles:items)
        }}
    }
    public func clearFeedFavoriteGroup(_ group:String?)throws{
        try withDatabase{db in try transaction(db){
            for sourceID in try feedSourceIDs(db){try Task.checkCancellation()
                var items=try feedRows(db,sourceID:sourceID)
                for i in items.indices where items[i].favorite && (group==nil || items[i].resolvedFavoriteGroup==group){items[i].favorite=false;items[i].favoriteGroup=nil}
                try writeFeed(db,sourceID:sourceID,articles:items)
            }
        }}
    }
    public func clearFeedFavorites(sourceIDs:Set<String>)throws{
        guard sourceIDs.count<=4096 else{throw StorageError("RSS source limit")}
        try withDatabase{db in try transaction(db){
            for id in sourceIDs{var articles=try feedRows(db,sourceID:id);for i in articles.indices{articles[i].favorite=false;articles[i].favoriteGroup=nil};try writeFeed(db,sourceID:id,articles:articles)}
        }}
    }
    public func clearFeed(sourceID:String,keepFavorites:Bool=true)throws{
        try withDatabase{db in try transaction(db){
            let articles=try feedRows(db,sourceID:sourceID)
            if keepFavorites,!articles.filter(\.favorite).isEmpty{
                try writeFeed(db,sourceID:sourceID,articles:articles.filter(\.favorite))
            }else{
                try writeFeed(db,sourceID:sourceID,articles:[])
            }
        }}
    }
    private func seedReadingHistory(_ db:OpaquePointer)throws{
        let seeded=try statement(db,"SELECT 1 FROM metadata WHERE key='reader_history_v1'"){sqlite3_step($0)==SQLITE_ROW}
        guard !seeded else{return}
        let books=try statement(db,"SELECT payload FROM library_books"){try readRecords(db,$0,as:LibraryRecord.self)}
        try fillMissingReadingHistory(db,books:books)
        try execute(db,"INSERT INTO metadata(key,value) VALUES('reader_history_v1','done')")
    }
    /// Legacy backups contain positions, but no measured totals. Add missing
    /// recent-book records without replacing activity already kept on device.
    private func fillMissingReadingHistory(_ db:OpaquePointer,books:[LibraryRecord])throws{
        for book in books{
            try Task.checkCancellation()
            guard let position=book.readingPosition else{continue}
            let milliseconds=book.fields["durChapterTime"]?.int ?? 0
            guard milliseconds>0 else{continue}
            let entry=ReaderHistoryEntry(id:book.id,title:book.title,author:book.author,chapter:position.chapterTitle,lastRead:Date(timeIntervalSince1970:Double(milliseconds)/1000),seconds:0)
            try statement(db,"INSERT OR IGNORE INTO reader_history(id,payload) VALUES(?,?)"){stmt in
                try bindText(db,stmt,1,entry.id);try bindRecord(db,stmt,2,entry)
                guard sqlite3_step(stmt)==SQLITE_DONE else{throw failure(db)}
            }
        }
    }
    private func putReadingHistory(_ db:OpaquePointer,_ entry:ReaderHistoryEntry)throws{
        try statement(db,"INSERT OR REPLACE INTO reader_history(id,payload) VALUES(?,?)"){stmt in
            try bindText(db,stmt,1,entry.id);try bindRecord(db,stmt,2,entry)
            guard sqlite3_step(stmt)==SQLITE_DONE else{throw failure(db)}
        }
    }
    public func readingHistory()throws->[ReaderHistoryEntry]{
        try withDatabase{db in try transaction(db){
            try seedReadingHistory(db)
            return try statement(db,"SELECT payload FROM reader_history"){try readRecords(db,$0,as:ReaderHistoryEntry.self)}
        }}
    }
    public func recordReadingHistory(bookID:String,chapter:String,seconds:Int,now:Date=Date(),calendar:Calendar = .current)throws{
        guard (0...60).contains(seconds),chapter.utf8.count<=8192,now.timeIntervalSince1970.isFinite else{throw ReadingStateError.invalid}
        try withDatabase{db in try transaction(db){
            try seedReadingHistory(db)
            guard let book=try statement(db,"SELECT payload FROM library_books WHERE id=?",{stmt in
                try bindText(db,stmt,1,bookID);return try readRecords(db,stmt,as:LibraryRecord.self).first
            }) else{return}
            let old=try statement(db,"SELECT payload FROM reader_history WHERE id=?"){stmt in
                try bindText(db,stmt,1,bookID);return try readRecords(db,stmt,as:ReaderHistoryEntry.self).first
            }
            let duration=min(1_000_000_000,max(0,old?.seconds ?? 0)+seconds)
            try putReadingHistory(db,ReaderHistoryEntry(id:bookID,title:book.title,author:book.author,chapter:chapter,lastRead:now,seconds:duration))
            try putActivity(db,book:book,kind:.reading,seconds:seconds,now:now,calendar:calendar)
        }}
    }
    public func readingActivity()throws->[ReaderActivityEntry]{
        try withDatabase{db in try statement(db,"SELECT payload FROM reader_activity"){try readRecords(db,$0,as:ReaderActivityEntry.self)}}
    }
    public func recordListeningHistory(bookID:String,chapter:String,seconds:Int,now:Date=Date(),calendar:Calendar = .current)throws{
        guard (0...60).contains(seconds),chapter.utf8.count<=8192,now.timeIntervalSince1970.isFinite else{throw ReadingStateError.invalid}
        try withDatabase{db in try transaction(db){
            try seedReadingHistory(db)
            guard let book=try statement(db,"SELECT payload FROM library_books WHERE id=?",{stmt in
                try bindText(db,stmt,1,bookID);return try readRecords(db,stmt,as:LibraryRecord.self).first
            }) else{return}
            let old=try statement(db,"SELECT payload FROM reader_history WHERE id=?"){stmt in
                try bindText(db,stmt,1,bookID);return try readRecords(db,stmt,as:ReaderHistoryEntry.self).first
            }
            try putReadingHistory(db,ReaderHistoryEntry(id:bookID,title:book.title,author:book.author,chapter:chapter,lastRead:now,seconds:old?.seconds ?? 0))
            try putActivity(db,book:book,kind:.listening,seconds:seconds,now:now,calendar:calendar)
        }}
    }
    private func putActivity(_ db:OpaquePointer,book:LibraryRecord,kind:ReaderActivityKind,seconds:Int,now:Date,calendar:Calendar)throws{
        for (day,duration) in ReaderActivityCalendar.split(seconds:seconds,endingAt:now,calendar:calendar){
            let id=day+":"+kind.rawValue+":"+book.id
            let old=try statement(db,"SELECT payload FROM reader_activity WHERE id=?"){stmt in
                try bindText(db,stmt,1,id);return try readRecords(db,stmt,as:ReaderActivityEntry.self).first
            }
            let value=ReaderActivityEntry(bookID:book.id,title:book.title,author:book.author,day:day,kind:kind,
                seconds:min(1_000_000_000,max(0,old?.seconds ?? 0)+duration),lastRead:now)
            try statement(db,"INSERT OR REPLACE INTO reader_activity(id,payload) VALUES(?,?)"){stmt in
                try bindText(db,stmt,1,id);try bindRecord(db,stmt,2,value)
                guard sqlite3_step(stmt)==SQLITE_DONE else{throw failure(db)}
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
    public func replaceChapters(bookID: String, chapters: [ChapterRecord],expected:LibraryRecord?=nil,refreshed:LibraryRecord?=nil,preserveOfflineJob:Bool=false,expectedSource:SourceDocument?=nil) throws {
        // The online TOC refresh must never cascade-delete imported local text.
        guard !bookID.hasPrefix("reader-local://"),validKey(bookID), chapters.allSatisfy({ $0.bookURL == bookID && validKey($0.url) && $0.index >= 0 }),
              Set(chapters.map(\.url)).count == chapters.count, Set(chapters.map(\.index)).count == chapters.count else {
            throw StorageError("Invalid or duplicate chapter identity")
        }
        if let refreshed{
            guard let expected,expected.id==bookID,refreshed.id==bookID,expected.origin==refreshed.origin,!chapters.isEmpty else{throw ReadingStateError.conflict}
        }
        try withDatabase { db in
            try transaction(db) {
                let current=try statement(db,"SELECT payload FROM library_books WHERE id=?"){stmt in
                    try bindText(db,stmt,1,bookID);return try readRecords(db,stmt,as:LibraryRecord.self).first
                }
                guard let current else{throw StorageError("Book not found")}
                if let expectedSource{guard expectedSource.enabled,expectedSource.url==current.origin,try read(db).contains(expectedSource) else{throw SourceEditError.conflict}}
                if let expected,expected != current{throw ReadingStateError.conflict}
                if preserveOfflineJob{
                    guard try readOfflineJob(db,bookID:bookID)==nil else{throw ReadingStateError.conflict}
                }
                // Retain only downloads whose chapter definition is unchanged.
                // Ordinal changes alone do not change the chapter text identity.
                let old=try statement(db,"SELECT payload FROM library_chapters WHERE book_id=?"){stmt in
                    try bindText(db,stmt,1,bookID);return try readRecords(db,stmt,as:ChapterRecord.self)
                }
                if refreshed != nil, let anchor = current.readingPosition,
                   !chapters.contains(where: { $0.url == anchor.chapterURL }) {
                    throw ReadingStateError.conflict
                }
                let prior=Dictionary(uniqueKeysWithValues:old.map{($0.url,$0)})
                func comparable(_ chapter:ChapterRecord)->[String:JSONValue]{
                    var fields=chapter.fields;fields.removeValue(forKey:"index");return fields
                }
                try execute(db,"CREATE TEMP TABLE IF NOT EXISTS retained_downloads(url TEXT PRIMARY KEY,payload BLOB NOT NULL)")
                try execute(db,"DELETE FROM retained_downloads")
                for chapter in chapters{
                    try Task.checkCancellation()
                    guard let previous=prior[chapter.url],comparable(previous)==comparable(chapter),
                          chapter.fields["isVip"] != .bool(true),chapter.fields["isPay"] != .bool(true),chapter.fields["isVolume"] != .bool(true) else{continue}
                    try statement(db,"INSERT INTO retained_downloads(url,payload) SELECT url,payload FROM offline_chapters WHERE book_id=? AND url=?"){stmt in
                        try bindText(db,stmt,1,bookID);try bindText(db,stmt,2,chapter.url)
                        guard sqlite3_step(stmt)==SQLITE_DONE else{throw failure(db)}
                    }
                }
                // A user-facing refresh must not discard saved text or replace an
                // in-flight selection. The lower-level directory repair API still
                // invalidates obsolete rows when explicitly requested.
                if refreshed != nil {
                    guard try readOfflineJob(db,bookID:bookID) == nil else { throw ReadingStateError.conflict }
                    try statement(db,"SELECT 1 FROM offline_chapters WHERE book_id=? AND url NOT IN (SELECT url FROM retained_downloads) LIMIT 1") { stmt in
                        try bindText(db,stmt,1,bookID)
                        guard sqlite3_step(stmt)==SQLITE_DONE else { throw ReadingStateError.conflict }
                    }
                }
                // Any in-flight job uses the old chapter snapshot. Invalidate it
                // rather than allow writes for an obsolete definition.
                try statement(db,"DELETE FROM offline_jobs WHERE book_id=?"){stmt in
                    try bindText(db,stmt,1,bookID);guard sqlite3_step(stmt)==SQLITE_DONE else{throw failure(db)}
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
                try statement(db,"INSERT INTO offline_chapters(book_id,url,payload) SELECT ?,url,payload FROM retained_downloads"){stmt in
                    try bindText(db,stmt,1,bookID);guard sqlite3_step(stmt)==SQLITE_DONE else{throw failure(db)}
                }
                try execute(db,"DROP TABLE retained_downloads")
                if let refreshed{
                    var fields=current.fields
                    fields.removeValue(forKey:"readerUpdateFailed")
                    if let type=fields["type"]?.int,type & 16 != 0{fields["type"] = .integer(Int64(type & ~16))}
                    for key in ["tocUrl","originName","intro","kind","latestChapterTitle","wordCount","coverUrl","totalChapterNum"]{
                        if let value=refreshed.fields[key]{fields[key]=value}
                    }
                    fields["readerTOCRequestRule"] = refreshed.fields["readerTOCRequestRule"]
                    if let position=current.readingPosition,let chapter=chapters.first(where:{$0.url==position.chapterURL}){
                        fields["durChapterIndex"] = .integer(Int64(chapter.index));fields["durChapterTitle"] = .string(chapter.title)
                    }
                    try statement(db,"UPDATE library_books SET payload=? WHERE id=?"){stmt in
                        try bindRecord(db,stmt,1,LibraryRecord(fields:fields));try bindText(db,stmt,2,bookID)
                        guard sqlite3_step(stmt)==SQLITE_DONE,sqlite3_changes(db)==1 else{throw failure(db)}
                    }
                }
            }
        }
    }
    /// Mark a failed refresh only while the exact book and source snapshots still
    /// match. Never replace the chapter list or a newer successful refresh.
    public func markShelfRefreshFailure(expected:LibraryRecord,source:SourceDocument)throws{
        guard !expected.isLocalBook,source.kind == .book,source.enabled,source.url==expected.origin else{throw ReadingStateError.conflict}
        try withDatabase{db in try transaction(db){
            guard try read(db).contains(source) else{throw SourceEditError.conflict}
            let current=try statement(db,"SELECT payload FROM library_books WHERE id=?"){stmt in
                try bindText(db,stmt,1,expected.id);return try readRecords(db,stmt,as:LibraryRecord.self).first
            }
            guard current==expected else{throw ReadingStateError.conflict}
            var fields=expected.fields;fields["readerUpdateFailed"] = .bool(true)
            try statement(db,"UPDATE library_books SET payload=? WHERE id=?"){stmt in
                try bindRecord(db,stmt,1,LibraryRecord(fields:fields));try bindText(db,stmt,2,expected.id)
                guard sqlite3_step(stmt)==SQLITE_DONE,sqlite3_changes(db)==1 else{throw failure(db)}
            }
        }}
    }
    public func markAutoRefreshAttempt(bookID:String,now:Date)throws->LibraryRecord{
        guard now.timeIntervalSince1970.isFinite,(0...4_102_444_800).contains(now.timeIntervalSince1970) else{throw ReadingStateError.invalid}
        return try withDatabase{db in try transaction(db){
            let current=try statement(db,"SELECT payload FROM library_books WHERE id=?"){stmt in
                try bindText(db,stmt,1,bookID);return try readRecords(db,stmt,as:LibraryRecord.self).first
            }
            guard let current,!current.isLocalBook,current.fields["canUpdate"] != .bool(false) else{throw ReadingStateError.conflict}
            let job=try statement(db,"SELECT 1 FROM offline_jobs WHERE book_id=?"){stmt in
                try bindText(db,stmt,1,bookID);return sqlite3_step(stmt)==SQLITE_ROW
            }
            guard !job else{throw ReadingStateError.conflict}
            var fields=current.fields
            fields["readerLastAutoRefreshAttempt"] = .integer(Int64(now.timeIntervalSince1970))
            let updated=LibraryRecord(fields:fields)
            try statement(db,"UPDATE library_books SET payload=? WHERE id=?"){stmt in
                try bindRecord(db,stmt,1,updated);try bindText(db,stmt,2,bookID)
                guard sqlite3_step(stmt)==SQLITE_DONE,sqlite3_changes(db)==1 else{throw failure(db)}
            }
            return updated
        }}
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
        try withDatabase { db in try transaction(db){
            try seedReadingHistory(db)
            try statement(db, "DELETE FROM library_books WHERE id=?") { stmt in
                try bindText(db, stmt, 1, id)
                guard sqlite3_step(stmt) == SQLITE_DONE else { throw failure(db) }
            }
        }}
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
    public nonisolated let scriptStorage:SQLiteSourceStore
    private let store: SQLiteSourceStore
    public init(store: SQLiteSourceStore) { self.store = store;self.scriptStorage=store }
    public func load() throws -> [SourceDocument] { try store.load() }
    public func libraryBooks()throws->[LibraryRecord] {try store.books()}
    public func readingHistory()throws->[ReaderHistoryEntry]{try store.readingHistory()}
    public func recordReadingHistory(bookID:String,chapter:String,seconds:Int,now:Date=Date())throws{try store.recordReadingHistory(bookID:bookID,chapter:chapter,seconds:seconds,now:now)}
    public func readingActivity()throws->[ReaderActivityEntry]{try store.readingActivity()}
    public func recordListeningHistory(bookID:String,chapter:String,seconds:Int,now:Date=Date())throws{try store.recordListeningHistory(bookID:bookID,chapter:chapter,seconds:seconds,now:now)}
    public func markAutoRefreshAttempt(bookID:String,now:Date)throws->LibraryRecord{try store.markAutoRefreshAttempt(bookID:bookID,now:now)}
    public func markShelfRefreshFailure(expected:LibraryRecord,source:SourceDocument)throws{try store.markShelfRefreshFailure(expected:expected,source:source)}
    public func feedArticles()throws->[FeedArticle]{try store.feedArticles()}
    // Network-derived RSS state must be committed on this actor, under the
    // same authorization-store lock used by revoke. Never await inside it.
    public func mergeAuthorizedFeed(expected:SourceDocument,incoming:[FeedArticle],categoryID:String?=nil,lease:SourceAuthorizationLease,issuer:SourceAuthorizationStore)throws{
        try validateFeedLease(expected,lease:lease,issuer:issuer)
        try lease.withAuthorizedCommit(capability:.page){
            try store.mergeFeed(expected:expected,incoming:incoming,categoryID:categoryID)
        }
    }
    public func saveAuthorizedFeedBody(expected:SourceDocument,id:String,link:String?,body:String,lease:SourceAuthorizationLease,issuer:SourceAuthorizationStore)throws->FeedArticle{
        try validateFeedLease(expected,lease:lease,issuer:issuer)
        return try lease.withAuthorizedCommit(capability:.page){
            try store.saveFeedBody(expected:expected,id:id,link:link,body:body)
        }
    }
    private func validateFeedLease(_ expected:SourceDocument,lease:SourceAuthorizationLease,issuer:SourceAuthorizationStore)throws{
        guard expected.kind == .rss,expected.enabled,let url=URL(string:expected.url),let origin=HTTPSOrigin(url) else{throw NetworkError.authorizationDenied}
        _=try AuthorizedRequestContext(sourceID:expected.id,origin:origin,lease:lease,issuer:issuer,capability:.page)
    }
    public func mergeFeed(expected:SourceDocument,incoming:[FeedArticle],categoryID:String?=nil)throws{try store.mergeFeed(expected:expected,incoming:incoming,categoryID:categoryID)}
    public func saveFeedBody(expected:SourceDocument,id:String,link:String?,body:String)throws->FeedArticle{try store.saveFeedBody(expected:expected,id:id,link:link,body:body)}
    public func setFeedState(sourceID:String,id:String,read:Bool?,favorite:Bool?)throws{try store.setFeedState(sourceID:sourceID,id:id,read:read,favorite:favorite)}
    public func moveFeedFavorite(sourceID:String,id:String,group:String)throws{try store.moveFeedFavorite(sourceID:sourceID,id:id,group:group)}
    public func clearFeedFavoriteGroup(_ group:String?)throws{try store.clearFeedFavoriteGroup(group)}
    public func clearFeedFavorites(sourceIDs:Set<String>)throws{try store.clearFeedFavorites(sourceIDs:sourceIDs)}
    public func clearFeed(sourceID:String,keepFavorites:Bool=true)throws{try store.clearFeed(sourceID:sourceID,keepFavorites:keepFavorites)}
    public func offlineJob(bookID:String)throws->OfflineJob?{try store.offlineJob(bookID:bookID)}
    public func offlineJobs()throws->[OfflineJob]{try store.offlineJobs()}
    public func setOfflineJob(_ job:OfflineJob)throws{try store.setOfflineJob(job)}
    public func replaceOfflineJob(_ job:OfflineJob,expected:OfflineJob?)throws{try store.replaceOfflineJob(job,expected:expected)}
    public func cancelOfflineJob(_ job:OfflineJob)throws{try store.cancelOfflineJob(job)}
    public func enqueueOfflineBatch(books:[LibraryRecord],sources:[SourceDocument],entire:Bool)throws->[OfflineJob] {
        try store.enqueueOfflineBatch(books:books,sources:sources,entire:entire)
    }
    public func cancelOfflineBatch(_ jobs:[OfflineJob])throws{try store.cancelOfflineBatch(jobs)}
    public func offlineCounts()throws->(total:[String:Int],saved:[String:Int]){try store.offlineCounts()}
    public func savedInRanges(_ jobs:[OfflineJob])throws->[UUID:Int]{try store.savedInRanges(jobs)}
    public func finishOfflineJob(_ job:OfflineJob)throws->Bool{try store.finishOfflineJob(job)}
    public func offlineURLs(bookID:String)throws->Set<String>{try store.offlineURLs(bookID:bookID)}
    public func offlineChapter(bookID:String,url:String)throws->OfflineChapter?{try store.offlineChapter(bookID:bookID,url:url)}
    public func saveOffline(_ value:OfflineChapter,chapter:ChapterRecord,job:OfflineJob)throws{try store.saveOffline(value,chapter:chapter,job:job)}
    public func clearOffline(bookID:String,removeContent:Bool)throws{try store.clearOffline(bookID:bookID,removeContent:removeContent)}
    public func editShelf(bookID:String,title:String,author:String,group:String)throws{try store.editShelf(bookID:bookID,title:title,author:author,group:group)}
    public func mergeOriginalShelfGroups(_ plan:OriginalShelfGroupImportPlan,expected:[LibraryRecord])throws->Int{try store.mergeOriginalShelfGroups(plan,expected:expected)}
    public func reorderShelf(expected:[LibraryRecord],orderedIDs:[String])throws{try store.reorderShelf(expected:expected,orderedIDs:orderedIDs)}
    public func setShelfCanUpdate(ids:Set<String>,enabled:Bool)throws{try store.setShelfCanUpdate(ids:ids,enabled:enabled)}
    public func renameShelfGroup(_ old:String,to new:String?)throws{try store.renameShelfGroup(old,to:new)}
    public func deleteShelf(ids:Set<String>)throws{try store.deleteShelf(ids:ids)}
    public func moveShelf(ids:Set<String>,group:String)throws{try store.moveShelf(ids:ids,group:group)}
    public func changeShelfGroups(ids:Set<String>,groups:[String],change:ShelfGroupChange,expectedGroups:[String:[String]]?=nil)throws{try store.changeShelfGroups(ids:ids,groups:groups,change:change,expectedGroups:expectedGroups)}
    public func editShelf(bookID:String,title:String,author:String,groups:[String])throws{try store.editShelf(bookID:bookID,title:title,author:author,groups:groups)}
    public func setShelfCover(bookID:String,url:String?)throws{try store.setShelfCover(bookID:bookID,url:url)}
    public func libraryBook(id:String)throws->LibraryRecord? {try store.book(id:id)}
    public func editChapter(expected:LibraryRecord,url:String,edit:OriginalChapterEdit?)throws->LibraryRecord{try store.editChapter(expected:expected,url:url,edit:edit)}
    public func setReaderPageAnimation(expected:LibraryRecord,value:String?)throws->LibraryRecord{try store.setReaderPageAnimation(expected:expected,value:value)}
    public func updateReading(expected:LibraryRecord,position:ReadingPosition?,bookmark:BookmarkChange?,completedChapter:ReadingPosition?=nil)throws->LibraryRecord {try store.updateReading(expected:expected,position:position,bookmark:bookmark,completedChapter:completedChapter)}
    public func switchBook(expected:LibraryRecord,replacement:LibraryRecord,chapters:[ChapterRecord],expectedSource:SourceDocument?=nil,keepOriginal:Bool=false)throws {try store.switchBook(expected:expected,replacement:replacement,chapters:chapters,expectedSource:expectedSource,keepOriginal:keepOriginal)}
    public func libraryChapters(bookID:String)throws->[ChapterRecord] {try store.chapters(bookID:bookID)}
    public func refreshBook(expected:LibraryRecord,refreshed:LibraryRecord,chapters:[ChapterRecord],preserveOfflineJob:Bool=false)throws{
        try store.replaceChapters(bookID:expected.id,chapters:chapters,expected:expected,refreshed:refreshed,preserveOfflineJob:preserveOfflineJob)
    }
    public func refreshAuthorizedBook(expected:LibraryRecord,refreshed:LibraryRecord,chapters:[ChapterRecord],source:SourceDocument,lease:SourceAuthorizationLease,issuer:SourceAuthorizationStore,preserveOfflineJob:Bool=false)throws{
        guard source.kind == .book,source.enabled,source.url==expected.origin,let url=URL(string:source.url),let origin=HTTPSOrigin(url) else{throw NetworkError.authorizationDenied}
        _=try AuthorizedRequestContext(sourceID:source.id,origin:origin,lease:lease,issuer:issuer,capability:.page)
        try lease.withAuthorizedCommit(capability:.page){
            try store.replaceChapters(bookID:expected.id,chapters:chapters,expected:expected,refreshed:refreshed,preserveOfflineJob:preserveOfflineJob,expectedSource:source)
        }
    }
    public func importAuthorizedTask(_ documents:[SourceDocument],context:AuthorizedRequestContext,commitCheck:@escaping @Sendable ()->Bool)throws->ManagedImportResult{
        guard context.capability == .page,context.sourceID.hasPrefix("rule-task:") else{throw NetworkError.authorizationDenied}
        let incoming=try SourceCodec.decode(SourceCodec.encode(documents))
        return try context.lease.withAuthorizedCommit(capability:.page){
            guard commitCheck() else{throw NetworkError.authorizationDenied}
            return try store.importManaged(incoming,mode:.keepExisting,commitCheck:commitCheck)
        }
    }
    public func addBook(_ book:LibraryRecord,chapters:[ChapterRecord],expectedSource:SourceDocument?=nil)throws {try store.addBookWithChapters(book,chapters:chapters,expectedSource:expectedSource)}
    public func addLocalBook(_ book:LibraryRecord,chapters:[ChapterRecord],bodies:[String:String],assets:[String:Data]=[:],originalEPUB:Data?=nil,originalTXT:Data?=nil)throws{try store.addBookWithChapters(book,chapters:chapters,localBodies:bodies,localAssets:assets,originalEPUB:originalEPUB,originalTXT:originalTXT)}
    public func originalEPUB(bookID:String)throws->Data?{try store.originalEPUB(bookID:bookID)}
    public func rechapterTXT(expected:LibraryRecord,chapters:[ChapterRecord],bodies:[String:String],encoding:String)throws->LibraryRecord{try store.rechapterTXT(expected:expected,chapters:chapters,bodies:bodies,encoding:encoding)}
    public func originalTXT(bookID:String)throws->Data?{try store.originalTXT(bookID:bookID)}
    public func localAsset(bookID:String,id:String)throws->Data?{try store.localAsset(bookID:bookID,id:id)}
    public func localChapterText(bookID:String,url:String)throws->String?{try store.localChapterText(bookID:bookID,url:url)}
    public func importFile(_ url: URL) throws -> (records: [SourceDocument], imported: Int) {
        let incoming=try readFile(url)
        return (try store.merge(incoming),incoming.count)
    }
    public func previewSourceFile(_ url:URL,kind:SourceKind)throws->OriginalSourceImport {
        try previewSourceDocuments(readFile(url),kind:kind)
    }
    public func previewSourceDocuments(_ incoming:[SourceDocument],kind:SourceKind?)throws->OriginalSourceImport{
        try Task.checkCancellation()
        return try OriginalSourceImport(incoming:incoming,current:store.load(),kind:kind)
    }
    public func importManagedFile(_ url:URL,mode:SourceImportMode)throws->ManagedImportResult {
        try store.importManaged(readFile(url),mode:mode)
    }
    public func importPreview(_ documents:[SourceDocument],mode:SourceImportMode,previewRows:[ImportSourceRow]?=nil)throws->ManagedImportResult {
        // Validate individually, not by re-encoding the entire selected collection
        // into another giant array. Preserve all imported fields, including scripts,
        // and do not impose HTTP URL requirements on stored identities.
        guard !documents.isEmpty else{throw SourceEditError.emptySelection}
        var total=0
        for (index,doc) in documents.enumerated(){
            guard !doc.url.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
                  !doc.url.contains("\0") else{throw SourceImportError.invalidRecord(index)}
            let bytes=try SourceCodec.encode([doc])
            total+=bytes.count
            guard total<=32*1024*1024 else{throw SourceImportError.tooLarge}
            guard try SourceCodec.decode(bytes)==[doc] else{throw SourceImportError.invalidRecord(index)}
            try Task.checkCancellation()
        }
        return try store.importManaged(documents,mode:mode,previewRows:previewRows,verifyReadback:true)
    }
    public func hasSubscriptionRollback()throws->Bool{try store.hasSubscriptionRollback()}
    public func restoreSubscriptionRollback()throws->[SourceDocument]{try store.restoreSubscriptionRollback()}
    public func applySourceUpdate(_ preview:SourceUpdatePreview,mode:SourceImportMode)throws->ManagedImportResult{
        let incoming=try SourceCodec.decode(SourceCodec.encode(preview.incoming))
        return try store.importManaged(incoming,mode:mode,expected:preview)
    }
    public func importText(_ raw:String,mode:SourceImportMode)throws->ManagedImportResult {
        try store.importManaged(SourceCodec.decode(Data(raw.utf8)),mode:mode)
    }
    public func patch(ids:Set<String>,patch:SourceMetadataPatch)throws->[SourceDocument] { try store.patchSources(ids:ids,patch:patch) }
    public func changeGroups(ids:Set<String>,groups:String,change:SourceGroupChange)throws->[SourceDocument]{try store.changeSourceGroups(ids:ids,groups:groups,change:change)}
    public func moveSources(ids:Set<String>,toTop:Bool)throws->[SourceDocument]{try store.moveSources(ids:ids,toTop:toTop)}
    public func save(_ source:SourceDocument,expected:SourceDocument?)throws->[SourceDocument] { try store.saveSource(source,expected:expected) }
    public func delete(ids:Set<String>)throws->[SourceDocument] { try store.deleteSources(ids:ids) }
    public func export(ids:Set<String>)throws->Data {
        guard !ids.isEmpty else { throw SourceEditError.emptySelection }
        let docs=try store.load().filter{ids.contains($0.id)}
        guard docs.count==ids.count else { throw SourceEditError.missing }
        let data=try SourceCodec.encode(docs)
        guard data.count<=32*1024*1024 else { throw SourceImportError.tooLarge }
        return data
    }
    public func readImportData(_ url:URL)throws->Data {
        guard url.isFileURL else{throw CocoaError(.fileReadUnsupportedScheme)}
        #if canImport(Darwin)
        let scoped=url.startAccessingSecurityScopedResource()
        defer{if scoped{url.stopAccessingSecurityScopedResource()}}
        // Files/iCloud and third-party document providers may need to make a
        // coordinated local copy available before opening the file handle.
        var coordinationError:NSError?
        var result:Result<Data,Error>?
        NSFileCoordinator(filePresenter:nil).coordinate(readingItemAt:url,options:[],error:&coordinationError){readable in
            result=Result{try Self.readBoundedSourceFile(readable)}
        }
        if let coordinationError{throw coordinationError}
        guard let result else{throw CocoaError(.fileReadUnknown)}
        return try result.get()
        #else
        return try Self.readBoundedSourceFile(url)
        #endif
    }
    public func readSourcePayload(_ url:URL)throws->SourceImportPayload{
        try SourceImportPayload.decode(readImportData(url))
    }
    private static func readBoundedSourceFile(_ url:URL)throws->Data{
        let limit = 32 * 1024 * 1024
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while let part = try handle.read(upToCount: min(65536, limit + 1 - data.count)), !part.isEmpty {
            try Task.checkCancellation()
            data.append(part)
            guard data.count <= limit else { throw SourceImportError.tooLarge }
        }
        try Task.checkCancellation()
        return data
    }
    private func readFile(_ url:URL)throws->[SourceDocument]{try SourceCodec.decode(readImportData(url))}
}


/// Opaque versioned state storage. ScriptContextCore owns the payload schema.
public struct ScriptStateRecord: Sendable, Equatable {
    public let revision:Int64
    public let payload:Data
}
extension SQLiteSourceStore {
    public func scriptState(sourceID:String,expectedSource:SourceDocument?=nil) throws -> ScriptStateRecord? {
        guard validKey(sourceID),sourceID.utf8.count<=8192 else { throw StorageError("Invalid source ID") }
        return try withDatabase { db in
            try transaction(db){
                if let expectedSource{try validateScriptSource(db,sourceID:sourceID,expected:expectedSource)}
                return try readScriptState(db,sourceID:sourceID)
            }
        }
    }
    /// Compare-and-swap prevents stale sessions from silently overwriting state.
    public func saveScriptState(sourceID:String,payload:Data,expectedRevision:Int64,expectedSource:SourceDocument?=nil) throws -> Int64 {
        guard validKey(sourceID),sourceID.utf8.count<=8192,!payload.isEmpty,payload.count<=512*1024,
              expectedRevision>=0,expectedRevision<Int64.max else { throw StorageError("Invalid script state") }
        return try withDatabase { db in
            try transaction(db) {
                if let expectedSource{try validateScriptSource(db,sourceID:sourceID,expected:expectedSource)}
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
    private func validateScriptSource(_ db:OpaquePointer,sourceID:String,expected:SourceDocument)throws{
        guard expected.id==sourceID,expected.enabled else{throw SourceEditError.conflict}
        try statement(db,"SELECT payload FROM sources WHERE id=?"){stmt in
            try bindText(db,stmt,1,sourceID)
            guard sqlite3_step(stmt)==SQLITE_ROW,let bytes=sqlite3_column_blob(stmt,0) else{throw SourceEditError.missing}
            let length=Int(sqlite3_column_bytes(stmt,0))
            guard length>0,length<=32*1024*1024,try SourceCodec.decode(Data(bytes:bytes,count:length))==[expected] else{throw SourceEditError.conflict}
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


// Logical backup: only fixed tables and bound values; never open an imported
// SQLite file or execute SQL from a backup. All restoration writes are atomic.
extension SQLiteSourceStore{
    private func backupRows(_ db:OpaquePointer)throws->[BackupRow]{
        var rows:[BackupRow]=[],size=0
        for table in BackupTable.allCases{
            try statement(db,table.query){stmt in
                while true{
                    try Task.checkCancellation()
                    let rc=sqlite3_step(stmt)
                    if rc==SQLITE_DONE{break}
                    guard rc==SQLITE_ROW,let key=sqlite3_column_text(stmt,0),let sub=sqlite3_column_text(stmt,1),let blob=sqlite3_column_blob(stmt,3) else{throw failure(db)}
                    let length=Int(sqlite3_column_bytes(stmt,3))
                    guard length<=32*1024*1024,length<=BackupFormat.maxPayload-size,rows.count<BackupFormat.maxRows else{throw BackupError.limit}
                    size+=length
                    rows.append(BackupRow(table:table,key:String(cString:key),subkey:String(cString:sub),ordinal:Int(sqlite3_column_int64(stmt,2)),payload:Data(bytes:blob,count:length)))
                }
            }
        }
        return rows
    }
    public func exportBackup()throws->Data{
        try withDatabase{db in
            try migrate(db)
            return try transaction(db){
                try seedReadingHistory(db)
                let rows=try backupRows(db)
                try BackupFormat.validate(rows)
                return try BackupFormat.encode(rows)
            }
        }
    }
    public func previewBackup(_ data:Data)throws->BackupPreview{
        let summary=try BackupFormat.inspect(data)
        let current=try exportBackup()
        return BackupPreview(summary:summary,currentDigest:BackupFormat.digest(current),incomingDigest:BackupFormat.digest(data))
    }
    private var safetyURL:URL{file.deletingLastPathComponent().appendingPathComponent("restore-safety.readerbackup")}
    public func safetyBackup()throws->Data{
        guard FileManager.default.fileExists(atPath:safetyURL.path) else{throw BackupError.missing}
        let handle=try FileHandle(forReadingFrom:safetyURL);defer{try? handle.close()}
        let data=try handle.read(upToCount:BackupFormat.maxBytes+1) ?? Data()
        _=try BackupFormat.inspect(data);return data
    }
    public func restoreBackup(_ data:Data,preview:BackupPreview)throws->[SourceDocument]{
        guard BackupFormat.digest(data)==preview.incomingDigest else{throw BackupError.conflict}
        let incoming=try BackupFormat.decode(data)
        return try withDatabase{db in
            try migrate(db)
            return try transaction(db){
                let previous=try BackupFormat.encode(backupRows(db))
                guard BackupFormat.digest(previous)==preview.currentDigest else{throw BackupError.conflict}
                // Save current data before any deletion. Abort if writing fails.
                #if os(iOS)
                try previous.write(to:safetyURL,options:[.atomic,.completeFileProtection])
                #else
                try previous.write(to:safetyURL,options:.atomic)
                #endif
                try Task.checkCancellation()
                try execute(db,"DELETE FROM library_books")
                try execute(db,"DELETE FROM sources")
                try execute(db,"DELETE FROM rss_saved_favorites")
                try execute(db,"DELETE FROM subscription_rollback")
                try execute(db,"DELETE FROM script_variables")
                // Version 1 did not carry reading totals. Restoring a legacy
                // archive must not erase activity already recorded on device.
                if BackupFormat.includesActivity(data){
                    try execute(db,"DELETE FROM reader_history")
                    try execute(db,"DELETE FROM reader_activity")
                    try execute(db,"INSERT OR REPLACE INTO metadata(key,value) VALUES('reader_history_v1','done')")
                }
                let grouped=Dictionary(grouping:incoming,by:\.table)
                for table in BackupTable.allCases{
                    try statement(db,table.insert){stmt in
                        for row in grouped[table] ?? []{
                            try Task.checkCancellation()
                            try bindText(db,stmt,1,row.key)
                            var index:Int32=2
                            switch table{
                            case .sources:
                                guard sqlite3_bind_int64(stmt,index,Int64(row.ordinal))==SQLITE_OK else{throw failure(db)};index+=1
                            case .library_chapters:
                                try bindText(db,stmt,index,row.subkey);index+=1
                                guard sqlite3_bind_int64(stmt,index,Int64(row.ordinal))==SQLITE_OK else{throw failure(db)};index+=1
                            case .local_chapter_text,.offline_chapters,.local_book_assets:
                                try bindText(db,stmt,index,row.subkey);index+=1
                            default:break
                            }
                            let transient=unsafeBitCast(-1,to:sqlite3_destructor_type.self)
                            let rc=row.payload.withUnsafeBytes{sqlite3_bind_blob(stmt,index,$0.baseAddress,Int32($0.count),transient)}
                            guard rc==SQLITE_OK,sqlite3_step(stmt)==SQLITE_DONE,sqlite3_reset(stmt)==SQLITE_OK,sqlite3_clear_bindings(stmt)==SQLITE_OK else{throw failure(db)}
                        }
                    }
                }
                if !BackupFormat.includesActivity(data){
                    // previewBackup may already have marked this device's
                    // migration complete. Seed the incoming V1 books directly,
                    // preserving any existing history for the same book IDs.
                    let decoder=JSONDecoder()
                    let legacyBooks=try (grouped[.library_books] ?? []).map{try decoder.decode(LibraryRecord.self,from:$0.payload)}
                    try fillMissingReadingHistory(db,books:legacyBooks)
                }
                try statement(db,"PRAGMA foreign_key_check"){stmt in guard sqlite3_step(stmt)==SQLITE_DONE else{throw BackupError.invalid}}
                try Task.checkCancellation()
                return try read(db)
            }
        }
    }
}
extension SourceRepository{
    public func exportBackup()throws->Data{try store.exportBackup()}
    public func previewBackup(_ data:Data)throws->BackupPreview{try store.previewBackup(data)}
    public func restoreBackup(_ data:Data,preview:BackupPreview)throws->[SourceDocument]{try store.restoreBackup(data,preview:preview)}
    public func safetyBackup()throws->Data{try store.safetyBackup()}
}


public struct StorageUsage:Sendable{
    public let books:Int
    public let localBodies:Int
    public let offlineBodies:Int
    public let jobs:Int
    public let localBytes:Int64
    public let imageBytes:Int64
    public let originalBytes:Int64
    public let offlineBytes:Int64
    public let feedBytes:Int64
    public let databaseBytes:Int64
}
extension SQLiteSourceStore{
    public func storageUsage()throws->StorageUsage{
        try withDatabase{db in try transaction(db){
            func countAndBytes(_ table:BackupTable)throws->(Int,Int64){
                try statement(db,"SELECT COUNT(*),COALESCE(SUM(length(payload)),0) FROM \(table.rawValue)"){stmt in
                    guard sqlite3_step(stmt)==SQLITE_ROW else{throw failure(db)}
                    return (Int(sqlite3_column_int64(stmt,0)),sqlite3_column_int64(stmt,1))
                }
            }
            let local=try countAndBytes(.local_chapter_text),images=try countAndBytes(.local_book_assets)
            let offline=try countAndBytes(.offline_chapters),feed=try countAndBytes(.rss_articles),savedFeed=try countAndBytes(.rss_saved_favorites)
            let originalEPUB=try countAndBytes(.local_original_epub),originalTXT=try countAndBytes(.local_original_txt)
            let books=try countAndBytes(.library_books),jobs=try countAndBytes(.offline_jobs)
            let fm=FileManager.default
            let disk=[file.path,file.path+"-wal",file.path+"-shm"].reduce(Int64(0)){sum,path in
                let size=(try? fm.attributesOfItem(atPath:path)[.size] as? NSNumber) ?? nil
                return sum+(size?.int64Value ?? 0)
            }
            return StorageUsage(books:books.0,localBodies:local.0,offlineBodies:offline.0,jobs:jobs.0,localBytes:local.1,imageBytes:images.1,originalBytes:originalEPUB.1+originalTXT.1,offlineBytes:offline.1,feedBytes:feed.1+savedFeed.1,databaseBytes:disk)
        }}
    }
}
extension SourceRepository{
    public func storageUsage()throws->StorageUsage{try store.storageUsage()}
}
