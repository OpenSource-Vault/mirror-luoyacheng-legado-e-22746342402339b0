// SPDX-License-Identifier: GPL-3.0-only
import Foundation

public struct OriginalChapterEdit:Codable,Equatable,Sendable{
    public let title:String
    public let text:String
    public init(title:String,text:String){self.title=title;self.text=text}
    public var valid:Bool{!text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && text.utf8.count<=512*1024 && title.utf8.count<=8192}
}
extension LibraryRecord{
    public var chapterEdits:[String:OriginalChapterEdit]{
        guard let field=fields["readerChapterEdits"],let bytes=try? JSONEncoder().encode(field),bytes.count<=2*1024*1024,
              let values=try? JSONDecoder().decode([String:OriginalChapterEdit].self,from:bytes),values.count<=64,values.values.allSatisfy(\.valid) else{return [:]}
        return values
    }
    public func updatingChapterEdit(url:String,edit:OriginalChapterEdit?)throws->LibraryRecord{
        guard !url.isEmpty,url.utf8.count<=8192,edit?.valid ?? true else{throw ReadingStateError.invalid}
        var values=chapterEdits;values[url]=edit
        let data=try JSONEncoder().encode(values)
        guard values.count<=64,data.count<=2*1024*1024 else{throw ReadingStateError.limit}
        var next=fields
        if values.isEmpty{next.removeValue(forKey:"readerChapterEdits")}
        else{next["readerChapterEdits"]=try JSONDecoder().decode(JSONValue.self,from:data)}
        return LibraryRecord(fields:next)
    }
}
