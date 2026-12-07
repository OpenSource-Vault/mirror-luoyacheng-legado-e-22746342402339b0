import XCTest
import Foundation
import BackupCore
import StorageCore
import SigmaCore
import SourceCore

final class BackupTests:XCTestCase{
    private func store(_ folder:URL,_ name:String)->SQLiteSourceStore{SQLiteSourceStore(file:folder.appendingPathComponent(name).appendingPathComponent("db"))}
    func testRoundTripAndSafety()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let first=store(folder,"first"),second=store(folder,"second")
        let src=try SourceCodec.decode(Data(#"{"sourceUrl":"https://example.test/rss","sourceName":"RSS"}"#.utf8))[0]
        _=try first.merge([src])
        let article=FeedArticle(id:String(repeating:"a",count:64),sourceID:src.id,title:"订阅",body:"正文",link:nil,dateLabel:"",favorite:true)
        try first.mergeFeed(expected:src,incoming:[article]);try first.setFeedState(sourceID:src.id,id:article.id,read:true,favorite:true)
        let book=LibraryRecord(fields:["bookUrl":.string("reader-local://txt/hash"),"origin":.string("reader-local-txt"),"readerLocalFormat":.string("txt"),"name":.string("书")])
        let chapter=ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string("chapter"),"index":.integer(0)])
        try first.addBookWithChapters(book,chapters:[chapter],localBodies:["chapter":"本地正文"])
        let data=try first.exportBackup()
        XCTAssertEqual(try BackupFormat.inspect(data).savedBodies,1)
        let prior=try second.exportBackup(),preview=try second.previewBackup(data)
        _=try second.restoreBackup(data,preview:preview)
        XCTAssertEqual(try first.exportBackup(),try second.exportBackup())
        XCTAssertEqual(try second.localChapterText(bookID:book.id,url:"chapter"),"本地正文")
        XCTAssertTrue(try second.feedArticles()[0].favorite)
        XCTAssertEqual(try second.safetyBackup(),prior)
    }
    func testCorruptionAndConflict()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let db=store(folder,"db")
        let data=try db.exportBackup()
        var corrupt=data;corrupt[corrupt.count-1]^=1
        XCTAssertThrowsError(try BackupFormat.inspect(corrupt))
        let preview=try db.previewBackup(data)
        let source=try SourceCodec.decode(Data(#"{"bookSourceUrl":"https://example.test"}"#.utf8))[0]
        _=try db.merge([source])
        XCTAssertThrowsError(try db.restoreBackup(data,preview:preview))
        XCTAssertEqual(try db.load(),[source])
    }
    func testReplacementAndOfflineBody()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let db=store(folder,"db"),other=store(folder,"other")
        let book=LibraryRecord(fields:["bookUrl":.string("book"),"origin":.string("https://example.test"),"name":.string("书")])
        let chapter=ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string("one"),"index":.integer(0)])
        try db.addBookWithChapters(book,chapters:[chapter])
        let job=OfflineJob(bookID:book.id,origin:"https://example.test",urls:["one"])
        try db.setOfflineJob(job);try db.saveOffline(OfflineChapter(title:"一",text:"正文"),chapter:chapter,job:job)
        let old=LibraryRecord(fields:["bookUrl":.string("old")])
        try other.saveBook(old)
        let previous=try other.exportBackup(),data=try db.exportBackup()
        _=try other.restoreBackup(data,preview:other.previewBackup(data))
        XCTAssertNil(try other.book(id:"old"))
        XCTAssertEqual(try other.offlineJob(bookID:book.id),job)
        XCTAssertEqual(try other.offlineChapter(bookID:book.id,url:"one")?.text,"正文")
        let safety=try other.safetyBackup()
        XCTAssertEqual(safety,previous)
        _=try other.restoreBackup(safety,preview:other.previewBackup(safety))
        XCTAssertEqual(try other.books(),[old])
    }
    func testAuthenticatedBackupEncryption()throws{
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let raw=try store(folder,"db").exportBackup()
        let password="fixture-only-strong-password"
        let first=try EncryptedBackup.seal(raw,password:password)
        let second=try EncryptedBackup.seal(raw,password:password)
        XCTAssertNotEqual(first,second);XCTAssertTrue(EncryptedBackup.isEncrypted(first))
        XCTAssertEqual(try EncryptedBackup.open(first,password:password),raw)
        XCTAssertThrowsError(try EncryptedBackup.open(first,password:"incorrect-password"))
        var altered=first;altered[altered.count-1]^=1
        XCTAssertThrowsError(try EncryptedBackup.open(altered,password:password))
        XCTAssertThrowsError(try EncryptedBackup.seal(raw,password:"short"))
    }
    func testDAVDirectoryListing()throws{
        let directory=try WebDAVDirectory(address:"https://example.test/dav/",username:"u",password:"p")
        XCTAssertEqual(directory.request().httpMethod,"PROPFIND")
        XCTAssertEqual(directory.request().value(forHTTPHeaderField:"Depth"),"1")
        let xml=#"<d:multistatus xmlns:d="DAV:"><d:response><d:href>/dav/one.readerbackup</d:href><d:propstat><d:prop><d:getcontentlength>12</d:getcontentlength><d:resourcetype/></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response><d:response><d:href>https://evil.test/dav/two.readerbackup</d:href><d:propstat><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response><d:response><d:href>/other/three.readerbackup</d:href><d:propstat><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>"#
        let entries=try directory.parse(Data(xml.utf8))
        XCTAssertEqual(entries.map(\.name),["one.readerbackup"])
        XCTAssertEqual(entries.first?.size,12)
        XCTAssertThrowsError(try directory.parse(Data("<!DOCTYPE x><x/>".utf8)))
    }
    func testBookExportEndpointRequiresExplicitPurpose()throws{
        XCTAssertThrowsError(try WebDAVEndpoint(address:"https://example.test/book.epub"))
        let endpoint=try WebDAVEndpoint(address:"https://example.test/book.epub",allowBookExport:true)
        XCTAssertEqual(try endpoint.request(method:"PUT",data:Data([1])).value(forHTTPHeaderField:"If-None-Match"),"*")
        XCTAssertThrowsError(try WebDAVEndpoint(address:"http://example.test/book.epub",allowBookExport:true))
        XCTAssertThrowsError(try WebDAVEndpoint(address:"https://example.test/book.readerbackup",allowBookExport:true))
    }
    func testDAVRequests()throws{
        let endpoint=try WebDAVEndpoint(address:"https://example.test/dav/one.readerbackup",username:"u",password:"p")
        let request=try endpoint.request(method:"PUT",data:Data([1]))
        XCTAssertEqual(request.value(forHTTPHeaderField:"If-None-Match"),"*")
        XCTAssertEqual(request.value(forHTTPHeaderField:"Authorization"),"Basic dTpw")
        XCTAssertThrowsError(try WebDAVEndpoint(address:"http://example.test/one.readerbackup"))
        XCTAssertThrowsError(try WebDAVEndpoint(address:"https://u:p@example.test/one.readerbackup"))
        XCTAssertThrowsError(try endpoint.request(method:"DELETE"))
    }
}

final class BookProgressTransferTests:XCTestCase{
    func testRoundtripAndExactChapterIdentity()throws{
        let book=LibraryRecord(fields:["bookUrl":.string("book"),"name":.string("书")])
        let position=ReadingPosition(chapterURL:"chapter",chapterIndex:0,chapterTitle:"章",offset:10)
        let current=try book.updatingReading(position:position)
        let value=try BookProgressTransfer(book:current)
        XCTAssertEqual(try BookProgressTransfer.decode(value.data()),value)
        let chapter=ChapterRecord(fields:["bookUrl":.string("book"),"url":.string("chapter"),"title":.string("章"),"index":.integer(0)])
        XCTAssertEqual(try value.target(book:book,chapters:[chapter]),position)
        XCTAssertThrowsError(try value.target(book:book,chapters:[]))
        XCTAssertThrowsError(try value.target(book:LibraryRecord(fields:["bookUrl":.string("other")]),chapters:[chapter]))
        XCTAssertNoThrow(try WebDAVEndpoint(address:"https://example.test/book.readerprogress"))
    }
}
