import XCTest
import RuleEngine

final class AnalyzeURLLexerTests:XCTestCase {
    func testBoundedLexicalBoundaries()throws {
        let samples=[("(/a[}]/.test('a}'))}}rest","(/a[}]/.test('a}'))"),
                     ("`x${`y${2}`}`}}rest","`x${`y${2}`}`"),
                     ("(page /* }} */ + 2) / 2}}rest","(page /* }} */ + 2) / 2"),
                     ("(()=>{return /[}]/.test('}')})()}}rest","(()=>{return /[}]/.test('}')})()")]
        for (raw,expected) in samples{
            let chars=Array(raw),end=try AnalyzeURLLexer.inlineEnd(chars,from:0)
            XCTAssertEqual(String(chars[..<end]),expected)
        }
        let embedded="'literal </js>'; '/search'</js>tail"
        XCTAssertEqual(String(embedded[..<(try AnalyzeURLLexer.embeddedEnd(embedded))]),"'literal </js>'; '/search'")
        for raw in ["`broken}}","(/abc}}","(x}}"]{XCTAssertThrowsError(try AnalyzeURLLexer.inlineEnd(Array(raw),from:0))}
    }
}
