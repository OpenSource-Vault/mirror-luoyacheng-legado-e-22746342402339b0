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
