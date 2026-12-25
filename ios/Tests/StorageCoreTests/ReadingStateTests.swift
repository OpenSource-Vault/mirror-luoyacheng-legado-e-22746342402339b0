import XCTest
import Foundation
import SigmaCore
import StorageCore

final class ReadingStateTests:XCTestCase{
    func testExtendedPageEffectsPersistWithoutReplacingReadingPosition()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let file=folder.appendingPathComponent("effects.sqlite")
        let store=SQLiteSourceStore(file:file)
        let original=LibraryRecord(fields:["bookUrl":.string("effect-book"),"name":.string("波纹测试")])
        let chapter=ChapterRecord(fields:["bookUrl":.string(original.id),"url":.string("chapter"),"index":.integer(0),"title":.string("第一章")])
        try store.addBookWithChapters(original,chapters:[chapter])
        let position=ReadingPosition(chapterURL:chapter.url,chapterIndex:0,chapterTitle:chapter.title,offset:61)
        var current=try store.updateReading(expected:original,position:position,bookmark:nil)
        for effect in ["circularRipple","linearRipple","shatter","fade"]{
            current=try store.setReaderPageAnimation(expected:current,value:effect)
            let reopened=SQLiteSourceStore(file:file)
            let saved=try XCTUnwrap(reopened.book(id:original.id))
            XCTAssertEqual(saved.readerPageAnimation,effect)
            XCTAssertEqual(saved.readingPosition,position)
        }
        XCTAssertThrowsError(try current.updatingReaderPageAnimation("unknown-effect"))
    }

    func testScrollProgressAndBookmarkSurviveBackupThenClearOnlyProgressShift() throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let file=folder.appendingPathComponent("db.sqlite")
        let store=SQLiteSourceStore(file:file)
        let original=LibraryRecord(fields:["bookUrl":.string("book"),"name":.string("书"),"customTag":.string("keep")])
        let book=try original.updatingReaderPageAnimation("scroll")
        let row=ChapterRecord(fields:["bookUrl":.string("book"),"url":.string("one"),"index":.integer(0),"title":.string("一")])
        try store.addBookWithChapters(book,chapters:[row])
        let position=ReadingPosition(chapterURL:"one",chapterIndex:0,chapterTitle:"一",offset:42,scrollLineOffset:3750)
        let bookmark=ReadingBookmark(position:position,note:"半行")
        let stored=try store.updateReading(expected:book,position:position,bookmark:.add(bookmark))
        let reopened=SQLiteSourceStore(file:file)
        XCTAssertEqual(try reopened.book(id:book.id),stored)
        let data=try reopened.exportBackup()
        let restored=SQLiteSourceStore(file:folder.appendingPathComponent("restored.sqlite"))
        _=try restored.restoreBackup(data,preview:restored.previewBackup(data))
        let saved=try XCTUnwrap(restored.book(id:book.id))
        XCTAssertEqual(saved.readingPosition,position)
        XCTAssertEqual(saved.readerPageAnimation,"scroll")
        XCTAssertEqual(saved.readingBookmarks,[bookmark])
        let page=ReadingPosition(chapterURL:"one",chapterIndex:0,chapterTitle:"一",offset:57)
        let moved=try restored.updateReading(expected:saved,position:page,bookmark:nil)
        XCTAssertEqual(moved.readingPosition,page)
        XCTAssertNil(moved.fields["readerScrollLineOffset"])
        XCTAssertEqual(moved.readingBookmarks,[bookmark])
        XCTAssertTrue(moved.completedChapterURLs.isEmpty)
        XCTAssertEqual(moved.fields["customTag"],.string("keep"))
    }

    func testAdjacentChapterScrollReturnSurvivesRestartAndRestore() throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at:folder) }
        let file=folder.appendingPathComponent("db")
        let db=SQLiteSourceStore(file:file)
        let book=LibraryRecord(fields:["bookUrl":.string("b"),"name":.string("书")])
        let rows=(0..<2).map { i in
            ChapterRecord(fields:["bookUrl":.string("b"),"url":.string("c\(i)"),"title":.string("正文"),"index":.integer(Int64(i))])
        }
        try db.addBookWithChapters(book,chapters:rows)
        let prior=ReadingPosition(chapterURL:"c0",chapterIndex:0,chapterTitle:"正文",offset:233,
                                  contentDigest:String(repeating:"1",count:64),scrollLineOffset:4400)
        let current=ReadingPosition(chapterURL:"c1",chapterIndex:1,chapterTitle:"正文",offset:50,
                                    contentDigest:String(repeating:"2",count:64),scrollLineOffset:3200)
        let saved=try db.updateReading(expected:book,position:prior,bookmark:nil)
        _=try db.updateReading(expected:saved,position:current,bookmark:nil)
        XCTAssertThrowsError(try db.updateReading(expected:saved,position:prior,bookmark:nil))
        let reopened=SQLiteSourceStore(file:file)
        let backup=try reopened.exportBackup()
        let restored=SQLiteSourceStore(file:folder.appendingPathComponent("restored"))
        _=try restored.restoreBackup(backup,preview:restored.previewBackup(backup))
        let loaded=try XCTUnwrap(restored.book(id:book.id))
        XCTAssertEqual(loaded.readingPosition,current)
        XCTAssertEqual(loaded.scrollChapterHistory.position(for:rows[0]),prior)
        let returned=try restored.updateReading(expected:loaded,position:prior,bookmark:nil)
        XCTAssertEqual(returned.scrollChapterHistory.position(for:rows[1]),current)
        XCTAssertTrue(returned.completedChapterURLs.isEmpty)
    }

    func testReadingHistorySurvivesShelfDeletion()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db.sqlite"))
        let book=LibraryRecord(fields:["bookUrl":.string("book"),"name":.string("书")])
        let chapter=ChapterRecord(fields:["bookUrl":.string("book"),"url":.string("one"),"index":.integer(0)])
        try store.addBookWithChapters(book,chapters:[chapter])
        _=try store.updateReading(expected:book,position:ReadingPosition(chapterURL:"one",chapterIndex:0,chapterTitle:"一",offset:1),bookmark:nil)
        XCTAssertEqual(try store.readingHistory().first?.seconds,0)
        try store.recordReadingHistory(bookID:"book",chapter:"一",seconds:5)
        try store.recordReadingHistory(bookID:"book",chapter:"一",seconds:10)
        try store.deleteShelf(ids:["book"])
        XCTAssertNil(try store.book(id:"book"))
        let history=try SQLiteSourceStore(file:folder.appendingPathComponent("db.sqlite")).readingHistory()
        XCTAssertEqual(history.first?.title,"书")
        XCTAssertEqual(history.first?.seconds,15)
        XCTAssertThrowsError(try store.recordReadingHistory(bookID:"book",chapter:"一",seconds:61))
    }
    func testSaveResumeAndBookmarkConflict()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db.sqlite"))
        let book=LibraryRecord(fields:["bookUrl":.string("book"),"customTag":.string("keep")])
        let chapter=ChapterRecord(fields:["bookUrl":.string("book"),"url":.string("one"),"index":.integer(0)])
        try store.addBookWithChapters(book,chapters:[chapter])
        let position=ReadingPosition(chapterURL:"one",chapterIndex:0,chapterTitle:"一",offset:42)
        let bookmark=ReadingBookmark(position:position,note:"记录")
        let updated=try store.updateReading(expected:book,position:position,bookmark:.add(bookmark))
        XCTAssertEqual(updated.readingPosition,position)
        XCTAssertEqual(updated.readingBookmarks,[bookmark])
        XCTAssertEqual(updated.fields["customTag"],.string("keep"))
        XCTAssertEqual(try SQLiteSourceStore(file:folder.appendingPathComponent("db.sqlite")).book(id:"book"),updated)
        XCTAssertThrowsError(try store.updateReading(expected:book,position:position,bookmark:nil))
        let edited=try store.updateReading(expected:updated,position:nil,bookmark:.editNote(bookmark.id,"修改后的备注"))
        let item=try XCTUnwrap(edited.readingBookmarks.first)
        XCTAssertEqual(item.id,bookmark.id);XCTAssertEqual(item.position,position);XCTAssertEqual(item.created,bookmark.created);XCTAssertEqual(item.note,"修改后的备注")
        XCTAssertThrowsError(try store.updateReading(expected:edited,position:nil,bookmark:.editNote(UUID(),"不存在")))
        XCTAssertThrowsError(try store.updateReading(expected:edited,position:nil,bookmark:.editNote(bookmark.id,String(repeating:"a",count:2049))))
        XCTAssertEqual(try store.book(id:"book"),edited)
        let removed=try store.updateReading(expected:edited,position:nil,bookmark:.remove(bookmark.id))
        XCTAssertTrue(removed.readingBookmarks.isEmpty)
        XCTAssertEqual(removed.readingPosition,position)
    }
    func testPerBookPageAnimationPreservesPosition()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db.sqlite"))
        let book=LibraryRecord(fields:["bookUrl":.string("book"),"name":.string("书")])
        let chapter=ChapterRecord(fields:["bookUrl":.string("book"),"url":.string("chapter"),"index":.integer(0)])
        try store.addBookWithChapters(book,chapters:[chapter])
        let position=ReadingPosition(chapterURL:"chapter",chapterIndex:0,chapterTitle:"一",offset:12)
        let saved=try store.updateReading(expected:book,position:position,bookmark:nil)
        let updated=try store.setReaderPageAnimation(expected:saved,value:"simulation")
        XCTAssertEqual(updated.readerPageAnimation,"simulation")
        XCTAssertEqual(updated.readingPosition,position)
        XCTAssertThrowsError(try store.setReaderPageAnimation(expected:saved,value:"none"))
        XCTAssertThrowsError(try store.setReaderPageAnimation(expected:updated,value:"invalid"))
        XCTAssertEqual(try store.book(id:"book"),updated)
        let reset=try store.setReaderPageAnimation(expected:updated,value:nil)
        XCTAssertNil(reset.readerPageAnimation)
        XCTAssertEqual(reset.readingPosition,position)
    }
    func testInvalidChapterAndDeletedBook()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db.sqlite"))
        let book=LibraryRecord(fields:["bookUrl":.string("book")])
        try store.addBookWithChapters(book,chapters:[ChapterRecord(fields:["bookUrl":.string("book"),"url":.string("one"),"index":.integer(0)])])
        let wrong=ReadingPosition(chapterURL:"wrong",chapterIndex:0,chapterTitle:"一",offset:42)
        XCTAssertThrowsError(try store.updateReading(expected:book,position:wrong,bookmark:nil))
        XCTAssertEqual(try store.book(id:"book"),book)
        try store.removeBook(id:"book")
        XCTAssertThrowsError(try store.updateReading(expected:book,position:wrong,bookmark:nil))
        XCTAssertNil(try store.book(id:"book"))
    }
}
