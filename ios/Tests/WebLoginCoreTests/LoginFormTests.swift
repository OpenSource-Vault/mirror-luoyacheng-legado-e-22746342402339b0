import XCTest
import SigmaCore
import SourceCore
import WebLoginCore

final class LoginFormTests:XCTestCase{
    func testRowAndCommandValidation()throws{
        let valid = #"{"rows":[{"name":"账号","key":"u"},{"name":"密码","type":"password","key":"p"},{"name":"提交","type":"button","action":"submit"}]}"#
        XCTAssertEqual(try LoginFormContract.rows(.string(valid),v2:true).count,3)
        for raw in [#"{"rows":[{"name":"A","key":"x"},{"name":"B","key":"x"}]}"#,#"{"rows":[{"name":"A","key":"x","type":"select","options":[]}]}"#,#"{"rows":[{"name":"A","type":"button","action":"go","countdown":-1}]}"#]{
            XCTAssertThrowsError(try LoginFormContract.rows(.string(raw),v2:true))
        }
        let command=try LoginFormContract.command(.string(#"{"state":{"step":2},"error":{"u":"invalid"},"login":{"secret":"discard"},"close":false}"#))
        XCTAssertTrue(command.requestsLogin)
        XCTAssertEqual(command.state?["step"],.integer(2))
        XCTAssertEqual(command.errors["u"],"invalid")
        XCTAssertThrowsError(try LoginFormContract.command(.string(#"{"close":"true"}"#)))
    }
    func testLegacyRowsAndUnsupportedCommand()throws{
        let legacy = #"[{"name":"账号","type":"text"},{"name":"密码","type":"password"}]"#
        XCTAssertEqual(try LoginFormContract.rows(.string(legacy),v2:false).map(\.kind),["text","password"])
        XCTAssertThrowsError(try LoginFormContract.rows(.string(#"{"rows":[{"name":"未知","type":"custom"}]}"#),v2:true))
        XCTAssertThrowsError(try LoginFormContract.command(.string(#"{"login":"invalid"}"#)))
    }
    func testLegacyDynamicFormAndCustomChoices()async throws{
        let source=SourceDocument(kind:.book,fields:["bookSourceUrl":.string("https://example.test"),"jsLib":.string("function label(){return '模式'}"),"loginUi":.string(#"@js:JSON.stringify([{name:label(),type:'select',chars:['甲','乙'],default:'乙'},{name:'开关',type:'toggle',chars:['关','开'],default:'关'},{name:'说明',type:'button'}])"#)])
        let rows=try await LoginFormContract.render(source)
        XCTAssertEqual(rows.map(\.kind),["select","select","label"])
        XCTAssertEqual(rows[0].key,"模式")
        XCTAssertEqual(rows[0].options,["甲","乙"])
        XCTAssertEqual(rows[0].value,"乙")
        XCTAssertEqual(rows[1].options,["关","开"])
    }
    func testOfflineV2RenderAndAction()async throws{
        let source=SourceDocument(kind:.book,fields:["bookSourceUrl":.string("https://example.test"),"loginUi":.string(#"{"version":2}"#),"loginUrl":.string("""
        function loginUi(state){return {rows:[{name:'测试',key:'u'},{name:'下一步',type:'button',action:'next'}]}}
        function loginAction(action,state,form){return {state:{step:2},error:{u:form.u}}}
        """)])
        let rows=try await LoginFormContract.render(source)
        XCTAssertEqual(rows.map(\.name),["测试","下一步"])
        let command=try await LoginFormContract.previewAction(source,action:"next",state:[:],form:["u":"fixture"])
        XCTAssertEqual(command.state?["step"],.integer(2))
        XCTAssertEqual(command.errors["u"],"fixture")
    }
}
