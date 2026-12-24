import XCTest
import Foundation
import SigmaCore
@testable import StorageCore

final class ReaderActivityTests:XCTestCase {
    private var calendar:Calendar {
        var value=Calendar(identifier:.gregorian)
        value.timeZone=TimeZone(secondsFromGMT:8*3600)!
        return value
    }
    private func date(_ value:String)->Date{ISO8601DateFormatter().date(from:value)!}
    private func legacyHeader(_ data:Data)->Data{
        var result=data
        let header=Data("READER-BACKUP-1\n".utf8)
        result.replaceSubrange(0..<header.count,with:header)
        return result
    }
    private func legacyBook(id:String,title:String)throws->LibraryRecord{
        let book=LibraryRecord(fields:["bookUrl":.string(id),"name":.string(title),"author":.string("旧作者")])
        return try book.updatingReading(position:ReadingPosition(chapterURL:id+"/chapter",chapterIndex:0,chapterTitle:"旧章节",offset:8))
    }
    /// A V1 fixture carries real book positions and chapters, with no history
    /// or activity rows, just as the old exporter wrote them.
    private func legacyArchive(books:[LibraryRecord])throws->Data{
        let encoder=JSONEncoder()
        var rows:[BackupRow]=[]
        for book in books{
            let position=try XCTUnwrap(book.readingPosition)
            let chapter=ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string(position.chapterURL),"title":.string(position.chapterTitle),"index":.integer(Int64(position.chapterIndex))])
            rows.append(BackupRow(table:.library_books,key:book.id,subkey:"",ordinal:0,payload:try encoder.encode(book)))
            rows.append(BackupRow(table:.library_chapters,key:book.id,subkey:chapter.url,ordinal:chapter.index,payload:try encoder.encode(chapter)))
        }
        return legacyHeader(try BackupFormat.encode(rows))
    }

    func testMidnightPulseIsSplitWithoutLosingOrDuplicatingSeconds() {
        let buckets=ReaderActivityCalendar.split(seconds:5,endingAt:date("2026-12-25T16:00:02Z"),calendar:calendar)
        XCTAssertEqual(buckets,["2026-12-25":3,"2026-12-26":2])
        XCTAssertTrue(ReaderActivityCalendar.split(seconds:0,endingAt:Date(),calendar:calendar).isEmpty)
        XCTAssertTrue(ReaderActivityCalendar.split(seconds:61,endingAt:Date(),calendar:calendar).isEmpty)
    }

    func testReadingAndListeningPersistIndependentlyAndSurviveShelfDeletion()throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let file=folder.appendingPathComponent("activity.sqlite"),store=SQLiteSourceStore(file:file)
        let book=LibraryRecord(fields:["bookUrl":.string("book"),"name":.string("测试书")])
        let chapter=ChapterRecord(fields:["bookUrl":.string("book"),"url":.string("c1"),"index":.integer(0)])
        try store.addBookWithChapters(book,chapters:[chapter])
        let now=date("2026-12-25T04:00:00Z")
        try store.recordReadingHistory(bookID:book.id,chapter:"第一章",seconds:0,now:now,calendar:calendar)
        XCTAssertTrue(try store.readingActivity().isEmpty,"Opening a reader is not a fabricated reading session")
        try store.recordReadingHistory(bookID:book.id,chapter:"第一章",seconds:10,now:now,calendar:calendar)
        try store.recordListeningHistory(bookID:book.id,chapter:"第一章",seconds:5,now:now,calendar:calendar)
        try store.deleteShelf(ids:[book.id])
        let reopened=SQLiteSourceStore(file:file)
        XCTAssertEqual(try reopened.readingHistory().first?.seconds,10)
        let activity=try reopened.readingActivity()
        XCTAssertEqual(activity.count,2)
        XCTAssertEqual(activity.first{$0.kind == .reading}?.seconds,10)
        XCTAssertEqual(activity.first{$0.kind == .listening}?.seconds,5)
        let archive=try reopened.exportBackup()
        let restored=SQLiteSourceStore(file:folder.appendingPathComponent("restored.sqlite"))
        _=try restored.restoreBackup(archive,preview:restored.previewBackup(archive))
        XCTAssertEqual(Set(try restored.readingActivity().map(\.id)),Set(activity.map(\.id)))
        XCTAssertEqual(try restored.readingHistory().first?.seconds,10)
    }

    func testTrendIncludesZeroDaysAndStreakAllowsTodayNotYetRead() {
        let now=date("2026-12-25T04:00:00Z")
        let entries=["2026-12-23","2026-12-24"].map{day in
            ReaderActivityEntry(bookID:"book",title:"书",author:"",day:day,kind:.reading,seconds:10,lastRead:now)
        }
        let days=ReaderActivityCalendar.days(entries,count:3,now:now,calendar:calendar)
        XCTAssertEqual(days.map(\.readingSeconds),[10,10,0])
        XCTAssertEqual(ReaderActivityCalendar.streak(entries,now:now,calendar:calendar),2)
        XCTAssertEqual(ReaderActivityCalendar.streak(entries,now:date("2026-12-27T04:00:00Z"),calendar:calendar),0)
    }

    func testUpgradeBackupSeedsLegacyPositionsBeforeMarkingHistoryMigrated()throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("before"))
        let book=LibraryRecord(fields:["bookUrl":.string("book"),"name":.string("旧书")])
        let chapter=ChapterRecord(fields:["bookUrl":.string("book"),"url":.string("chapter"),"title":.string("旧章节"),"index":.integer(0)])
        try store.addBookWithChapters(book,chapters:[chapter])
        _=try store.updateReading(expected:book,position:ReadingPosition(chapterURL:"chapter",chapterIndex:0,chapterTitle:"旧章节",offset:1),bookmark:nil)
        // Do not call readingHistory() before this first upgraded export.
        let data=try store.exportBackup(),restored=SQLiteSourceStore(file:folder.appendingPathComponent("after"))
        _=try restored.restoreBackup(data,preview:restored.previewBackup(data))
        XCTAssertEqual(try restored.readingHistory().first?.title,"旧书")
        XCTAssertEqual(try restored.readingHistory().first?.seconds,0)
        XCTAssertTrue(try restored.readingActivity().isEmpty,"An old position must not become a made-up daily session")
    }

    func testLegacyRestorePreservesStatisticsButNewEmptyBackupReplacesThem()throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let empty=SQLiteSourceStore(file:folder.appendingPathComponent("empty"))
        let v2=try empty.exportBackup()
        var v1=v2
        let oldHeader=Data("READER-BACKUP-1\n".utf8)
        v1.replaceSubrange(0..<oldHeader.count,with:oldHeader)
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("data"))
        let book=LibraryRecord(fields:["bookUrl":.string("book"),"name":.string("书")])
        try store.addBookWithChapters(book,chapters:[ChapterRecord(fields:["bookUrl":.string("book"),"url":.string("c"),"index":.integer(0)])])
        try store.recordReadingHistory(bookID:book.id,chapter:"章",seconds:5)
        _=try store.restoreBackup(v1,preview:store.previewBackup(v1))
        XCTAssertEqual(try store.readingHistory().first?.seconds,5)
        XCTAssertEqual(try store.readingActivity().reduce(0){$0+$1.seconds},5)
        _=try store.restoreBackup(v2,preview:store.previewBackup(v2))
        XCTAssertTrue(try store.readingHistory().isEmpty)
        XCTAssertTrue(try store.readingActivity().isEmpty)
        let safety=try store.safetyBackup(),recover=SQLiteSourceStore(file:folder.appendingPathComponent("recover"))
        _=try recover.restoreBackup(safety,preview:recover.previewBackup(safety))
        XCTAssertEqual(try recover.readingHistory().first?.seconds,5)
    }

    func testLegacyRestoreSeedsIncomingPositionsAfterEmptyDevicePreview()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let book=try legacyBook(id:"legacy-book",title:"旧备份书籍")
        let archive=try legacyArchive(books:[book])
        let file=folder.appendingPathComponent("empty-device"),store=SQLiteSourceStore(file:file)
        let preview=try store.previewBackup(archive)
        // The preview exported this empty device and completed its one-time
        // history migration. The imported position still needs to be restored.
        XCTAssertTrue(try store.readingHistory().isEmpty)
        _=try store.restoreBackup(archive,preview:preview)
        let entry=try XCTUnwrap(store.readingHistory().first)
        XCTAssertEqual(entry.id,book.id)
        XCTAssertEqual(entry.title,"旧备份书籍")
        XCTAssertEqual(entry.chapter,"旧章节")
        XCTAssertEqual(entry.seconds,0)
        XCTAssertEqual(entry.lastRead,Date(timeIntervalSince1970:Double(try XCTUnwrap(book.fields["durChapterTime"]?.int))/1000))
        XCTAssertTrue(try store.readingActivity().isEmpty,"A saved position supplies recency, not measured daily reading")
        XCTAssertEqual(try SQLiteSourceStore(file:file).readingHistory(),[entry])
    }

    func testLegacyRestoreFillsOnlyMissingHistoryAndPreservesExistingStatistics()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let incomingShared=try legacyBook(id:"shared-book",title:"旧标题")
        let incomingMissing=try legacyBook(id:"missing-book",title:"需要补全的记录")
        let archive=try legacyArchive(books:[incomingShared,incomingMissing])
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("existing-device"))
        for id in ["shared-book","device-only-book"]{
            let book=LibraryRecord(fields:["bookUrl":.string(id),"name":.string("本机标题 "+id)])
            let chapter=ChapterRecord(fields:["bookUrl":.string(id),"url":.string(id+"/chapter"),"index":.integer(0)])
            try store.addBookWithChapters(book,chapters:[chapter])
            try store.recordReadingHistory(bookID:id,chapter:"本机章节",seconds:20,now:date("2026-12-25T04:00:00Z"),calendar:calendar)
            try store.recordListeningHistory(bookID:id,chapter:"本机章节",seconds:7,now:date("2026-12-25T04:00:00Z"),calendar:calendar)
        }
        let oldHistory=try store.readingHistory(),oldActivity=try store.readingActivity()
        _=try store.restoreBackup(archive,preview:store.previewBackup(archive))
        let restored=try store.readingHistory()
        XCTAssertEqual(restored.count,oldHistory.count+1)
        for old in oldHistory{XCTAssertEqual(restored.first{$0.id==old.id},old,"Existing recency, title and measured seconds must be unchanged")}
        let inserted=try XCTUnwrap(restored.first{$0.id==incomingMissing.id})
        XCTAssertEqual(inserted.title,incomingMissing.title)
        XCTAssertEqual(inserted.chapter,"旧章节")
        XCTAssertEqual(inserted.seconds,0)
        XCTAssertEqual(try store.readingActivity().sorted{$0.id<$1.id},oldActivity.sorted{$0.id<$1.id})
        XCTAssertEqual(Set(try store.books().map(\.id)),Set([incomingShared.id,incomingMissing.id]))
    }

    func testActivityBackupRequiresARealGregorianDay()throws{
        func archive(_ day:String)throws->Data{
            let entry=ReaderActivityEntry(bookID:"book",title:"书",author:"",day:day,kind:.reading,seconds:1,lastRead:date("2026-12-25T04:00:00Z"))
            return try BackupFormat.encode([BackupRow(table:.reader_activity,key:entry.id,subkey:"",ordinal:0,payload:JSONEncoder().encode(entry))])
        }
        for day in ["2026-12-25","2024-02-29","2000-02-29"]{XCTAssertNoThrow(try BackupFormat.inspect(archive(day)),day)}
        for day in ["2026-99-99","2026-02-29","2100-02-29","2026-04-31","0000-01-01","2026-1-01"]{XCTAssertThrowsError(try BackupFormat.inspect(archive(day)),day)}
    }

    func testLegacyBackupRejectsVersionTwoHistoryAndActivityRows()throws{
        let history=ReaderHistoryEntry(id:"book",title:"书",author:"",chapter:"章",lastRead:date("2026-12-25T04:00:00Z"),seconds:1)
        let activity=ReaderActivityEntry(bookID:"book",title:"书",author:"",day:"2026-12-25",kind:.reading,seconds:1,lastRead:history.lastRead)
        let rows=[
            BackupRow(table:.reader_history,key:history.id,subkey:"",ordinal:0,payload:try JSONEncoder().encode(history)),
            BackupRow(table:.reader_activity,key:activity.id,subkey:"",ordinal:0,payload:try JSONEncoder().encode(activity))
        ]
        for row in rows{
            let v2=try BackupFormat.encode([row])
            XCTAssertNoThrow(try BackupFormat.inspect(v2))
            XCTAssertThrowsError(try BackupFormat.inspect(legacyHeader(v2)))
        }
    }

    func testReadingAfterBackupPreviewRejectsRestoreWithoutLosingNewTime()throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("data"))
        let book=LibraryRecord(fields:["bookUrl":.string("book"),"name":.string("书")])
        try store.addBookWithChapters(book,chapters:[ChapterRecord(fields:["bookUrl":.string("book"),"url":.string("c"),"index":.integer(0)])])
        try store.recordReadingHistory(bookID:book.id,chapter:"章",seconds:5)
        let archive=try store.exportBackup(),preview=try store.previewBackup(archive)
        try store.recordReadingHistory(bookID:book.id,chapter:"章",seconds:5)
        XCTAssertThrowsError(try store.restoreBackup(archive,preview:preview))
        XCTAssertEqual(try store.readingHistory().first?.seconds,10)
        XCTAssertEqual(try store.readingActivity().reduce(0){$0+$1.seconds},10)
    }
}
