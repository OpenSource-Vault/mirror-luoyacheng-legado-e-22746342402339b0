import XCTest
import Foundation
import ZIPFoundation
import LocalBookCore
import SigmaCore
import StorageCore

final class EPUBTests:XCTestCase{
    private func archive(_ files:[String:Data])throws->Data{
        let archive=try Archive(accessMode:.create)
        for (path,data) in files {
            try archive.addEntry(with:path,type:.file,uncompressedSize:Int64(data.count),compressionMethod:.none){position,size in
                let start=Int(position);return data.subdata(in:start..<min(start+size,data.count))
            }
        }
        return try XCTUnwrap(archive.data)
    }
    private func files(epub3:Bool=true)->[String:Data]{
        let manifest=epub3 ? #"<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>"# : #"<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>"#
        let toc=epub3 ? "" : #" toc="ncx""#
        let package="""
        <package version="\(epub3 ? "3.0":"2.0")" xmlns="http://www.idpf.org/2007/opf" xmlns:dc="http://purl.org/dc/elements/1.1/"><metadata><dc:title>测试书</dc:title><dc:creator>作者</dc:creator></metadata><manifest>\(manifest)<item id="one" href="Text/a.xhtml" media-type="application/xhtml+xml"/><item id="cover" href="Images/cover.png" media-type="image/png" properties="cover-image"/></manifest><spine\(toc)><itemref idref="one"/></spine></package>
        """
        var f=[
            "mimetype":Data("application/epub+zip".utf8),
            "META-INF/container.xml":Data(#"<container><rootfiles><rootfile full-path="OPS/book.opf"/></rootfiles></container>"#.utf8),
            "OPS/book.opf":Data(package.utf8),
            "OPS/nav.xhtml":Data(#"<html><body><nav><a href="Text/a.xhtml#start">目录名称</a></nav></body></html>"#.utf8),
            "OPS/toc.ncx":Data(#"<ncx><navMap><navPoint><navLabel><text>目录名称</text></navLabel><content src="Text/a.xhtml"/></navPoint></navMap></ncx>"#.utf8),
            "OPS/Text/a.xhtml":Data(#"<html><body><p>正文</p><script>BAD</script><img src="../Images/cover.png"/></body></html>"#.utf8)
        ]
        f["OPS/Images/cover.png"]=Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAIAAABLbSncAAAAFElEQVR4nGNssDnBgA0wYRUdtBIAMucBlJBOBUcAAAAASUVORK5CYII=")!
        return f
    }
    func testEPUB3AndImages()throws{
        let value=try EPUBImporter.prepare(data:archive(files()),fallbackTitle:"file")
        XCTAssertEqual(value.book.title,"测试书");XCTAssertEqual(value.book.author,"作者")
        XCTAssertTrue(value.book.isLocalEPUB);XCTAssertEqual(value.chapters.map(\.title),["目录名称"])
        let chapter=try XCTUnwrap(value.chapters.first)
        XCTAssertEqual(value.bodies[chapter.url],"正文")
        XCTAssertEqual(chapter.localImageAssets.count,1)
        XCTAssertNotNil(value.book.localCoverAsset)
        XCTAssertEqual(value.assets.count,1)
    }
    func testMultipleTopLevelTOCAnchors()throws{
        var f=files()
        f["OPS/nav.xhtml"]=Data(#"<html><body><nav><a href="Text/a.xhtml#one">第一节</a><a href="Text/a.xhtml#two">第二节</a></nav></body></html>"#.utf8)
        f["OPS/Text/a.xhtml"]=Data(#"<html><body><p id="one">甲</p><p id="two">乙</p><img src="../Images/cover.png"/></body></html>"#.utf8)
        let value=try EPUBImporter.prepare(data:archive(f),fallbackTitle:"file")
        XCTAssertEqual(value.chapters.map(\.title),["第一节","第二节"])
        XCTAssertEqual(value.bodies[value.chapters[0].url],"甲")
        XCTAssertEqual(value.bodies[value.chapters[1].url],"乙")
        XCTAssertTrue(value.chapters[0].localImageAssets.isEmpty)
        XCTAssertEqual(value.chapters[1].localImageAssets.count,1)
    }
    func testNavigationExcludesPageListAndKeepsSectionIllustrations()throws{
        var f=files()
        f["OPS/nav.xhtml"]=Data(#"<html><body><nav role="doc-pagelist"><a href="Text/a.xhtml#page">23</a></nav><nav role="doc-toc"><a href="Text/a.xhtml#a"> 甲章 </a><a href="Text/a.xhtml#b">乙章</a></nav></body></html>"#.utf8)
        f["OPS/Text/a.xhtml"]=Data(#"<html><body><section><h2 id="a">甲</h2><p id="page">潮来</p></section><section><h2 id="b">乙</h2><p>潮去</p><img src="../Images/cover.png"/></section></body></html>"#.utf8)
        let result=try EPUBImporter.prepare(data:archive(f),fallbackTitle:"file")
        XCTAssertEqual(result.chapters.map(\.title),["甲章","乙章"])
        let first=try XCTUnwrap(result.chapters.first),last=try XCTUnwrap(result.chapters.last)
        let body=try XCTUnwrap(result.bodies[first.url])
        XCTAssertTrue(body.contains("潮来"));XCTAssertFalse(body.contains("潮去"))
        XCTAssertTrue(try XCTUnwrap(result.bodies[last.url]).contains("潮去"))
        XCTAssertTrue(first.localImageAssets.isEmpty);XCTAssertEqual(last.localImageAssets.count,1)
    }
    func testNestedTOCInsideStructuralWrappers() throws {
        var f = files()
        f["OPS/nav.xhtml"] = Data(#"<html><body><nav><ol><li>卷一<ol><li><a href="Text/a.xhtml#a">甲章</a></li><li><a href="Text/a.xhtml#b">乙章</a></li></ol></li></ol></nav></body></html>"#.utf8)
        f["OPS/Text/a.xhtml"] = Data(#"<html><body><div><section><p>序</p><p id="a">甲</p><p id="b">乙</p><img src="../Images/cover.png"/></section></div></body></html>"#.utf8)
        let result = try EPUBImporter.prepare(data:archive(f),fallbackTitle:"file")
        XCTAssertEqual(result.chapters.map(\.title),["甲章","乙章"])
        let first = try XCTUnwrap(result.chapters.first)
        let last = try XCTUnwrap(result.chapters.last)
        XCTAssertEqual(result.bodies[first.url],"序\n\n甲")
        XCTAssertEqual(result.bodies[last.url],"乙")
        XCTAssertTrue(first.localImageAssets.isEmpty)
        XCTAssertEqual(last.localImageAssets.count,1)
    }
    func testStructuredTextPreservesRowsNotesLabelsAndRuby()throws{
        var f=files()
        f["OPS/Text/a.xhtml"]=Data("""
        <html><body><p>海<ruby>风<rp>(</rp><rt>fēng</rt><rp>)</rp></ruby><a epub:type="noteref" href="#n1">一</a></p>
        <table><caption>潮汐</caption><tr><th>季节</th><th>时刻</th></tr><tr><td><p>春</p></td><td>清晨</td></tr></table>
        <ol start="3"><li>东</li><li value="8">西<ul><li>北</li></ul></li></ol>
        <figure><img src="../Images/cover.png" alt="海岸线"><figcaption>图示</figcaption></figure>
        <aside role="doc-footnote" id="n1"><p>脚注正文</p></aside><script>BAD</script></body></html>
        """.utf8)
        let bytes=try archive(f)
        let result=try EPUBImporter.prepare(data:bytes,fallbackTitle:"file")
        let chapter=try XCTUnwrap(result.chapters.first)
        let body=try XCTUnwrap(result.bodies[chapter.url])
        XCTAssertEqual(body.components(separatedBy:"\n").filter{!$0.isEmpty},[
            "海风（fēng）〔一〕","潮汐","季节 ｜ 时刻","春 ｜ 清晨","3. 东","8. 西","• 北",
            "〔插图：海岸线〕","图示","〔注〕","脚注正文"])
        XCTAssertEqual(chapter.localImageAssets.count,1)
        XCTAssertEqual(result.original,bytes)
    }

    func testOnlySpineDocumentsMayBeFootnoteTargets()throws{
        var f=files()
        let opf=String(decoding:f["OPS/book.opf"]!,as:UTF8.self)
            .replacingOccurrences(of:"</manifest>",with:"<item id='notes' href='Text/notes.xhtml' media-type='application/xhtml+xml'/></manifest>")
            .replacingOccurrences(of:"</spine>",with:"<itemref idref='notes'/></spine>")
        f["OPS/book.opf"]=Data(opf.utf8)
        f["OPS/Text/notes.xhtml"]=Data("<html><body><p id='note'>注释</p></body></html>".utf8)
        let preview=try EPUBOriginalPreview(data:archive(f))
        let page=try XCTUnwrap(preview.url(for:0))
        let html=String(decoding:try XCTUnwrap(preview.resource(page)).data,as:UTF8.self)
        XCTAssertTrue(html.hasPrefix("<meta http-equiv=\"Content-Security-Policy\""))
        XCTAssertTrue(html.contains("overflow-x:auto"))
        XCTAssertEqual(preview.pageIndex(for:URL(string:"#local",relativeTo:page)!.absoluteURL),0)
        XCTAssertEqual(preview.pageIndex(for:URL(string:"notes.xhtml#note",relativeTo:page)!.absoluteURL),1)
        for path in ["../nav.xhtml","../Images/cover.png","notes.xhtml?redirect=1","reader-epub://other/OPS/Text/a.xhtml",
                     "file:///OPS/Text/a.xhtml","https://book/OPS/Text/a.xhtml","reader-epub://user@book/OPS/Text/a.xhtml"] {
            XCTAssertNil(preview.pageIndex(for:try XCTUnwrap(URL(string:path,relativeTo:page)?.absoluteURL)),path)
        }
    }
    func testOriginalLayoutResourceIsolation()throws{
        var f=files()
        f["OPS/book.opf"]=Data(String(decoding:f["OPS/book.opf"]!,as:UTF8.self).replacingOccurrences(of:"</manifest>",with:"<item id='css' href='Text/style.css' media-type='text/css'/></manifest>").utf8)
        f["OPS/Text/style.css"]=Data("p { color: red; }".utf8)
        let preview=try EPUBOriginalPreview(data:archive(f))
        let page=try XCTUnwrap(preview.url(for:0))
        XCTAssertEqual(preview.resource(page)?.mime,"text/html")
        XCTAssertTrue(String(decoding:try XCTUnwrap(preview.resource(page)).data,as:UTF8.self).contains("Content-Security-Policy"))
        XCTAssertEqual(preview.resource(URL(string:"reader-epub://book/OPS/Text/style.css")!)?.mime,"text/css")
        XCTAssertNil(preview.resource(URL(string:"https://example.test/OPS/Text/style.css")!))
        XCTAssertNil(preview.resource(URL(string:"reader-epub://book/META-INF/container.xml")!))
    }
    func testEPUB2NCX()throws{
        let value=try EPUBImporter.prepare(data:archive(files(epub3:false)),fallbackTitle:"file")
        XCTAssertEqual(value.chapters.map(\.title),["目录名称"])
    }
    func testRejectTraversalEncryptionAndDTD()throws{
        var f=files();f["../evil"]=Data("x".utf8)
        XCTAssertThrowsError(try EPUBImporter.prepare(data:archive(f),fallbackTitle:"file"))
        f=files();f["META-INF/encryption.xml"]=Data("<encryption/>".utf8)
        XCTAssertThrowsError(try EPUBImporter.prepare(data:archive(f),fallbackTitle:"file"))
        f=files();f["META-INF/container.xml"]=Data("<!DOCTYPE x [<!ENTITY y 'x'>]><container/>".utf8)
        XCTAssertThrowsError(try EPUBImporter.prepare(data:archive(f),fallbackTitle:"file"))
    }
    func testFixedLayoutAndExternalImages()throws{
        var f=files()
        let raw=String(decoding:f["OPS/book.opf"]!,as:UTF8.self).replacingOccurrences(of:"</metadata>",with:"<meta property='rendition:layout'>pre-paginated</meta></metadata>")
        f["OPS/book.opf"]=Data(raw.utf8)
        XCTAssertThrowsError(try EPUBImporter.prepare(data:archive(f),fallbackTitle:"file"))
        f=files()
        f["OPS/Text/a.xhtml"]=Data(#"<html><body><p>正文</p><img src="https://example.test/image.png"/></body></html>"#.utf8)
        let value=try EPUBImporter.prepare(data:archive(f),fallbackTitle:"file")
        XCTAssertTrue(value.chapters[0].localImageAssets.isEmpty)
        XCTAssertEqual(value.skippedImages,1)
    }
    func testReconstructedEPUBRoundTrip()throws{
        let value=try EPUBImporter.prepare(data:archive(files()),fallbackTitle:"file")
        let exported=try EPUBExporter.build(book:value.book,chapters:value.chapters,bodies:value.bodies,assets:value.assets)
        let zip=try Archive(data:exported,accessMode:.read)
        XCTAssertEqual(Array(zip).first?.path,"mimetype")
        let reopened=try EPUBImporter.prepare(data:exported,fallbackTitle:"export")
        XCTAssertEqual(reopened.book.title,value.book.title)
        XCTAssertEqual(reopened.book.author,value.book.author)
        XCTAssertEqual(reopened.chapters.map(\.title),value.chapters.map(\.title))
        XCTAssertTrue(reopened.bodies.values.first?.contains("正文")==true)
        XCTAssertEqual(reopened.assets.count,1)
        XCTAssertThrowsError(try EPUBExporter.build(book:value.book,chapters:value.chapters,bodies:[:],assets:value.assets))
    }
    func testPersistenceAndCascade()async throws{
        let value=try EPUBImporter.prepare(data:archive(files()),fallbackTitle:"file")
        let folder=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer{try? FileManager.default.removeItem(at:folder)}
        let store=SQLiteSourceStore(file:folder.appendingPathComponent("db.sqlite")),repo=SourceRepository(store:store)
        try await EPUBImporter.save(value,repository:repo)
        let cover=try XCTUnwrap(value.book.localCoverAsset)
        XCTAssertEqual(try store.localAsset(bookID:value.book.id,id:cover),value.assets[cover])
        XCTAssertEqual(try store.originalEPUB(bookID:value.book.id),value.original)
        let backup=try store.exportBackup()
        let other=SQLiteSourceStore(file:folder.appendingPathComponent("restored.sqlite"))
        _=try other.restoreBackup(backup,preview:other.previewBackup(backup))
        XCTAssertEqual(try other.originalEPUB(bookID:value.book.id),value.original)
        XCTAssertEqual(try store.localChapterText(bookID:value.book.id,url:value.chapters[0].url),"正文")
        try store.removeBook(id:value.book.id)
        XCTAssertNil(try store.localAsset(bookID:value.book.id,id:cover))
        XCTAssertNil(try store.originalEPUB(bookID:value.book.id))
    }
}
