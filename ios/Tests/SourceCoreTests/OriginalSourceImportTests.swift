import XCTest
import Foundation
import SourceCore
import SigmaCore

final class OriginalSourceImportTests:XCTestCase{
    func testOriginalComparisonAndKeepOptions()throws{
        func doc(_ url:String,_ time:Int,_ name:String)->SourceDocument{SourceDocument(kind:.book,fields:["bookSourceUrl":.string(url),"bookSourceName":.string(name),"lastUpdateTime":.integer(Int64(time)),"enabled":.bool(false),"bookSourceGroup":.string("旧组")])}
        let old=doc("https://example.test/a",1,"旧名称"),same=doc("https://example.test/b",3,"已有")
        let fresh=doc("https://example.test/c",1,"新")
        let incoming=doc(old.url,2,"新名称")
        let plan=try OriginalSourceImport(incoming:[incoming,same,fresh],current:[old,same],kind:.book)
        XCTAssertEqual(plan.rows.map(\.state),[.update,.existing,.new])
        XCTAssertEqual(plan.initiallySelected,[old.id,fresh.id])
        let selected=try plan.selected([old.id],keepName:true,keepGroup:true,keepEnable:true,group:"新组",appendGroup:true)
        XCTAssertEqual(selected.first?.name,"旧名称")
        XCTAssertEqual(selected.first?.groups,["旧组","新组"])
        XCTAssertEqual(selected.first?.enabled,false)
    }
    func testManifestAndEditablePreview()throws{
        let manifest=Data(#"{"sourceUrls":["https://example.test/a","https://example.test/a","https://example.test/b#requestWithoutUA"]}"#.utf8)
        XCTAssertEqual(try OriginalSourceManifest.urls(in:manifest),["https://example.test/a","https://example.test/b#requestWithoutUA"])
        XCTAssertNil(try OriginalSourceManifest.urls(in:Data(#"[{"bookSourceUrl":"a"}]"#.utf8)))
        XCTAssertThrowsError(try OriginalSourceManifest.urls(in:Data(#"{"sourceUrls":[1]}"#.utf8)))
        let docs=try SourceCodec.decode(Data(#"[{"bookSourceUrl":"a","bookSourceName":"A"},{"bookSourceUrl":"b"}]"#.utf8))
        let plan=try OriginalSourceImport(incoming:docs,current:[],kind:.book)
        let edited=try SourceDocument.parseSingle(#"{"bookSourceUrl":"c","bookSourceName":"C"}"#,kind:.book)
        let result=try plan.replacing(docs[0].id,with:edited,current:[])
        XCTAssertEqual(result.rows.map{$0.incoming.url},["c","b"])
        XCTAssertThrowsError(try plan.replacing(docs[0].id,with:docs[1],current:[]))
        XCTAssertEqual(try result.selected([edited.id],keepName:false,keepGroup:false,keepEnable:false),[edited])
    }
    func testUnifiedImportPayloadPreservesLargeAndNonURLDefinitions()throws{
        let data=Data(#"[{"bookSourceUrl":"整理合集","bookSourceName":"合集","sourceUrls":["opaque"],"enabled":true,"jsLib":"a"},{"bookSourceUrl":"http://example.test","bookSourceType":4,"unknown":{"value":7}}]"#.utf8)
        let raw=String(decoding:data,as:UTF8.self)
        let encoded=try XCTUnwrap(raw.data(using:.utf16))
        guard case .documents(let rows)=try SourceImportPayload.decode(encoded) else{return XCTFail("definitions")}
        XCTAssertEqual(rows,try SourceCodec.decode(data))
        XCTAssertEqual(rows.count,2)
        XCTAssertThrowsError(try SourceImportPayload.decode(Data("[]".utf8)))
        XCTAssertThrowsError(try SourceImportPayload.decode(Data("bad".utf8)))
        guard case .manifest(let urls)=try SourceImportPayload.decode(Data(#"{"sourceUrls":["https://example.test/a"]}"#.utf8)) else{return XCTFail("manifest")}
        XCTAssertEqual(urls,["https://example.test/a"])
    }
    func testLargeSourceCollectionAndBOM()throws{
        let docs=(0..<464).map{index in SourceDocument(kind:.book,fields:["bookSourceUrl":.string("https://example.test/\(index)"),"bookSourceName":.string("测试\(index)"),"jsLib":.string(String(repeating:"a",count:index<3 ? 272000:13000))])}
        let data=try SourceCodec.encode(docs)
        let decoded=try SourceCodec.decode(Data([0xef,0xbb,0xbf])+data)
        XCTAssertEqual(decoded,docs)
        let plan=try OriginalSourceImport(incoming:decoded,current:[],kind:.book)
        XCTAssertEqual(plan.initiallySelected.count,464)
        XCTAssertEqual(try plan.selected(plan.initiallySelected,keepName:false,keepGroup:false,keepEnable:false),docs)
    }
}
