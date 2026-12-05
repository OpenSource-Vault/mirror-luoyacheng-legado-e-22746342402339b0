// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigmaCore

/// Transfer one reading position without changing book metadata, notes or text.
public struct BookProgressTransfer:Codable,Equatable,Sendable{
    public let version:Int
    public let bookID:String
    public let position:ReadingPosition
    public let exported:Date
    public static let maxBytes=32*1024
    public init(book:LibraryRecord,now:Date=Date())throws{
        guard let position=book.readingPosition else{throw ReadingStateError.invalid}
        self.version=1;self.bookID=book.id;self.position=position;self.exported=now
        try validate()
    }
    public func validate()throws{
        guard version==1,!bookID.isEmpty,bookID.utf8.count<=8192,!bookID.contains("\0"),position.valid,exported.timeIntervalSince1970.isFinite else{throw ReadingStateError.invalid}
    }
    public func data()throws->Data{
        try validate()
        let value=try JSONEncoder().encode(self)
        guard value.count<=Self.maxBytes else{throw ReadingStateError.limit}
        return value
    }
    public static func decode(_ bytes:Data)throws->Self{
        guard bytes.count<=maxBytes else{throw ReadingStateError.limit}
        let value=try JSONDecoder().decode(Self.self,from:bytes);try value.validate();return value
    }
    public func target(book:LibraryRecord,chapters:[ChapterRecord])throws->ReadingPosition{
        try validate()
        guard book.id==bookID,let chapter=chapters.first(where:{$0.bookURL==bookID && $0.url==position.chapterURL && $0.index==position.chapterIndex && $0.title==position.chapterTitle}),chapter.fields["isVolume"] != .bool(true) else{throw ReadingStateError.conflict}
        return position
    }
}
