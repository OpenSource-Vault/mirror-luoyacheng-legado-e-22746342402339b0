// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CoreFoundation

public enum TextDecodingError: Error { case unsupportedEncoding(String), invalidBytes }
public enum ResponseTextDecoder {
    public static func decode(_ data: Data, explicit: String? = nil, contentType: String? = nil) throws -> String {
        if let explicit, !explicit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return try decode(data, name: explicit)
        }
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { return try decode(Data(data.dropFirst(3)), name: "utf-8") }
        if data.starts(with:[0x00,0x00,0xFE,0xFF]){return try decode(Data(data.dropFirst(4)),name:"utf-32be")}
        if data.starts(with:[0xFF,0xFE,0x00,0x00]){return try decode(Data(data.dropFirst(4)),name:"utf-32le")}
        if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return try decode(data, name: "utf-16") }
        let pattern = #"(?i)charset\s*=\s*["']?([a-zA-Z0-9_\-]+)"#
        func charset(_ text: String) -> String? {
            guard let rx = try? NSRegularExpression(pattern: pattern),
                  let match = rx.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let range = Range(match.range(at: 1), in: text) else { return nil }
            return String(text[range])
        }
        if let contentType, let name = charset(contentType) { return try decode(data, name: name) }
        let prefix = String(decoding: data.prefix(4096), as: UTF8.self)
        // XML feeds often declare encoding rather than charset. Only inspect
        // the leading declaration, not arbitrary text in the response.
        if prefix.hasPrefix("<?xml"),let end=prefix.range(of:"?>"){
            let declaration=String(prefix[..<end.upperBound])
            let pattern = #"(?i)\bencoding\s*=\s*["']([A-Za-z0-9_-]+)["']"#
            if let regex=try? NSRegularExpression(pattern:pattern),let match=regex.firstMatch(in:declaration,range:NSRange(declaration.startIndex...,in:declaration)),let range=Range(match.range(at:1),in:declaration){
                return try decode(data,name:String(declaration[range]))
            }
        }
        if let name = charset(prefix) { return try decode(data, name: name) }
        if let text = String(data: data, encoding: .utf8) { return text }
        return try decode(data, name: "gb18030")
    }
    private static func decode(_ data: Data, name: String) throws -> String {
        let normalized = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let encoding: String.Encoding
        switch normalized {
        case "utf-8", "utf8": encoding = .utf8
        case "utf-16", "utf16": encoding = .utf16
        case "utf-16le": encoding = .utf16LittleEndian
        case "utf-16be": encoding = .utf16BigEndian
        case "utf-32","utf32":encoding = .utf32
        case "utf-32le":encoding = .utf32LittleEndian
        case "utf-32be":encoding = .utf32BigEndian
        case "iso-8859-1", "latin1": encoding = .isoLatin1
        case "ascii", "us-ascii": encoding = .ascii
        default:
            let label = normalized == "gbk" || normalized == "gb2312" ? "gb18030" : normalized
            #if canImport(Darwin)
            let cf = CFStringConvertIANACharSetNameToEncoding(label as CFString)
            guard cf != kCFStringEncodingInvalidId else { throw TextDecodingError.unsupportedEncoding(name) }
            encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
            #else
            throw TextDecodingError.unsupportedEncoding(label)
            #endif
        }
        guard let text = String(data: data, encoding: encoding) else { throw TextDecodingError.invalidBytes }
        return text
    }
}
