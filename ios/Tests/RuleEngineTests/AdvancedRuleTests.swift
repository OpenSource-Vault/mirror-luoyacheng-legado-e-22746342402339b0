import XCTest
import RuleEngine
import Foundation

final class AdvancedRuleTests: XCTestCase {
    let engine = RuleEngine()
    let json = #"{"books":[{"name":"A","price":2},{"name":"B","price":5},{"name":"C","price":8}],"extra":{"name":"D"},"a]b":"ok"}"#
    func testRecursive() throws {
        XCTAssertEqual(try engine.strings("$..name", in: json), ["A","B","C","D"])
    }
    func testSlicesAndUnion() throws {
        XCTAssertEqual(try engine.strings("$.books[0:3:2].name", in: json), ["A","C"])
        XCTAssertEqual(try engine.strings("$.books[::-1].name", in: json), ["C","B","A"])
        XCTAssertEqual(try engine.strings("$.books[2,0].name", in: json), ["C","A"])
        XCTAssertEqual(try engine.strings("$['a]b']", in: json), ["ok"])
        XCTAssertThrowsError(try engine.strings("$.books[::0]", in: json))
    }
    func testStaticBoundedSiblingAndPseudoFields()throws{
        let engine=RuleEngine()
        let html="<ul><li class='skip'>A</li><li><b>Beta</b></li><li>gamma</li></ul>"
        XCTAssertEqual(try engine.strings("@CSS:li:first-child + li@text",in:html),["Beta"])
        XCTAssertEqual(try engine.strings("@CSS:li:has(b)@text",in:html),["Beta"])
        XCTAssertEqual(try engine.strings("@CSS:li:not(.skip)@text",in:html),["Beta","gamma"])
        XCTAssertEqual(try engine.strings("@CSS:li:nth-child(3)@text",in:html),["gamma"])
    }
    func testExtendedStructuralSelectorsAcrossStaticAndDOM()throws{
        let html="<main><div>A</div><p>甲</p><div>B</div><p>乙</p><p>丙</p><span></span></main>"
        let fixtures:[(String,[String])]=[
            ("p:first-of-type@text",["甲"]),("p:last-of-type@text",["丙"]),
            ("p:nth-of-type(2)@text",["乙"]),("p:nth-last-of-type(2)@text",["乙"]),
            ("p:nth-last-child(2)@text",["丙"]),("p:lt(3)@text",["甲"]),
            ("p:gt(3)@text",["丙"]),("p:contains(乙)@text",["乙"])
        ]
        let arena=ScriptDOMArena()
        let root=try XCTUnwrap(arena.selectRule("@CSS:main",in:.string(html))?.first)
        for (selector,expected) in fixtures{
            let rule="@CSS:"+selector
            XCTAssertNoThrow(try BoundedOnlineSelector.validate(rule,list:false))
            XCTAssertEqual(try engine.strings(rule,in:html),expected)
            XCTAssertEqual(try arena.readStrings(rule,in:root),expected)
        }
        XCTAssertEqual(try engine.elements("@CSS:span:empty",in:html).count,1)
        XCTAssertThrowsError(try BoundedOnlineSelector.validate("@CSS:*:nth-of-type(2)",list:true))
    }
    func testBoundedCSSAttributePredicates()throws{
        let html="<div data-kind='book'><a data-id='42' href='/42'>甲</a><a href='/43'>乙</a></div><div data-kind='other'><a href='/44'>丙</a></div>"
        let rule="@CSS:div[data-kind='book'] a[data-id]@href"
        XCTAssertNoThrow(try BoundedOnlineSelector.validate(rule,list:false))
        XCTAssertEqual(try engine.strings(rule,in:html),["/42"])
        XCTAssertNoThrow(try BoundedOnlineSelector.validate("@CSS:a[data-id=42]",list:true))
        XCTAssertEqual(try engine.strings("@CSS:a[data-id=42]@href",in:html),["/42"])
        XCTAssertEqual(try engine.strings("@CSS:div[data-kind='book'] > a[data-id]@href",in:html),["/42"])
        XCTAssertEqual(try engine.elements("@CSS:a[data-id]",in:html).count,1)
        XCTAssertEqual(try engine.strings("tag.div[data-kind='book']@tag.a[data-id][0]@href",in:html),["/42"])
        XCTAssertEqual(try engine.strings("@CSS:a[data-id='missing']@href",in:html),[])
        XCTAssertEqual(try engine.strings("@CSS:a[data-id=\"42\"]@href",in:html),["/42"])
        XCTAssertThrowsError(try BoundedOnlineSelector.validate("@CSS:a[data-id] >",list:true))
        XCTAssertThrowsError(try BoundedOnlineSelector.validate("@CSS:a[data-id][x][y][z][w]",list:true))
        XCTAssertNoThrow(try BoundedOnlineSelector.validate("@CSS:a:has(b)@href",list:false))
        XCTAssertEqual(try engine.strings("@CSS:a:has(b)@href",in:"<a href='/yes'><b>x</b></a><a href='/no'>y</a>"),["/yes"])
        for unsafe in ["@CSS:a[data-id~='.*']@href","@CSS:a:has(:unknown(b))@href","@CSS:a[data-id='x' or '1'='1']@href","@CSS:a[data-id='a\\b']@href"]{
            XCTAssertThrowsError(try BoundedOnlineSelector.validate(unsafe,list:false))
        }
    }
    func testBoundedAttributeSubstringSelectorsInStaticAndLiveDOM()throws{
        let html="<div><a href='/BOOK/42.html'>A</a><a href='/book/43'>B</a><a href='/other/42.html'>C</a><a>D</a></div>"
        let fixtures:[(String,[String])]=[
            ("a[href^='/book/']@text",["A","B"]),
            ("a[href$='.html']@text",["A","C"]),
            ("a[href*='42']@text",["A","C"])
        ]
        let arena=ScriptDOMArena()
        let root=try XCTUnwrap(arena.selectRule("@CSS:div",in:.string(html))?.first)
        for (selector,expected) in fixtures{
            let rule="@CSS:"+selector
            XCTAssertNoThrow(try BoundedOnlineSelector.validate(rule,list:false))
            XCTAssertEqual(try engine.strings(rule,in:html),expected)
            XCTAssertEqual(try arena.readStrings(rule,in:root),expected)
        }
        XCTAssertThrowsError(try BoundedOnlineSelector.validate("@CSS:a[href*='']@text",list:false))
        XCTAssertThrowsError(try BoundedOnlineSelector.validate("@CSS:a[href~='(a+)+']@text",list:false))
    }
    func testOriginalJSONTemplatesAndFunctions()throws{
        let raw = #"{"id":42,"data":{"name":"阅读","a}b":"ok"},"numbers":[2,5,8]}"#
        XCTAssertEqual(try engine.strings("https://example.test/book/{$.id}?name={$.data.name}",in:raw),["https://example.test/book/42?name=阅读"])
        XCTAssertEqual(try engine.strings("@json:{$.data['a}b']}",in:raw),["ok"])
        XCTAssertNoThrow(try BoundedOnlineSelector.validate("https://example.test/{$.id}",list:false))
        XCTAssertThrowsError(try BoundedOnlineSelector.validate("{$.id}",list:true))
        XCTAssertThrowsError(try BoundedOnlineSelector.validate("{$.data.name",list:false))
        XCTAssertEqual(try engine.strings("$.numbers.length()",in:raw),["3"])
        XCTAssertEqual(try engine.strings("$.numbers.sum()",in:raw),["15"])
        XCTAssertEqual(try engine.strings("$.numbers.avg()",in:raw),["5"])
        XCTAssertEqual(try engine.strings("$.numbers.min()",in:raw),["2"])
        XCTAssertEqual(try engine.strings("$.numbers.max()",in:raw),["8"])
        XCTAssertEqual(try engine.strings("$.data.keys()",in:raw),["a}b","name"])
        XCTAssertNoThrow(try RuleEngine.validateOnlineJSONPath("$.numbers.sum()"))
        XCTAssertThrowsError(try RuleEngine.validateOnlineJSONPath("$.numbers.eval()"))
    }
    func testScalarFieldComparison()throws{
        let input = #"{"items":[{"price":3,"limit":5,"name":"A"},{"price":8,"limit":5,"name":"B"},{"price":2,"name":"C"}]}"#
        let path="$.items[?(@.price<=@.limit)].name"
        XCTAssertNoThrow(try RuleEngine.validateOnlineJSONPath(path))
        XCTAssertEqual(try engine.strings(path,in:input),["A"])
        XCTAssertThrowsError(try RuleEngine.validateOnlineJSONPath("$.items[?(@.price<@..limit)]"))
    }
    func testFilters() throws {
        XCTAssertEqual(try engine.strings("$.books[?(@.price>=5 && @.name!='C')].name", in: json), ["B"])
        XCTAssertEqual(try engine.strings("$.books[?(@.price==2 || @.price==8)].name", in: json), ["A","C"])
        XCTAssertEqual(try engine.strings("$.books[?(@.name)].name", in: json), ["A","B","C"])
        XCTAssertThrowsError(try engine.strings("$.books[?(@.name =~ /A/)]", in: json))
    }
    func testGroupedAndNegatedPredicates()throws{
        let rule="$.books[?((@.price==2 || @.price==8) && !@.missing)].name"
        XCTAssertNoThrow(try RuleEngine.validateOnlineJSONPath(rule))
        XCTAssertEqual(try engine.strings(rule,in:json),["A","C"])
        XCTAssertEqual(try engine.strings("$.books[?(!(@.price==5))].name",in:json),["A","C"])
        XCTAssertThrowsError(try RuleEngine.validateOnlineJSONPath("$.books[?(!(@.name =~ /A/))]"))
    }
    func testBoundedOnlineJSONPathAndRegex()throws{
        for path in ["$..name","$.books[?(@.price>=5 && @.name!='C')].name","$.books[?(@.name)].name","$['a]b']"]{
            XCTAssertNoThrow(try RuleEngine.validateOnlineJSONPath(path))
        }
        for path in ["$..*","$..books..name","$.books[?(@.price==2 || @.name =~ /A/)]","$.books[?(@..name)]","$.books[?(@.price==2)][?(@.name)]"]{
            XCTAssertThrowsError(try RuleEngine.validateOnlineJSONPath(path))
        }
        XCTAssertEqual(try BoundedRegex.validate(#"ID:(\d{1,8})"#),1)
        XCTAssertNoThrow(try BoundedRegex.validateReplacement("[$1]",groups:1))
        XCTAssertThrowsError(try BoundedRegex.validateReplacement("$2",groups:1))
        for pattern in ["(a+)+","(a|aa){1,32}","a{1,32}b{1,32}","(?=a)","(abc){1,5}","a{0,99}","a*\u{0301}"]{
            XCTAssertThrowsError(try BoundedRegex.validate(pattern))
        }
        XCTAssertEqual(try engine.strings(#"##ID:(\d{1,8})##[$1]###"#,in:"ID:123"),["[123]"])
    }
    func testBoundedUnicodeCharacterClass()throws{
        XCTAssertEqual(try BoundedRegex.validate("^第[一二三四五六七八九十]{1,4}章$"),0)
        XCTAssertEqual(try BoundedRegex.replaceWholeContent("第一章\n第十二章",rule:"##第[一二三四五六七八九十]{1,4}章##章节"),"章节\n章节")
        for pattern in ["[a&&b]","[a[b]]","[一二]+","[一二]{1,32}[三四]{1,32}"]{XCTAssertThrowsError(try BoundedRegex.validate(pattern))}
    }
    func testFirstReplacement() throws {
        XCTAssertEqual(try engine.strings(#"##(\d+)##[$1]###"#, in: "before 12 after 34"), ["[12]"])
        XCTAssertEqual(try engine.strings(#"##(\d+)##[$1]###"#, in: "nothing"), [""])
    }
    func testRegexGroups() throws {
        XCTAssertEqual(try engine.regexGroups(#":(\w+):(\d+)"#, in: "a:12 b:34"), [["a:12","a","12"],["b:34","b","34"]])
        XCTAssertEqual(try engine.regexGroups(#":<b>.*?</b>&&<b>(.*?)</b>"#, in: "<b>x</b> noise <b>y</b>"), [["<b>x</b>","x"],["<b>y</b>","y"]])
    }
    func testOriginalCompoundClassMatchesSameElement()throws{
        let html="<div class='book'><span class='active'>wrong</span></div><div class='book active'>right</div>"
        XCTAssertEqual(try engine.strings("class.book active@text",in:html),["right"])
        XCTAssertNoThrow(try BoundedOnlineSelector.validate("class.book active@text",list:false))
    }
    func testOriginalLegacyIndexGrammar()throws{
        let html="<ul><li>A</li><li>B</li><li>C</li><li>D</li></ul>"
        XCTAssertEqual(try engine.strings("tag.li.-1@text",in:html),["D"])
        XCTAssertEqual(try engine.strings("tag.li!0:2@text",in:html),["B","D"])
        XCTAssertEqual(try engine.strings("tag.li[-1:0]@text",in:html),["D","C","B","A"])
        XCTAssertEqual(try engine.strings("tag.ul@children[0:3:2]@text",in:html),["A","C"])
        XCTAssertNoThrow(try BoundedOnlineSelector.validate("tag.li[-1:0]@text",list:false))
        XCTAssertEqual(try engine.elements("tag.li[!0,2]",in:html).count,2)
        XCTAssertThrowsError(try BoundedOnlineSelector.validate("tag.li[0:3:0]@text",list:false))
    }
    func testOriginalOwnTextAndTextNodes()throws{
        let html="<div id='body'>甲<span>隐藏于自身文本之外</span>乙</div>"
        XCTAssertEqual(try engine.strings("id.body@ownText",in:html),["甲 乙"])
        XCTAssertEqual(try engine.strings("id.body@textNodes",in:html),["甲\n乙"])
        XCTAssertTrue(try engine.strings("id.body@all",in:html).first?.contains("<span>") ?? false)
        XCTAssertNoThrow(try BoundedOnlineSelector.validate("id.body@ownText",list:false))
        XCTAssertNoThrow(try BoundedOnlineSelector.validate("id.body@textNodes",list:false))
    }
    func testElementContext() throws {
        let html = "<ul><li><a href='/1'>A</a></li><li><a href='/2'>B</a></li></ul>"
        let fragments = try engine.elements("@CSS:li", in: html)
        XCTAssertEqual(try fragments.map { try engine.strings("@CSS:a@href", in: $0).first }, ["/1","/2"])
        let objects = try engine.elements("$.books[*]", in: json)
        XCTAssertEqual(try objects.map { try engine.strings("$.name", in: $0).first }, ["A","B","C"])
    }
}
