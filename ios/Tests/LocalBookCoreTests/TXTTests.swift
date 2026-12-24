import XCTest
import Foundation
import CoreFoundation
import LocalBookCore
import SigmaCore
import StorageCore

final class TXTTests:XCTestCase{
    func testUTF32BOMBeforeUTF16AndRejectTruncatedUnit()throws{
        let text="第一章 过海\n\n海风和帆船⛵在远方。"
        let cases:[(Data,String.Encoding,TXTEncoding)]=[
            (Data([0xff,0xfe,0,0]),.utf32LittleEndian,.utf32LE),
            (Data([0,0,0xfe,0xff]),.utf32BigEndian,.utf32BE)]
        for (mark,encoding,kind) in cases{
            let data=try mark+XCTUnwrap(text.data(using:encoding))
            let decoded=try TXTEncoding.decode(data,as:.automatic)
            XCTAssertEqual(decoded.1,kind);XCTAssertEqual(decoded.0,text)
            XCTAssertThrowsError(try TXTEncoding.decode(data,as:.utf16LE))
            XCTAssertThrowsError(try TXTEncoding.decode(Data(data.dropLast()),as:.automatic))
        }
    }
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
    func testBOMLessUnicodeBothByteOrdersAndLongLines() throws {
        let text = "Chapter 1\n远航\n" + String(repeating:"甲乙🌊\n",count:800)
        for encoding in [String.Encoding.utf16LittleEndian, .utf16BigEndian] {
            let data = try XCTUnwrap(text.data(using:encoding))
            let (value, detected) = try TXTEncoding.decode(data,as:.automatic)
            XCTAssertEqual(value,text)
            XCTAssertEqual(detected,encoding == .utf16LittleEndian ? .utf16LE : .utf16BE)
            let parts = try TXTImporter.sections(value,mode:.fixed,chunkBytes:1024)
            XCTAssertEqual(parts.map(\.text).joined(),text)
            XCTAssertGreaterThan(parts.count,1)
        }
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
    func testChineseCustomHeading()throws{
        let raw="说明\n第一章\n正文\n第十二章\n结束"
        let sections=try TXTImporter.sections(raw,mode:.custom,customHeading:"^第[一二三四五六七八九十]{1,4}章$")
        XCTAssertEqual(sections.map(\.title),["第 1 节","第一章","第十二章"])
        XCTAssertEqual(sections.map(\.text).joined(),raw)
    }
    func testOriginalTXTBackupAndCascade()async throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db")),repo=SourceRepository(store:store)
        let original=Data([0xff,0xfe])+"第一章\r\n正文".data(using:.utf16LittleEndian)!
        let value=try TXTImporter.prepare(data:original,title:"书")
        try await TXTImporter.save(value,repository:repo)
        XCTAssertEqual(try store.originalTXT(bookID:value.book.id),original)
        XCTAssertEqual(try store.storageUsage().originalBytes,Int64(original.count))
        let other=SQLiteSourceStore(file:folder.appendingPathComponent("restored")),backup=try store.exportBackup()
        _=try other.restoreBackup(backup,preview:other.previewBackup(backup))
        XCTAssertEqual(try other.originalTXT(bookID:value.book.id),original)
        XCTAssertThrowsError(try other.addBookWithChapters(value.book,chapters:value.chapters,localBodies:value.bodies,originalTXT:Data("wrong".utf8)))
        try other.removeBook(id:value.book.id)
        XCTAssertNil(try other.originalTXT(bookID:value.book.id))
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
    func testRechapterRetainsOriginalAndPosition()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("reader.sqlite"))
        let data=Data("第一章\n正文\n第二章\n结束".utf8)
        let old=try TXTImporter.prepare(data:data,title:"书"),new=try TXTImporter.prepare(data:data,title:"书",mode:.fixed)
        try store.addBookWithChapters(old.book,chapters:old.chapters,localBodies:old.bodies,originalTXT:data)
        let target=old.chapters[1],body=old.bodies[target.url]!
        let position=ReadingPosition(chapterURL:target.url,chapterIndex:target.index,chapterTitle:target.title,offset:2,contentDigest:BackupFormat.digest(Data(body.utf8)))
        let updated=try store.updateReading(expected:old.book,position:position,bookmark:.add(ReadingBookmark(position:position)))
        let result=try store.rechapterTXT(expected:updated,chapters:new.chapters,bodies:new.bodies,encoding:new.encoding.rawValue)
        XCTAssertEqual(try store.originalTXT(bookID:old.book.id),data)
        XCTAssertEqual(try store.chapters(bookID:old.book.id),new.chapters)
        XCTAssertEqual(result.readingBookmarks.count,1)
        XCTAssertEqual(result.characterOffset,old.bodies[old.chapters[0].url]!.utf16.count+2)
        XCTAssertThrowsError(try store.rechapterTXT(expected:updated,chapters:old.chapters,bodies:old.bodies,encoding:old.encoding.rawValue))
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

final class OriginalTXTTOCRuleTests:XCTestCase{
    func testUpstreamDefaultsAndPatternSelection()throws{
        XCTAssertEqual(OriginalTXTTOCRule.defaults.count,26)
        let rule=OriginalTXTTOCRule(id:100,name:"标题",rule:"^CH[0-9]{1,4}$",serialNumber:0)
        let input="前言\nCH1\n"+String(repeating:"文",count:1100)+"\nCH2\n第二章正文"
        let chosen=try XCTUnwrap(OriginalTXTTOCRule.best(in:input,rules:[rule]))
        let sections=try TXTImporter.originalSections(input,rule:chosen)
        XCTAssertEqual(sections.map(\.title),["前言","CH1","CH2"])
        XCTAssertEqual(sections.map(\.text).joined(),input)
        XCTAssertNil(OriginalTXTTOCRule.best(in:input,rules:[]))
    }
}
