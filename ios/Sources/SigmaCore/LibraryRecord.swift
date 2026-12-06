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
    /// Network/script-facing URL, unchanged in the Android exchange fields.
    public var requestURL: String { fields["url"]?.string ?? "" }
    /// Local chapter key. Normal chapters retain the legacy URL key. Only
    /// distinguishable same-address entries receive a generated local key.
    public var url: String {
        if let key=fields["readerChapterKey"]?.string,key.hasPrefix("reader-chapter://sha256/"),
           key.utf8.count==88,key.dropFirst(24).utf8.allSatisfy({(48...57).contains($0) || (97...102).contains($0)}){return key}
        return requestURL
    }
    public var title: String { fields["title"]?.string ?? "" }
    /// A first-level volume without a link is an inert heading, not a URL.
    /// Match Android WebBook's title+index placeholder and retain the tag.
    public var isLocalVolumeHeading:Bool {
        fields["isVolume"] == .bool(true) &&
        fields["readerVolumeHeading"] == .bool(true)
    }
    public var volumeHeadingText:String? {
        guard isLocalVolumeHeading else{return nil}
        let tag=fields["tag"]?.string ?? ""
        // The reader needs a nonempty display page even when Android's
        // volume body is empty; display the heading rather than fetch a URL.
        return tag.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ? title:tag
    }
    public var index: Int { fields["index"]?.int ?? 0 }
    public init(fields: [String: JSONValue]) { self.fields = fields }
    public init(from decoder: Decoder) throws { fields = try decoder.singleValueContainer().decode([String: JSONValue].self) }
    public func encode(to encoder: Encoder) throws { var c = encoder.singleValueContainer(); try c.encode(fields) }
}
