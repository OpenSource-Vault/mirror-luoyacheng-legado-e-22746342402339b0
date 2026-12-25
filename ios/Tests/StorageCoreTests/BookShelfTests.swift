import XCTest
import Foundation
import SigmaCore
import StorageCore

final class BookShelfTests:XCTestCase {
    func testStaleGroupEditorCannotOverwriteAnotherSelection() throws {
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("reader.sqlite"))
        let book=LibraryRecord(fields:["bookUrl":.string("book"),"name":.string("远航")])
        let chapter=ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string("c"),"index":.integer(0)])
        let initial=try ShelfQuery.updatingGroups(book,groups:["在读"],change:.replace)
        try store.addBookWithChapters(initial,chapters:[chapter])
        try store.changeShelfGroups(ids:[book.id],groups:["读完"],change:.replace,expectedGroups:[book.id:["在读"]])
        XCTAssertThrowsError(try store.changeShelfGroups(ids:[book.id],groups:[],change:.replace,expectedGroups:[book.id:["在读"]]))
        XCTAssertEqual(try store.book(id:book.id)?.shelfGroups,["读完"])
    }
    func testFullBookDownloadSelectionOverThousand()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("reader.sqlite"))
        let book=LibraryRecord(fields:["bookUrl":.string("https://example.test/book"),"origin":.string("https://example.test"),"name":.string("长篇")])
        let chapters=(0..<1201).map{index in
            ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string("https://example.test/chapter/\(index)"),"index":.integer(Int64(index))])
        }
        try store.addBookWithChapters(book,chapters:chapters)
        let job=OfflineJob(bookID:book.id,origin:"https://example.test",urls:chapters.map(\.url))
        try store.setOfflineJob(job)
        XCTAssertEqual(try store.offlineJob(bookID:book.id),job)
        try store.saveOffline(OfflineChapter(title:"末章",text:"正文"),chapter:chapters[1200],job:job)
        XCTAssertEqual(try store.offlineURLs(bookID:book.id),Set([chapters[1200].url]))
        XCTAssertThrowsError(try store.setOfflineJob(OfflineJob(bookID:book.id,origin:job.origin,urls:job.urls+["https://example.test/missing"])))
        try store.setShelfCover(bookID:book.id,url:"https://images.example.test/cover.jpg")
        XCTAssertEqual(try store.book(id:book.id)?.fields["readerCoverOverride"],.string("https://images.example.test/cover.jpg"))
        XCTAssertThrowsError(try store.setShelfCover(bookID:book.id,url:"http://example.test/cover.jpg"))
        try store.setShelfCover(bookID:book.id,url:nil)
        XCTAssertNil(try store.book(id:book.id)?.fields["readerCoverOverride"])
        let baseline=try XCTUnwrap(store.book(id:book.id))
        let completed=ReadingPosition(chapterURL:chapters[2].url,chapterIndex:2,chapterTitle:"第三章",offset:0)
        let updated=try store.updateReading(expected:baseline,position:nil,bookmark:nil,completedChapter:completed)
        XCTAssertEqual(updated.completedChapterURLs,Set([chapters[2].url]))
        XCTAssertFalse(updated.completedChapterURLs.contains(chapters[1].url))
        let missing=ReadingPosition(chapterURL:"missing",chapterIndex:99,chapterTitle:"不存在",offset:0)
        XCTAssertThrowsError(try store.updateReading(expected:updated,position:nil,bookmark:nil,completedChapter:missing))
    }

    func testOriginalSixShelfSortsAndStableTies(){
        func book(_ id:String,_ name:String,_ author:String,_ read:Int64,_ update:Int64,_ order:Int64)->LibraryRecord{
            LibraryRecord(fields:["bookUrl":.string(id),"name":.string(name),"author":.string(author),
                "durChapterTime":.integer(read),"latestChapterTime":.integer(update),"order":.integer(order)])
        }
        let a=book("a","B","C",10,40,2),b=book("b","A","B",30,20,3),c=book("c","C","A",20,50,1)
        let values=[a,b,c]
        XCTAssertEqual(OriginalShelfSort.recent.apply(values).map(\.id),["b","c","a"])
        XCTAssertEqual(OriginalShelfSort.latest.apply(values).map(\.id),["c","a","b"])
        XCTAssertEqual(OriginalShelfSort.title.apply(values).map(\.id),["b","a","c"])
        XCTAssertEqual(OriginalShelfSort.manual.apply(values).map(\.id),["c","a","b"])
        XCTAssertEqual(OriginalShelfSort.combined.apply(values).map(\.id),["c","a","b"])
        XCTAssertEqual(OriginalShelfSort.author.apply(values).map(\.id),["c","b","a"])
        XCTAssertEqual((0...5).compactMap(OriginalShelfSort.init(androidCode:)),OriginalShelfSort.allCases)
        XCTAssertNil(OriginalShelfSort(androidCode:-1))
        let tied=book("d","A","B",30,20,3)
        XCTAssertEqual(OriginalShelfSort.recent.apply([tied,b]).map(\.id),["d","b"])
    }

    func testOriginalUnreadAndTransactionalManualOrder()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db.sqlite"))
        let a=LibraryRecord(fields:["bookUrl":.string("a"),"name":.string("A"),"order":.integer(0),
            "totalChapterNum":.integer(10),"durChapterIndex":.integer(2)])
        let b=LibraryRecord(fields:["bookUrl":.string("b"),"name":.string("B"),"order":.integer(1),
            "totalChapterNum":.integer(10),"durChapterIndex":.integer(9)])
        XCTAssertEqual(OriginalShelfReadStatus.unread(a),7)
        XCTAssertEqual(OriginalShelfReadStatus.unread(b),0)
        try store.saveBook(a);try store.saveBook(b)
        var latest=a.fields;latest["durChapterPos"] = .integer(55);latest["unknown"] = .string("keep")
        try store.saveBook(LibraryRecord(fields:latest))
        try store.reorderShelf(expected:[a,b],orderedIDs:["b","a"])
        XCTAssertEqual(try store.book(id:"a")?.fields["order"],.integer(1))
        XCTAssertEqual(try store.book(id:"a")?.characterOffset,55)
        XCTAssertEqual(try store.book(id:"a")?.fields["unknown"],.string("keep"))
        XCTAssertEqual(try store.book(id:"b")?.fields["order"],.integer(0))
        XCTAssertThrowsError(try store.reorderShelf(expected:[a,b],orderedIDs:["a","b"]))
        XCTAssertEqual(try store.book(id:"b")?.fields["order"],.integer(0))
        XCTAssertThrowsError(try store.reorderShelf(expected:[a,b],orderedIDs:["a","a"]))
    }
    func testOriginalAndroidGroupMaskAndMerge()throws{
        let groups=Data(#"[{"groupId":-1,"groupName":"全部"},{"groupId":2,"groupName":"B","order":2,"show":false},{"groupId":1,"groupName":"A","order":1,"bookSort":4},{"groupId":-9223372036854775808,"groupName":"高位","order":3}]"#.utf8)
        let books=Data(#"[{"bookUrl":"one","group":3},{"bookUrl":"two","group":-9223372036854775807},{"bookUrl":"missing","group":4}]"#.utf8)
        let plan=try OriginalShelfGroupImportPlan.decode(groupData:groups,bookData:books)
        XCTAssertEqual(plan.groups.map(\.name),["A","B","高位"])
        XCTAssertEqual(plan.groups.first?.sort,.combined)
        XCTAssertEqual(plan.memberships["one"],["A","B"])
        XCTAssertEqual(plan.memberships["two"],["A","高位"])
        XCTAssertEqual(plan.unknownMaskBooks,1)
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db.sqlite"))
        let original=LibraryRecord(fields:["bookUrl":.string("one"),"name":.string("本地已有"),"durChapterPos":.integer(8)])
        try store.saveBook(original);try store.moveShelf(ids:["one"],group:"现有")
        let baseline=try XCTUnwrap(store.book(id:"one"))
        XCTAssertEqual(try store.mergeOriginalShelfGroups(plan,expected:[baseline]),1)
        let merged=try XCTUnwrap(store.book(id:"one"))
        XCTAssertEqual(Set(merged.shelfGroups),Set(["现有","A","B"]))
        XCTAssertEqual(merged.characterOffset,8)
        XCTAssertNil(try store.book(id:"missing"))
        XCTAssertThrowsError(try store.mergeOriginalShelfGroups(plan,expected:[baseline]))
        let invalid=Data(#"[{"groupId":3,"groupName":"非法"}]"#.utf8)
        XCTAssertThrowsError(try OriginalShelfGroupImportPlan.decode(groupData:invalid,bookData:books))
    }
    func testBatchGroupMoveRollsBackAndPreservesFields()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("reader.sqlite"))
        for id in ["a","b"]{
            let book=LibraryRecord(fields:["bookUrl":.string(id),"name":.string(id),"unknown":.string("keep"),"durChapterPos":.integer(10)])
            let chapter=ChapterRecord(fields:["bookUrl":.string(id),"url":.string("chapter-"+id),"index":.integer(0)])
            try store.addBookWithChapters(book,chapters:[chapter])
        }
        XCTAssertThrowsError(try store.moveShelf(ids:["a","z"],group:"新组"))
        XCTAssertEqual(try store.book(id:"a")?.shelfGroup,"")
        try store.moveShelf(ids:["a","b"],group:" 新组 ")
        for id in ["a","b"]{
            let book=try XCTUnwrap(store.book(id:id))
            XCTAssertEqual(book.shelfGroup,"新组");XCTAssertEqual(book.fields["unknown"],.string("keep"));XCTAssertEqual(book.characterOffset,10)
            XCTAssertEqual(try store.chapters(bookID:id).count,1)
        }
        try store.moveShelf(ids:["a"],group:"")
        XCTAssertEqual(try store.book(id:"a")?.shelfGroup,"")
    }
    func testMultipleGroupsAndLegacyCompatibility()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("reader.sqlite"))
        let book=LibraryRecord(fields:["bookUrl":.string("a"),"name":.string("书"),"readerShelfGroup":.string("旧组")])
        let chapter=ChapterRecord(fields:["bookUrl":.string("a"),"url":.string("one"),"index":.integer(0)])
        try store.addBookWithChapters(book,chapters:[chapter])
        XCTAssertEqual(book.shelfGroups,["旧组"])
        try store.changeShelfGroups(ids:["a"],groups:["新组","旧组"],change:.add)
        let updated=try XCTUnwrap(store.book(id:"a"))
        XCTAssertEqual(updated.shelfGroups,["旧组","新组"])
        XCTAssertEqual(ShelfQuery.filter([updated],group:"新组"),[updated])
        XCTAssertEqual(ShelfQuery.filter([updated],keyword:"新组"),[updated])
        XCTAssertThrowsError(try store.changeShelfGroups(ids:["a","missing"],groups:["第三组"],change:.add))
        XCTAssertEqual(try store.book(id:"a"),updated)
        try store.changeShelfGroups(ids:["a"],groups:["旧组"],change:.remove)
        XCTAssertEqual(try store.book(id:"a")?.shelfGroups,["新组"])
    }
    func testOriginalShelfExchangeAndGroupRename()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("reader.sqlite"))
        let book=LibraryRecord(fields:["bookUrl":.string("a"),"name":.string("书"),"author":.string("作者"),"intro":.string("简介"),"durChapterPos":.integer(12)])
        try store.addBookWithChapters(book,chapters:[ChapterRecord(fields:["bookUrl":.string("a"),"url":.string("one"),"index":.integer(0)])])
        try store.changeShelfGroups(ids:["a"],groups:["旧组","保留"],change:.replace)
        try store.renameShelfGroup("旧组",to:"新组")
        try store.setShelfCanUpdate(ids:["a"],enabled:false)
        let result=try XCTUnwrap(store.book(id:"a"))
        XCTAssertEqual(result.shelfGroups,["新组","保留"])
        XCTAssertEqual(result.characterOffset,12)
        XCTAssertEqual(result.fields["canUpdate"],.bool(false))
        XCTAssertThrowsError(try store.setShelfCanUpdate(ids:["a","missing"],enabled:true))
        XCTAssertEqual(try store.book(id:"a")?.fields["canUpdate"],.bool(false))
        let data=try OriginalShelfEntry.encode([result])
        XCTAssertEqual(try OriginalShelfEntry.decode(data),[OriginalShelfEntry(name:"书",author:"作者",intro:"简介")])
        XCTAssertFalse(String(decoding:data,as:UTF8.self).contains("bookUrl"))
    }
    func testForegroundRefreshDuePolicy()throws{
        let now=Date(timeIntervalSince1970:100_000)
        let a=LibraryRecord(fields:["bookUrl":.string("a")])
        let b=LibraryRecord(fields:["bookUrl":.string("b"),"readerLastAutoRefreshAttempt":.integer(99_999)])
        let c=LibraryRecord(fields:["bookUrl":.string("c"),"canUpdate":.bool(false)])
        XCTAssertEqual(ShelfRefreshPolicy.due([b,c,a],now:now,intervalHours:6),[a])
        XCTAssertTrue(ShelfRefreshPolicy.due([a],now:now,intervalHours:1).isEmpty)
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("reader.sqlite"))
        try store.addBookWithChapters(a,chapters:[ChapterRecord(fields:["bookUrl":.string("a"),"url":.string("one"),"index":.integer(0)])])
        let attempted=try store.markAutoRefreshAttempt(bookID:"a",now:now)
        XCTAssertEqual(attempted.fields["readerLastAutoRefreshAttempt"],.integer(100_000))
        XCTAssertTrue(ShelfRefreshPolicy.due([attempted],now:now,intervalHours:6).isEmpty)
    }
    func testAutoRefreshDoesNotInvalidateNewOfflineJob()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("reader.sqlite"))
        let book=LibraryRecord(fields:["bookUrl":.string("a"),"origin":.string("source")])
        let chapter=ChapterRecord(fields:["bookUrl":.string("a"),"url":.string("one"),"index":.integer(0)])
        try store.addBookWithChapters(book,chapters:[chapter])
        let baseline=try store.markAutoRefreshAttempt(bookID:"a",now:Date(timeIntervalSince1970:100_000))
        let job=OfflineJob(bookID:"a",origin:"source",urls:["one"])
        try store.setOfflineJob(job)
        let next=ChapterRecord(fields:["bookUrl":.string("a"),"url":.string("two"),"index":.integer(0)])
        XCTAssertThrowsError(try store.replaceChapters(bookID:"a",chapters:[next],expected:baseline,refreshed:baseline,preserveOfflineJob:true))
        XCTAssertEqual(try store.offlineJob(bookID:"a"),job)
        XCTAssertEqual(try store.chapters(bookID:"a"),[chapter])
        XCTAssertEqual(try store.book(id:"a"),baseline)
        try store.clearOffline(bookID:"a",removeContent:false)
        try store.replaceChapters(bookID:"a",chapters:[next],expected:baseline,refreshed:baseline,preserveOfflineJob:true)
        XCTAssertEqual(try store.chapters(bookID:"a"),[next])
    }
    func testReadingHistoryOnlyContainsBooksWithPosition()throws{
        let base=LibraryRecord(fields:["bookUrl":.string("a"),"name":.string("A")])
        let read=try base.updatingReading(position:ReadingPosition(chapterURL:"one",chapterIndex:0,chapterTitle:"一",offset:3))
        let unopened=LibraryRecord(fields:["bookUrl":.string("b"),"durChapterTime":.integer(100)])
        XCTAssertEqual(ShelfReadingHistory.entries([base,unopened,read]),[read])
        XCTAssertTrue(ShelfReadingHistory.entries([read],limit:0).isEmpty)
    }
    func testAddingExistingGroupAtCapacity()throws{
        let book=LibraryRecord(fields:["bookUrl":.string("book")])
        let names=(1...32).map{"分组\($0)"}
        let full=try ShelfQuery.updatingGroups(book,groups:names,change:.replace)
        let same=try ShelfQuery.updatingGroups(full,groups:[names[0]],change:.add)
        XCTAssertEqual(same.shelfGroups,names)
        XCTAssertThrowsError(try ShelfQuery.updatingGroups(full,groups:["额外"],change:.add))
    }
    func testAtomicInsertAndNoOverwrite()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("reader.sqlite"))
        let book=LibraryRecord(fields:["bookUrl":.string("book"),"name":.string("original"),"durChapterIndex":.integer(3)])
        let chapter=ChapterRecord(fields:["bookUrl":.string("book"),"url":.string("chapter"),"title":.string("one"),"index":.integer(0)])
        XCTAssertThrowsError(try store.addBookWithChapters(book,chapters:[]))
        XCTAssertTrue(try store.books().isEmpty)
        try store.addBookWithChapters(book,chapters:[chapter])
        XCTAssertThrowsError(try store.addBookWithChapters(LibraryRecord(fields:["bookUrl":.string("book"),"name":.string("replacement")]),chapters:[chapter]))
        XCTAssertEqual(try store.books(),[book])
        XCTAssertEqual(try store.chapters(bookID:"book"),[chapter])
    }
}
