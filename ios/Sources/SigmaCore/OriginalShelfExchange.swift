// SPDX-License-Identifier: GPL-3.0-only
// CCSSNE BookshelfViewModel.exportBookshelf: name, author, intro only.
import Foundation

public struct OriginalShelfEntry:Codable,Equatable,Sendable,Identifiable{
    public let name:String
    public let author:String?
    public let intro:String?
    public var id:String{name+"\u{0}"+(author ?? "")}
    public init(name:String,author:String?,intro:String?){self.name=name;self.author=author;self.intro=intro}
    public init(book:LibraryRecord){
        name=book.title;author=book.author;intro=book.fields["customIntro"]?.string ?? book.fields["intro"]?.string
    }
    public static func decode(_ data:Data)throws->[Self]{
        guard data.count<=4*1024*1024 else{throw CocoaError(.fileReadTooLarge)}
        let values=try JSONDecoder().decode([Self].self,from:data)
        guard values.count<=4096,values.allSatisfy({!$0.name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && $0.name.utf8.count<=1024 && ($0.author?.utf8.count ?? 0)<=1024 && ($0.intro?.utf8.count ?? 0)<=65536}) else{throw CocoaError(.fileReadCorruptFile)}
        var ids=Set<String>()
        return values.filter{ids.insert($0.id).inserted}
    }
    public static func encode(_ books:[LibraryRecord])throws->Data{
        let encoder=JSONEncoder();encoder.outputFormatting=[.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
        let data=try encoder.encode(books.map{Self(book:$0)})
        _=try decode(data);return data
    }
}
