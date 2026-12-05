import XCTest
import Foundation
import SigmaCore
import JavaScriptBridge

final class EncodingContractTests:XCTestCase{
    private struct Fixture:Decodable{
        struct Case:Decodable{
            let method:String
            let args:[JSONValue]
            let expected:JSONValue?
            let errorCode:String?
        }
        let cases:[Case]
    }
    func testGoldenCases()throws{
        let url=try XCTUnwrap(Bundle.module.url(forResource:"encoding-contracts",withExtension:"json",subdirectory:"Fixtures"))
        let fixture=try JSONDecoder().decode(Fixture.self,from:Data(contentsOf:url))
        for (index,item) in fixture.cases.enumerated(){
            let call=JSONValue.array([.string(item.method),.array(item.args)])
            let raw=String(decoding:try JSONEncoder().encode(call),as:UTF8.self)
            let value=try JSONDecoder().decode(JSONValue.self,from:Data(JavaUtilityBridge().invoke(raw).utf8))
            guard case .object(let fields)=value else{XCTFail("fixture envelope");continue}
            if let error=item.errorCode{
                XCTAssertEqual(fields["ok"],.bool(false),"case \(index)")
                XCTAssertEqual(fields["error"],.string(error),"case \(index)")
            }else{
                XCTAssertEqual(fields["ok"],.bool(true),"case \(index)")
                XCTAssertEqual(fields["value"],item.expected ?? .null,"case \(index)")
            }
        }
    }
}
