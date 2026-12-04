// SPDX-License-Identifier: GPL-3.0-only
import Foundation
extension LibraryRecord {
    public var isLocalEPUB:Bool {
        origin=="reader-local-epub" && id.hasPrefix("reader-local://epub/") && fields["readerLocalFormat"] == .string("epub")
    }
    public var isLocalBook:Bool {isLocalText || isLocalEPUB}
    public var localCoverAsset:String? {fields["readerCoverAsset"]?.string}
    public var isLocalText:Bool {
        origin=="reader-local-txt" && id.hasPrefix("reader-local://txt/") && fields["readerLocalFormat"] == .string("txt")
    }
}

extension ChapterRecord {
    public var localImageAssets:[String] {
        guard case .array(let values)=fields["readerImageAssets"] else{return []}
        return values.compactMap(\.string)
    }
}

extension LibraryRecord {
    public var isComic:Bool {fields["readerMediaType"]?.int==2 && !isLocalBook}
}

extension LibraryRecord {
    public var isAudio:Bool {fields["readerMediaType"]?.int==1 && !isLocalBook}
    public var isVideo:Bool {fields["readerMediaType"]?.int==4 && !isLocalBook}
    public var isTextBook:Bool {!isComic && !isAudio && !isVideo}
}
