import XCTest
import Foundation
import AudioCore
import SigmaCore
import SourceCore
import NetworkCore
import BookSearchCore

final class AudioTests:XCTestCase{
    private func plan(rule:String="$.audio",paid:Bool=false,sub:String?=nil)throws->AudioPlan{
        var rules=["content":rule];if let sub{rules["subContent"]=sub}
        let source=try SourceCodec.decode(JSONSerialization.data(withJSONObject:["bookSourceUrl":"https://example.test","bookSourceType":1,"ruleContent":rules]))[0]
        let book=LibraryRecord(fields:["bookUrl":.string("https://example.test/book"),"origin":.string(source.url),"readerMediaType":.integer(1)])
        let chapter=ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string("https://example.test/chapter"),"index":.integer(0),"isPay":.bool(paid)])
        return try AudioPlan(source:source,book:book,chapter:chapter,permission:SearchPermission(sourceID:source.id,origin:XCTUnwrap(HTTPSOrigin(XCTUnwrap(URL(string:source.url))))))
    }
    func testStoredManifestPOSTRequiresExplicitGrant()throws{
        let source=try SourceCodec.decode(JSONSerialization.data(withJSONObject:["bookSourceUrl":"https://example.test","bookSourceType":1,"ruleContent":["content":"$.audio"]]))[0]
        let book=LibraryRecord(fields:["bookUrl":.string("https://example.test/book"),"origin":.string(source.url),"readerMediaType":.integer(1)])
        let chapter=ChapterRecord(fields:["bookUrl":.string(book.id),"url":.string("https://example.test/chapter"),"index":.integer(0),"readerChapterRequestRule":.string(#"https://example.test/chapter,{"method":"POST","body":"id=1"}"#)])
        let origin=try XCTUnwrap(HTTPSOrigin(URL(string:source.url)!))
        XCTAssertThrowsError(try AudioPlan(source:source,book:book,chapter:chapter,permission:SearchPermission(sourceID:source.id,origin:origin)))
        let plan=try AudioPlan(source:source,book:book,chapter:chapter,permission:SearchPermission(sourceID:source.id,origin:origin,allowPOST:true))
        XCTAssertEqual(plan.request.method,.post)
        XCTAssertEqual(plan.request.body,Data("id=1".utf8))
    }
    func testAudioSubContent()async throws{
        let plan=try plan(sub:"$.lyrics")
        let response=SourceResponse(data:Data(#"{"audio":"/track.mp3","lyrics":"[00:01.00]一"}"#.utf8),url:plan.request.url,status:200,contentType:"application/json",charset:nil)
        let transport=LyricFixture()
        let lyrics=try await plan.subContent(response,using:transport)
        XCTAssertEqual(lyrics,"[00:01.00]一")
        let remote=SourceResponse(data:Data(#"{"lyrics":"https://example.test/lyrics"}"#.utf8),url:plan.request.url,status:200,contentType:"application/json",charset:nil)
        let text=try await plan.subContent(remote,using:transport)
        XCTAssertEqual(text,"[00:02.00]二")
        let bad=SourceResponse(data:Data(#"{"lyrics":"https://other.test/lyrics"}"#.utf8),url:plan.request.url,status:200,contentType:"application/json",charset:nil)
        do{_ = try await plan.subContent(bad,using:transport);XCTFail("unapproved origin")}catch{}
    }
    func testStaticAndDirect()throws{
        let plan=try plan()
        let response=SourceResponse(data:Data(#"{"audio":"/track.mp3"}"#.utf8),url:plan.request.url,status:200,contentType:"application/json",charset:nil)
        XCTAssertEqual(try plan.audioRequest(response).url.path,"/track.mp3")
        let direct=try self.plan(rule:"");XCTAssertFalse(direct.needsManifest)
        XCTAssertEqual(try direct.audioRequest().url,direct.request.url)
        XCTAssertThrowsError(try self.plan(paid:true))
        XCTAssertThrowsError(try self.plan(rule:"@js:result"))
    }
    func testOriginAndFormat()throws{
        let plan=try plan()
        let bad=SourceResponse(data:Data(#"{"audio":"https://other.test/file.mp3"}"#.utf8),url:plan.request.url,status:200,contentType:"application/json",charset:nil)
        XCTAssertThrowsError(try plan.audioRequest(bad))
        let data=Data([1,2,3])
        let audio=SourceResponse(data:data,url:plan.request.url,status:200,contentType:"audio/mpeg",charset:nil)
        XCTAssertEqual(try plan.audioData(audio),data)
        XCTAssertThrowsError(try plan.audioData(SourceResponse(data:data,url:plan.request.url,status:200,contentType:"application/vnd.apple.mpegurl",charset:nil)))
        XCTAssertThrowsError(try plan.audioData(SourceResponse(data:data,url:plan.request.url,status:206,contentType:"audio/mpeg",charset:nil)))
    }
    func testSpeechOffsets()throws{
        let raw=String(repeating:"中文朗读。👨‍👩‍👧‍👦e\u{301}\n",count:100)
        let segments=try SpeechSegments.make(raw,maximum:64)
        XCTAssertGreaterThan(segments.count,1);XCTAssertEqual(segments.map(\.text).joined(),raw)
        for i in segments.indices{
            XCTAssertEqual(segments[i].offset,i==0 ? 0:segments[i-1].end)
            XCTAssertLessThanOrEqual(segments[i].text.utf16.count,64)
        }
        let ns=raw as NSString,start=ns.rangeOfComposedCharacterSequence(at:8).location
        XCTAssertEqual(try SpeechSegments.make(raw,start:8).map(\.text).joined(),ns.substring(from:start))
    }
    func testSpeechRangeSnapsToGrapheme()throws{
        let text="甲👨‍👩‍👧‍👦乙"
        let segment=try XCTUnwrap(SpeechSegments.make(text).first)
        XCTAssertEqual(segment.readingOffset(at:0),0)
        XCTAssertEqual(segment.readingOffset(at:3),1)
        XCTAssertNil(segment.readingOffset(at:text.utf16.count))
        XCTAssertNil(segment.readingOffset(at:-1))
    }
    func testHTTPSpeechEncodingAndOrigin()throws{
        let plan=try HTTPSpeechPlan(template:"https://example.test/tts?q={{text}}")
        let request=try plan.request(text:"中文 & +")
        XCTAssertEqual(URLComponents(url:request.url,resolvingAgainstBaseURL:false)?.queryItems?.first?.value,"中文 & +")
        XCTAssertThrowsError(try HTTPSpeechPlan(template:"https://example.test/{{text}}"))
        XCTAssertThrowsError(try HTTPSpeechPlan(template:"http://example.test/tts?q={{text}}"))
        XCTAssertThrowsError(try plan.request(text:String(repeating:"a",count:401)))
        let response=SourceResponse(data:Data([1]),url:URL(string:"https://other.test/tts")!,status:200,contentType:"audio/mpeg",charset:nil)
        XCTAssertThrowsError(try plan.audio(response))
    }
    func testStructuredPOSTSpeech()throws{
        let plan=try HTTPSpeechPlan(template:"https://example.test/tts",method:.json,textField:"speakText",speed:50)
        let request=try plan.request(text:"中文 \" & +")
        XCTAssertEqual(request.method.rawValue,"POST")
        let decoded=try JSONDecoder().decode([String:String].self,from:XCTUnwrap(request.body))
        XCTAssertEqual(decoded["speakText"],"中文 \" & +");XCTAssertEqual(decoded["speakSpeed"],"50")
        let form=try HTTPSpeechPlan(template:"https://example.test/tts",method:.form)
        XCTAssertEqual(String(decoding:try XCTUnwrap(form.request(text:"a &+").body),as:UTF8.self),"text=a+%26%2B")
        XCTAssertThrowsError(try HTTPSpeechPlan(template:"https://example.test/{{text}}",method:.json))
    }
    func testAudioSearchIdentity()throws{
        let source=try SourceCodec.decode(Data(#"{"bookSourceUrl":"https://example.test","bookSourceType":1,"searchUrl":"/search?q={{key}}","ruleSearch":{"bookList":"$.books[*]","name":"$.name","bookUrl":"$.url"},"ruleBookInfo":{"name":"$.name","tocUrl":"$.toc"},"ruleToc":{"chapterList":"$.chapters[*]","chapterName":"$.name","chapterUrl":"$.url"}}"#.utf8))[0]
        let permission=SearchPermission(sourceID:source.id,origin:try XCTUnwrap(HTTPSOrigin(try XCTUnwrap(URL(string:source.url)))))
        let search=try SearchPlan(source:source,keyword:"听书",permission:permission)
        let hit=try XCTUnwrap(search.parse(SourceResponse(data:Data(#"{"books":[{"name":"听书","url":"/book"}]}"#.utf8),url:search.request.url,status:200,contentType:"application/json",charset:nil)).first)
        let detail=try BookDetailPlan(source:source,hit:hit,permission:permission)
        let book=try detail.parseInfo(SourceResponse(data:Data(#"{"name":"听书","toc":"/toc"}"#.utf8),url:detail.request.url,status:200,contentType:"application/json",charset:nil))
        XCTAssertTrue(book.isAudio);XCTAssertFalse(book.isTextBook)
    }
}

private struct LyricFixture:BookPageTransport{
    func fetchPage(_ request:SourceRequest,source:SourceDocument,permission:SearchPermission)async throws->SourceResponse{
        guard permission.allows(request),request.url.path=="/lyrics" else{throw SearchFailure.permission}
        return SourceResponse(data:Data("[00:02.00]二".utf8),url:request.url,status:200,contentType:"text/plain; charset=utf-8",charset:nil)
    }
}

final class HTTPSpeechPresetTests:XCTestCase{
    func testExportRequiresEverySelectedEngineAndOmitsOtherAddresses()throws{
        let a=HTTPSpeechPreset(name:"a",endpoint:"https://a.test/tts",method:.json)
        let b=HTTPSpeechPreset(name:"b",endpoint:"https://b.test/tts",method:.form)
        let data=try HTTPSpeechPresets.encode([a,b])
        let selected=try HTTPSpeechPresets.export(data,ids:[b.id])
        XCTAssertEqual(try HTTPSpeechPresets.decode(selected),[b])
        XCTAssertThrowsError(try HTTPSpeechPresets.export(data,ids:[]))
        XCTAssertThrowsError(try HTTPSpeechPresets.export(data,ids:[a.id,UUID()]))
    }
    func testPresetRoundtripAndValidation()throws{
        let value=HTTPSpeechPreset(name:"fixture",endpoint:"https://example.test/tts",method:.json,speed:50)
        XCTAssertEqual(try HTTPSpeechPresets.decode(HTTPSpeechPresets.encode([value])),[value])
        XCTAssertThrowsError(try HTTPSpeechPresets.encode([value,value]))
        let invalid=HTTPSpeechPreset(name:"bad",endpoint:"http://example.test/tts",method:.json)
        XCTAssertThrowsError(try HTTPSpeechPresets.encode([invalid]))
    }
}
