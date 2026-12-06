import XCTest
import Foundation
import VideoCore
import SigmaCore
import SourceCore
import NetworkCore
import BookSearchCore

final class VideoTests:XCTestCase{
    private func box(_ tag:String,_ content:Data)->Data{
        var size=UInt32(content.count+8).bigEndian
        return Data(bytes:&size,count:4)+Data(tag.utf8)+content
    }
    private func movie(external:Bool=false)->Data{
        let url=box("url ",Data([0,0,0,external ? 0:1]))
        let dref=box("dref",Data([0,0,0,0,0,0,0,1])+url)
        return box("ftyp",Data("isom0000".utf8))+box("moov",box("trak",box("mdia",box("minf",box("dinf",dref)))))+box("mdat",Data([1,2,3]))
    }
    func testStoredManifestPOSTRequiresExplicitGrant()throws{
        let source=try SourceCodec.decode(JSONSerialization.data(withJSONObject:["bookSourceUrl":"https://example.test","bookSourceType":4,"ruleContent":["content":"$.video"]]))[0]
        let book=LibraryRecord(fields:["bookUrl":.string("https://example.test/book"),"origin":.string(source.url),"readerMediaType":.integer(4)])
        let chapter=ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string("https://example.test/chapter"),"index":.integer(0),"readerChapterRequestRule":.string(#"https://example.test/chapter,{"method":"POST","body":"id=1"}"#)])
        let origin=try XCTUnwrap(HTTPSOrigin(URL(string:source.url)!))
        XCTAssertThrowsError(try VideoPlan(source:source,book:book,chapter:chapter,permission:SearchPermission(sourceID:source.id,origin:origin)))
        let plan=try VideoPlan(source:source,book:book,chapter:chapter,permission:SearchPermission(sourceID:source.id,origin:origin,allowPOST:true))
        XCTAssertEqual(plan.request.method,.post)
        XCTAssertEqual(plan.request.body,Data("id=1".utf8))
    }
    func testMasterVariantSelection()throws{
        let base=URL(string:"https://example.test/master.m3u8")!,origin=try XCTUnwrap(HTTPSOrigin(base))
        let raw="#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1000\nlow.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=2000\nhigh.m3u8\n"
        guard case .master(let list)=try HLSPlaylist.parse(Data(raw.utf8),base:base,origin:origin) else{XCTFail("master");return}
        XCTAssertEqual(try HLSPlaylist.variant(list,choice:1).lastPathComponent,"high.m3u8")
        XCTAssertEqual(try HLSPlaylist.variant(list,choice:5).lastPathComponent,"high.m3u8")
        XCTAssertThrowsError(try HLSPlaylist.variant(list,choice:-1))
    }
    func testClearHLSPlaylistAndBoundaries()throws{
        let base=URL(string:"https://example.test/media/index.m3u8")!,origin=try XCTUnwrap(HTTPSOrigin(base))
        let raw="#EXTM3U\n#EXT-X-TARGETDURATION:5\n#EXTINF:4.5,\nfirst.ts\n#EXTINF:3,\nsecond.ts\n#EXT-X-ENDLIST\n"
        guard case .media(let media)=try HLSPlaylist.parse(Data(raw.utf8),base:base,origin:origin) else{XCTFail("expected media");return}
        XCTAssertEqual(media.duration,7.5)
        XCTAssertEqual(media.segments[0].url.absoluteString,"https://example.test/media/first.ts")
        let local=String(decoding:media.localManifest(),as:UTF8.self)
        XCTAssertTrue(local.contains("s0.ts"));XCTAssertFalse(local.contains("https://"))
        XCTAssertThrowsError(try HLSPlaylist.parse(Data(raw.replacingOccurrences(of:"first.ts",with:"https://other.test/first.ts").utf8),base:base,origin:origin))
        XCTAssertThrowsError(try HLSPlaylist.parse(Data(raw.replacingOccurrences(of:"#EXTINF:4.5,",with:"#EXT-X-KEY:METHOD=AES-128,URI=\"key\"\n#EXTINF:4.5,").utf8),base:base,origin:origin))
        XCTAssertThrowsError(try HLSPlaylist.parse(Data(raw.replacingOccurrences(of:"#EXT-X-ENDLIST",with:"").utf8),base:base,origin:origin))
        var ts=Data(repeating:0,count:188*3);for i in stride(from:0,to:ts.count,by:188){ts[i]=0x47}
        XCTAssertNoThrow(try HLSMediaPlaylist.validateSegment(ts))
        ts[188]=0;XCTAssertThrowsError(try HLSMediaPlaylist.validateSegment(ts))
    }
    func testMovieContainer()throws{
        XCTAssertNoThrow(try LocalMovie.validate(movie()))
        XCTAssertThrowsError(try LocalMovie.validate(movie(external:true)))
        XCTAssertThrowsError(try LocalMovie.validate(movie()+box("rmra",Data())))
        XCTAssertThrowsError(try LocalMovie.validate(Data("#EXTM3U".utf8)))
    }
    func testTimedSubtitles()throws{
        let track=try TimedText(data:Data("1\n00:00:01,000 --> 00:00:03,000\n你好\n\n2\n00:00:03,000 --> 00:00:05,000\n再见".utf8),format:.srt)
        XCTAssertEqual(track.active(at:1),["你好"]);XCTAssertEqual(track.active(at:3),["再见"]);XCTAssertTrue(track.active(at:5).isEmpty)
        let vtt=try TimedText(data:Data("WEBVTT\n\n00:01.000 --> 00:02.000 align:center\n字幕".utf8),format:.vtt)
        XCTAssertEqual(vtt.active(at:1.5),["字幕"])
    }
    func testLyricsAndComments()throws{
        let lyrics=try TimedText(data:Data("[00:01.00][00:05.00]歌词\n[00:03.00]下一句".utf8),format:.lrc)
        XCTAssertEqual(lyrics.active(at:2),["歌词"]);XCTAssertEqual(lyrics.active(at:4),["下一句"])
        let comments=try TimedText(data:Data(#"[{"start":1,"text":"弹幕"}]"#.utf8),format:.json)
        XCTAssertEqual(comments.active(at:4),["弹幕"]);XCTAssertTrue(comments.active(at:5).isEmpty)
        XCTAssertThrowsError(try TimedText(data:Data(#"[{"start":-1,"text":"x"}]"#.utf8),format:.json))
    }
    func testXMLDanmaku()throws{
        let track=try TimedText(data:Data(#"<i><d p="1.5,1,25,16777215">甲&amp;乙</d><d p="8,1,25,1">下一条</d></i>"#.utf8),format:.xml)
        XCTAssertEqual(track.active(at:2),["甲&乙"])
        XCTAssertTrue(track.active(at:6).isEmpty)
        XCTAssertThrowsError(try TimedText(data:Data("<!DOCTYPE i><i/>".utf8),format:.xml))
    }
    func testVideoPlanAndSearchIdentity()throws{
        let source=try SourceCodec.decode(Data(#"{"bookSourceUrl":"https://example.test","bookSourceType":4,"searchUrl":"/search?q={{key}}","ruleSearch":{"bookList":"$.books[*]","name":"$.name","bookUrl":"$.url"},"ruleBookInfo":{"name":"$.name","tocUrl":"$.toc"},"ruleToc":{"chapterList":"$.chapters[*]","chapterName":"$.name","chapterUrl":"$.url"},"ruleContent":{"content":"$.video"}}"#.utf8))[0]
        let permission=SearchPermission(sourceID:source.id,origin:try XCTUnwrap(HTTPSOrigin(try XCTUnwrap(URL(string:source.url)))))
        let search=try SearchPlan(source:source,keyword:"视频",permission:permission)
        let hit=try XCTUnwrap(search.parse(SourceResponse(data:Data(#"{"books":[{"name":"视频","url":"/book"}]}"#.utf8),url:search.request.url,status:200,contentType:"application/json",charset:nil)).first)
        let detail=try BookDetailPlan(source:source,hit:hit,permission:permission)
        let book=try detail.parseInfo(SourceResponse(data:Data(#"{"name":"视频","toc":"/toc"}"#.utf8),url:detail.request.url,status:200,contentType:"application/json",charset:nil))
        XCTAssertTrue(book.isVideo);XCTAssertFalse(book.isTextBook)
        let chapter=ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string("https://example.test/chapter"),"index":.integer(0)])
        let plan=try VideoPlan(source:source,book:book,chapter:chapter,permission:permission)
        let manifest=SourceResponse(data:Data(#"{"video":"/video.mp4"}"#.utf8),url:plan.request.url,status:200,contentType:"application/json",charset:nil)
        XCTAssertEqual(try plan.videoRequest(manifest).url.path,"/video.mp4")
        let bad=SourceResponse(data:Data(#"{"video":"https://other.test/video.mp4"}"#.utf8),url:plan.request.url,status:200,contentType:"application/json",charset:nil)
        XCTAssertThrowsError(try plan.videoRequest(bad))
        XCTAssertEqual(try plan.videoData(SourceResponse(data:movie(),url:plan.request.url,status:200,contentType:"video/mp4",charset:nil)),movie())
    }
}
