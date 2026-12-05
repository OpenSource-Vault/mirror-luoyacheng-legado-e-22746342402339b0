import XCTest
import Foundation
import SigmaCore
import StorageCore
final class OriginalChapterEditTests:XCTestCase{
    func testEditPersistenceAndConflict()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db.sqlite"))
        let book=LibraryRecord(fields:["bookUrl":.string("book"),"name":.string("书"),"durChapterPos":.integer(10)])
        try store.addBookWithChapters(book,chapters:[ChapterRecord(fields:["bookUrl":.string("book"),"url":.string("chapter"),"index":.integer(0)])])
        let edit=OriginalChapterEdit(title:"修改标题",text:"修改正文")
        let changed=try store.editChapter(expected:book,url:"chapter",edit:edit)
        XCTAssertEqual(changed.chapterEdits["chapter"],edit)
        XCTAssertEqual(changed.characterOffset,10)
        XCTAssertThrowsError(try store.editChapter(expected:book,url:"chapter",edit:nil))
        XCTAssertThrowsError(try store.editChapter(expected:changed,url:"missing",edit:edit))
        let reopened=SQLiteSourceStore(file:store.file)
        XCTAssertEqual(try reopened.book(id:"book")?.chapterEdits["chapter"],edit)
        let restored=try reopened.editChapter(expected:changed,url:"chapter",edit:nil)
        XCTAssertTrue(restored.chapterEdits.isEmpty)
    }
}
