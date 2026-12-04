import XCTest
import Foundation
import CoreFoundation
import LocalBookCore
import SigmaCore
import StorageCore

final class TXTTests:XCTestCase{
    func testEncodingBOMAndManual()throws{
        let text="第一章\n閱讀測試"
        let utf16=Data([0xFF,0xFE])+text.data(using:.utf16LittleEndian)!
        let decoded=try TXTEncoding.decode(utf16,as:.automatic)
        XCTAssertEqual(decoded.0,text);XCTAssertEqual(decoded.1,.utf16LE)
        XCTAssertThrowsError(try TXTEncoding.decode(utf16,as:.utf8))
        let gb=Data([0xD6,0xD0,0xCE,0xC4])
        XCTAssertEqual(try TXTEncoding.decode(gb,as:.gb18030).0,"中文")
        XCTAssertEqual(try TXTEncoding.decode(Data([0xA4,0xA4,0xA4,0xE5]),as:.big5).0,"中文")
        XCTAssertThrowsError(try TXTEncoding.decode(Data([0,1,2]),as:.automatic))
    }
    func testHeadingAndPrefacePreserveText()throws{
        let raw="书籍说明\r\n第一章 开始\r\n正文\n第二章 继续\n第二段\n番外：结尾\n结束"
        let sections=try TXTImporter.sections(raw)
        XCTAssertEqual(sections.map(\.title),["第 1 节","第一章 开始","第二章 继续","番外：结尾"])
        XCTAssertEqual(sections.map(\.text).joined(),raw.replacingOccurrences(of:"\r\n",with:"\n"))
    }
    func testCustomHeadingPreservesAllText()throws{
        let raw="preface\nCH1\ntext\nCH22\nend"
        let sections=try TXTImporter.sections(raw,mode:.custom,customHeading:"^CH[0-9]{1,4}$")
        XCTAssertEqual(sections.map(\.title),["第 1 节","CH1","CH22"])
        XCTAssertEqual(sections.map(\.text).joined(),raw)
        XCTAssertThrowsError(try TXTImporter.sections(raw,mode:.custom,customHeading:"(a+)+"))
    }
    func testBlankPreface()throws{
        let raw="\n\n第一章 开始\n正文\n\n"
        let sections=try TXTImporter.sections(raw)
        XCTAssertEqual(sections.map(\.title),["第一章 开始"])
        XCTAssertEqual(sections.map(\.text).joined(),raw)
    }
    func testFixedSplitGraphemes()throws{
        let raw=String(repeating:"中文👨‍👩‍👧‍👦e\u{301}",count:500)
        let sections=try TXTImporter.sections(raw,mode:.fixed,chunkBytes:1024)
        XCTAssertGreaterThan(sections.count,1)
        XCTAssertEqual(sections.map(\.text).joined(),raw)
        XCTAssertTrue(sections.allSatisfy{$0.text.utf8.count<=1024})
        XCTAssertTrue(sections.allSatisfy{!$0.text.hasPrefix("\u{301}")})
    }
    func testDuplicateAndPersistentBodies()async throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let db=folder.appendingPathComponent("reader.sqlite")
        let store=SQLiteSourceStore(file:db),repository=SourceRepository(store:store)
        let data=Data("第一章\n正文\n第二章\n结束".utf8)
        let value=try TXTImporter.prepare(data:data,title:"书")
        XCTAssertTrue(value.book.isLocalText)
        try await TXTImporter.save(value,repository:repository)
        let reopened=SQLiteSourceStore(file:db)
        XCTAssertEqual(try reopened.books(),[value.book])
        XCTAssertEqual(try reopened.chapters(bookID:value.book.id),value.chapters)
        XCTAssertEqual(try reopened.localChapterText(bookID:value.book.id,url:value.chapters[0].url),"第一章\n正文\n")
        let position=ReadingPosition(chapterURL:value.chapters[0].url,chapterIndex:0,chapterTitle:"第一章",offset:2)
        let updated=try reopened.updateReading(expected:value.book,position:position,bookmark:nil)
        do{try await TXTImporter.save(value,repository:repository);XCTFail("expected duplicate rejection")}catch{}
        XCTAssertEqual(try reopened.book(id:value.book.id),updated)
        XCTAssertThrowsError(try reopened.replaceChapters(bookID:value.book.id,chapters:[]))
        XCTAssertEqual(try reopened.localChapterText(bookID:value.book.id,url:value.chapters[0].url),"第一章\n正文\n")
        try reopened.removeBook(id:value.book.id)
        XCTAssertNil(try reopened.localChapterText(bookID:value.book.id,url:value.chapters[0].url))
    }
    func testInvalidBodiesRollBack()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("reader.sqlite"))
        let value=try TXTImporter.prepare(data:Data("正文".utf8),title:"书")
        XCTAssertThrowsError(try store.addBookWithChapters(value.book,chapters:value.chapters,localBodies:[:]))
        XCTAssertTrue(try store.books().isEmpty)
    }
}
