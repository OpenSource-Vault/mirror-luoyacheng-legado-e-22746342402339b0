// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// TextKit uses UTF-16 offsets, relative to either a visible page or the chapter.
public enum ReaderTextSelection {
    private static func valid(_ range: NSRange, in length: Int) -> Bool {
        range.location >= 0 && range.location != NSNotFound && range.location <= length
            && range.length > 0 && range.length <= length - range.location
    }

    public static func chapterRange(_ range: NSRange, page: NSRange, text: NSString) -> NSRange? {
        guard valid(page, in: text.length), valid(range, in: page.length) else { return nil }
        let absolute = NSRange(location: page.location + range.location, length: range.length)
        let composed = text.rangeOfComposedCharacterSequences(for: absolute)
        guard composed.location >= page.location, NSMaxRange(composed) <= NSMaxRange(page) else { return nil }
        return composed
    }

    /// The word initially touched stays selected even when the finger
    /// reverses direction. UITextInput supplies insertion offsets in UTF-16.
    public static func extending(_ word: NSRange, to offset: Int, in text: NSString) -> NSRange? {
        guard valid(word, in: text.length), (0...text.length).contains(offset) else { return nil }
        let start = min(offset, word.location)
        let end = max(offset, NSMaxRange(word))
        return text.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: end - start))
    }

    /// A tokenizer can decline punctuation, indent space or the insertion point after the last glyph.
    /// Stay close to the finger even for very long chapters.
    public static func nearestCharacter(to offset: Int, in text: NSString) -> NSRange? {
        guard offset >= 0, offset <= text.length, text.length > 0 else { return nil }
        for distance in 0..<32 {
            for index in [offset + distance, offset - distance - 1] where index >= 0 && index < text.length {
                let range = text.rangeOfComposedCharacterSequence(at: index)
                if !text.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return range
                }
            }
        }
        return nil
    }
}
