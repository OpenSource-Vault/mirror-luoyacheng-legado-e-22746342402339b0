// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigmaCore

public enum SourceKind: String, Codable, Sendable { case book, rss }
public enum BookSourceType: Int, CaseIterable, Sendable { case text = 0, audio, image, file, video }
public enum SourceImportError: Error, Equatable { case expectedObjectOrArray, invalidRecord(Int), tooLarge }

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
    public static func decode(_ data: Data) throws -> [SourceDocument] {
        guard data.count <= 32 * 1024 * 1024 else { throw SourceImportError.tooLarge }
        let root = try JSONDecoder().decode(JSONValue.self, from: data)
        let items: [JSONValue]
        switch root {
        case .object: items = [root]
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
