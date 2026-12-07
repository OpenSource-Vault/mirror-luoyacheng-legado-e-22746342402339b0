import XCTest
import Foundation
import SigmaCore
import SourceCore

final class SourceCodecTests: XCTestCase {
    func testWrappedCollectionsPreserveUnknownFields()throws{
        for key in ["sources","bookSources","data","items"]{
            let data=Data(("{\"name\":\"合集\",\"\(key)\":[{\"bookSourceUrl\":\"https://example.test\",\"future\":true}]}").utf8)
            let docs=try SourceCodec.decode(data)
            XCTAssertEqual(docs.count,1)
            XCTAssertEqual(docs.first?.fields["future"],.bool(true))
        }
        XCTAssertThrowsError(try SourceCodec.decode(Data(#"{"sources":[{"bookSourceUrl":"https://example.test"},null]}"#.utf8)))
        XCTAssertThrowsError(try SourceCodec.decode(Data(#"{"sources":[],"items":[]}"#.utf8)))
    }
    func testMixedSourcesRoundTrip() throws {
        let data = Data(#"[{"bookSourceUrl":"https://example.test","bookSourceName":"测试","bookSourceType":4,"ruleReview":{"reviewUrl":"x"},"future":{"value":[true,null,123]}},{"sourceUrl":"https://example.test","sourceName":"订阅","jsLib":"function x(){}"}]"#.utf8)
        let sources = try SourceCodec.decode(data)
        XCTAssertEqual(sources.count, 2)
        XCTAssertEqual(sources[0].bookType, .video)
        XCTAssertEqual(sources[1].kind, .rss)
        XCTAssertEqual(try SourceCodec.decode(SourceCodec.encode(sources)), sources)
        XCTAssertEqual(SourceStore.merge(sources, sources).count, 2)
    }
    func testInvalidRejected() {
        XCTAssertThrowsError(try SourceCodec.decode(Data(#"[{"bookSourceUrl":""}]"#.utf8)))
        XCTAssertThrowsError(try SourceCodec.decode(Data("42".utf8)))
    }
    func testUnknownTypeRetained() throws {
        let sources = try SourceCodec.decode(Data(#"{"bookSourceUrl":"x","bookSourceType":99}"#.utf8))
        XCTAssertNil(sources.first?.bookType)
        XCTAssertEqual(try SourceCodec.decode(SourceCodec.encode(sources)), sources)
    }
    func testAtomicPersistence() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = SourceStore(file: folder.appendingPathComponent("sources.json"))
        XCTAssertEqual(try store.load(), [])
        let docs = try SourceCodec.decode(Data(#"{"sourceUrl":"https://example.test"}"#.utf8))
        try store.save(docs)
        XCTAssertEqual(try store.load(), docs)
    }
}
