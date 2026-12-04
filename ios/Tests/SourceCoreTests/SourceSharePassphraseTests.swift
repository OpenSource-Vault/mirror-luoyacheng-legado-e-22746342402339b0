import XCTest
import SourceCore

final class SourceSharePassphraseTests:XCTestCase{
    private let time:Int64=1_789_344_000_000
    func testOriginalFixtures()throws{
        for kind in SourceSharePassphrase.Kind.allCases{
            let fixture="复制口令到阅读导入#L:example店🛜1刚path钢file店串?key=🕓拜2F五！\(kind.rawValue)©1800000¥Sigma^"
            let value=try SourceSharePassphrase.decode(fixture,time:time)
            XCTAssertEqual(value.url,"https://example.com/path/file.json?key=4%2F5")
            XCTAssertEqual(value.kind,kind)
            XCTAssertEqual(value.expiresAt,1_800_000_000_000)
            XCTAssertEqual(value.customWord,"Sigma")
            let encoded=try SourceSharePassphrase.encode(url:value.url,kind:kind,expiryDays:30,time:time)
            let round=try SourceSharePassphrase.decode(encoded,time:time)
            XCTAssertEqual(round.url,value.url)
            XCTAssertEqual(round.kind,kind)
            XCTAssertEqual(round.expiresAt,(time+30*86_400_000)/1_000_000*1_000_000)
        }
    }
    func testInvalidAndExpired()throws{
        for token in ["","00","123456","12345678","12345678901","abc","١٢٣٤٥٦٧"]{
            XCTAssertThrowsError(try SourceSharePassphrase.decode("复制口令到阅读导入#L:example电🌐1！sy©\(token)¥Legado^",time:time))
        }
        XCTAssertThrowsError(try SourceSharePassphrase.decode("复制口令到阅读导入#L:example电🌐1！sy©1700000¥Legado^",time:time)){XCTAssertEqual($0 as? SourceSharePassphrase.Failure,.expired)}
        XCTAssertThrowsError(try SourceSharePassphrase.encode(url:"https://example.com/电",kind:.book,time:time))
        XCTAssertThrowsError(try SourceSharePassphrase.decode("#L:example电🌐1！sy©0¥Legado^",time:time))
    }
    func testHTTPAndExpiryPrecision()throws{
        let raw=try SourceSharePassphrase.encode(url:"http://example.com/rules.json",kind:.replacement,time:time)
        XCTAssertTrue(raw.contains("#L0:"))
        XCTAssertEqual(try SourceSharePassphrase.decode(raw,time:time).url,"http://example.com/rules.json")
        for token in ["1800000000","1800000000000"]{
            XCTAssertEqual(try SourceSharePassphrase.decode("复制口令到阅读导入#L:example电🌐1！sy©\(token)¥Legado^",time:time).expiresAt,1_800_000_000_000)
        }
    }
}
