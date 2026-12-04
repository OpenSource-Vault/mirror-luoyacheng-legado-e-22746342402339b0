// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Field names match the Android exchange model. Unknown values stay in fields.
public struct LibraryRecord: Codable, Equatable, Sendable, Identifiable {
    public let fields: [String: JSONValue]
    public var id: String { fields["bookUrl"]?.string ?? "" }
    public var title: String { fields["name"]?.string ?? "" }
    public var author: String { fields["author"]?.string ?? "" }
    public var origin: String? { fields["origin"]?.string }
    public var tocURL: String? { fields["tocUrl"]?.string }
    public var chapterIndex: Int { fields["durChapterIndex"]?.int ?? 0 }
    public var characterOffset: Int { fields["durChapterPos"]?.int ?? 0 }
    public init(fields: [String: JSONValue]) { self.fields = fields }
    public init(from decoder: Decoder) throws { fields = try decoder.singleValueContainer().decode([String: JSONValue].self) }
    public func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(fields) }
}
public struct ChapterRecord: Codable, Equatable, Sendable {
    public let fields: [String: JSONValue]
    public var bookURL: String { fields["bookUrl"]?.string ?? "" }
    public var url: String { fields["url"]?.string ?? "" }
    public var title: String { fields["title"]?.string ?? "" }
    public var index: Int { fields["index"]?.int ?? 0 }
    public init(fields: [String: JSONValue]) { self.fields = fields }
    public init(from decoder: Decoder) throws { fields = try decoder.singleValueContainer().decode([String: JSONValue].self) }
    public func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(fields) }
}
