// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigmaCore

public enum SourceKind: String, Codable, Sendable { case book, rss }
public enum BookSourceType: Int, CaseIterable, Sendable { case text = 0, audio, image, file, video }
public enum SourceImportError: Error, Equatable, LocalizedError {
    case expectedObjectOrArray, invalidRecord(Int), tooLarge, malformedJSON
    public var errorDescription:String?{
        switch self{
        case .expectedObjectOrArray:return "不是书源 JSON 对象或数组"
        case .invalidRecord(let i):return "第 \(i+1) 条书源缺少有效标识"
        case .tooLarge:return "书源文件超过 32 MiB"
        case .malformedJSON:return "JSON 格式损坏或字符编码不受支持"
        }
    }
}

public struct SourceDocument: Identifiable, Equatable, Sendable {
    public let kind: SourceKind
    public let fields: [String: JSONValue]
    public init(kind:SourceKind,fields:[String:JSONValue]){self.kind=kind;self.fields=fields}
    public var url: String { fields[kind == .book ? "bookSourceUrl" : "sourceUrl"]?.string ?? "" }
    public var name: String { fields[kind == .book ? "bookSourceName" : "sourceName"]?.string ?? url }
    public var id: String { kind.rawValue + ":" + url }
    public var bookType: BookSourceType? {
        guard kind == .book else { return nil }
        if let field = fields["bookSourceType"] {
            guard let value = field.int else { return nil }
            return BookSourceType(rawValue: value)
        }
        return .text
    }
}

public enum SourceCodec {
    static func root(_ data:Data)throws->JSONValue {
        guard data.count <= 32 * 1024 * 1024 else { throw SourceImportError.tooLarge }
        let bytes:Data
        if data.starts(with:[0xef,0xbb,0xbf]){bytes=Data(data.dropFirst(3))}
        else if data.starts(with:[0xff,0xfe]) || data.starts(with:[0xfe,0xff]){
            guard let text=String(data:data,encoding:.utf16) else{throw SourceImportError.expectedObjectOrArray}
            bytes=Data(text.utf8)
        }else{bytes=data}
        guard bytes.count<=32*1024*1024 else{throw SourceImportError.tooLarge}
        do{return try JSONDecoder().decode(JSONValue.self,from:bytes)}catch{throw SourceImportError.malformedJSON}
    }
    public static func decode(_ data:Data)throws->[SourceDocument]{try documents(from:root(data))}
    static func documents(from root:JSONValue)throws->[SourceDocument]{
        let items: [JSONValue]
        switch root {
        case .object(let object):
            if object["bookSourceUrl"] != nil || object["sourceUrl"] != nil{items=[root]}
            else{
                // Collection wrappers are data only; do not interpret nested URLs as a manifest.
                let arrays=["sources","bookSources","data","items"].compactMap{key -> [JSONValue]? in
                    guard case .array(let values)?=object[key] else{return nil};return values
                }
                guard arrays.count==1,let values=arrays.first,!values.isEmpty else{throw SourceImportError.invalidRecord(0)}
                items=values
            }
        case .array(let values): items = values
        default: throw SourceImportError.expectedObjectOrArray
        }
        return try items.enumerated().map { index, item in
            guard case .object(let fields) = item else { throw SourceImportError.invalidRecord(index) }
            let book = fields["bookSourceUrl"]?.string
            let rss = fields["sourceUrl"]?.string
            guard (book != nil) != (rss != nil),
                  let identity = book ?? rss, !identity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !identity.contains("\0")
            else { throw SourceImportError.invalidRecord(index) }
            return SourceDocument(kind: book != nil ? .book : .rss, fields: fields)
        }
    }
    public static func encode(_ documents: [SourceDocument]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(JSONValue.array(documents.map { .object($0.fields) }))
    }
}

/// Local-only atomic JSON persistence for phase 0.1; replace behind repository API with SQLite in 0.2.
public struct SourceStore: Sendable {
    public let file: URL
    public init(file: URL) { self.file = file }
    public func load() throws -> [SourceDocument] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try SourceCodec.decode(Data(contentsOf: file))
    }
    public func save(_ sources: [SourceDocument]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try SourceCodec.encode(sources).write(to: file, options: .atomic)
    }
    public static func merge(_ existing: [SourceDocument], _ incoming: [SourceDocument]) -> [SourceDocument] {
        var result: [SourceDocument] = []
        var indices: [String: Int] = [:]
        for item in existing + incoming {
            if let index = indices[item.id] { result[index] = item }
            else { indices[item.id] = result.count; result.append(item) }
        }
        return result
    }
}
