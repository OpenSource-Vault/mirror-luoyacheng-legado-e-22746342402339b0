// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CryptoKit
import SigmaCore
import BookSearchCore

/// UTF-16 offsets are meaningful within an unchanged paragraph. Keep only a
/// digest and relative offset, never a copy of the text in reading history.
public enum ParagraphAnchor {
    private static func fingerprint(_ text: NSString, _ range: NSRange) -> String? {
        guard (8...8192).contains(range.length) else { return nil }
        let paragraph = text.substring(with: range)
        guard !paragraph.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return Data(SHA256.hash(data: Data(paragraph.utf8))).base64EncodedString()
    }

    public static func capture(_ value: String, offset: Int) -> String? {
        let text = value as NSString
        guard (0..<text.length).contains(offset) else { return nil }
        var start = 0, end = 0
        text.getParagraphStart(&start, end: nil, contentsEnd: &end, for: NSRange(location:offset,length:1))
        guard offset < end, let hash = fingerprint(text,NSRange(location:start,length:end-start)) else { return nil }
        return "\(offset-start):\(hash)"
    }

    public static func restore(_ anchor: String?, in value: String) -> Int? {
        guard let anchor, anchor.utf8.count <= 80 else { return nil }
        let parts = anchor.split(separator:":",maxSplits:1)
        guard parts.count == 2, let delta = Int(parts[0]), (0..<8192).contains(delta) else { return nil }
        let text = value as NSString
        var cursor = 0, found: Int?
        for _ in 0..<4096 {
            if cursor == text.length { return found }
            var next = 0, end = 0
            text.getParagraphStart(nil,end:&next,contentsEnd:&end,for:NSRange(location:cursor,length:1))
            guard next > cursor else { return nil }
            let range = NSRange(location:cursor,length:end-cursor)
            if delta < range.length, let hash = fingerprint(text,range), hash == parts[1] {
                guard found == nil else { return nil }
                found = text.rangeOfComposedCharacterSequence(at:cursor+delta).location
            }
            cursor = next
        }
        return cursor == text.length ? found : nil
    }
}

extension SourceSwitch {
    /// Only carry the position after fetching the selected chapter. Positions
    /// across editions are comparable when bodies match or a paragraph is unique.
    public static func restoringPosition(in replacement:LibraryRecord,previous:LibraryRecord,
                                         oldChapters:[ChapterRecord],newChapters:[ChapterRecord],
                                         verifiedText:String)throws->LibraryRecord{
        guard let original=previous.readingPosition,let target=replacement.readingPosition,
              oldChapters.contains(where:{$0.url==original.chapterURL && $0.index==original.chapterIndex}),
              suggestedChapter(previous:previous,oldChapters:oldChapters,newChapters:newChapters)==target.chapterIndex,
              newChapters.contains(where:{$0.index==target.chapterIndex && $0.url==target.chapterURL && isReadable($0)}),
              !verifiedText.isEmpty else{return replacement}
        let digest=SHA256.hash(data:Data(verifiedText.utf8)).map{String(format:"%02x",$0)}.joined()
        let body=verifiedText as NSString
        let offset:Int
        if original.contentDigest==digest,(0..<body.length).contains(original.offset){
            offset=body.rangeOfComposedCharacterSequence(at:original.offset).location
        }else if let found=ParagraphAnchor.restore(original.paragraphAnchor,in:verifiedText){
            offset=found
        }else{return replacement}
        let position=ReadingPosition(chapterURL:target.chapterURL,chapterIndex:target.chapterIndex,
            chapterTitle:target.chapterTitle,offset:offset,contentDigest:digest,
            paragraphAnchor:ParagraphAnchor.capture(verifiedText,offset:offset))
        return try replacement.updatingReading(position:position)
    }
}
