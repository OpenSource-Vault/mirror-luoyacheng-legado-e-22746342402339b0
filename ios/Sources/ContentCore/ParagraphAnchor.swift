// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CryptoKit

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
