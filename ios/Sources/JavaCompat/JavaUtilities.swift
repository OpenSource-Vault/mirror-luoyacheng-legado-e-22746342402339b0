// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import CoreFoundation
import CryptoKit
import ZIPFoundation

public enum JavaUtilityError: Error { case invalidInput, unsupportedEncoding, unsupportedFlags, limitExceeded, unknownMethod }

/// Pure, bounded utilities. No file, network, credentials or platform object access.
public enum JavaUtilities {
    public static let maxInput = 256 * 1024
    private static func bound(_ text: String) throws {
        guard text.utf8.count <= maxInput else { throw JavaUtilityError.limitExceeded }
    }
    public static func encoding(_ name: String) throws -> String.Encoding {
        switch name.lowercased() {
        case "utf-8", "utf8": return .utf8
        case "utf-16le": return .utf16LittleEndian
        case "utf-16be": return .utf16BigEndian
        case "utf-16": return .utf16
        case "ascii", "us-ascii": return .ascii
        case "latin1", "iso-8859-1": return .isoLatin1
        default:
            let cf = CFStringConvertIANACharSetNameToEncoding(name as CFString)
            guard cf != kCFStringEncodingInvalidId else { throw JavaUtilityError.unsupportedEncoding }
            return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
        }
    }
    public static func bytes(_ text: String, charset: String = "UTF-8") throws -> Data {
        try bound(text)
        guard let value = text.data(using: try encoding(charset), allowLossyConversion: false) else { throw JavaUtilityError.invalidInput }
        guard value.count <= maxInput else { throw JavaUtilityError.limitExceeded }
        return value
    }
    public static func text(_ data: Data, charset: String = "UTF-8") throws -> String {
        guard data.count <= maxInput else { throw JavaUtilityError.limitExceeded }
        guard let value = String(data: data, encoding: try encoding(charset)) else { throw JavaUtilityError.invalidInput }
        try bound(value)
        return value
    }
    /// Java String.getBytes("UTF-16") emits a big-endian BOM, unlike
    /// Foundation's native-endian default. Keep strict helpers for file parsing.
    public static func javaBytes(_ value:String,charset:String="UTF-8")throws->Data{
        let enc=try encoding(charset)
        if enc == .ascii || enc == .isoLatin1{
            try bound(value)
            let max:UInt32=enc == .ascii ? 127:255
            return Data(value.unicodeScalars.map{ $0.value<=max ? UInt8($0.value):63 })
        }
        if enc == .utf16{
            try bound(value)
            if value.isEmpty{return Data()}
            let raw=try bytes(value,charset:"UTF-16BE")
            guard raw.count<=maxInput-2 else{throw JavaUtilityError.limitExceeded}
            return Data([0xFE,0xFF])+raw
        }
        return try bytes(value,charset:charset)
    }
    /// Java String(byte[]) replaces malformed UTF-8. Other encodings remain
    /// strict until their replacement behavior is explicitly covered.
    public static func javaText(_ data:Data,charset:String="UTF-8")throws->String{
        guard data.count<=maxInput else{throw JavaUtilityError.limitExceeded}
        let enc=try encoding(charset)
        if enc == .ascii || enc == .isoLatin1{
            var result=""
            for byte in data{
                let value:UInt32=enc == .ascii && byte>127 ? 0xFFFD:UInt32(byte)
                if let scalar=UnicodeScalar(value){result.unicodeScalars.append(scalar)}
            }
            try bound(result)
            return result
        }
        if enc == .utf8{
            let result=String(decoding:data,as:UTF8.self)
            try bound(result)
            return result
        }
        if enc == .utf16{
            if data.isEmpty{return ""}
            if data.starts(with:[0xFE,0xFF]){return try text(Data(data.dropFirst(2)),charset:"UTF-16BE")}
            if data.starts(with:[0xFF,0xFE]){return try text(Data(data.dropFirst(2)),charset:"UTF-16LE")}
            return try text(data,charset:"UTF-16BE")
        }
        return try text(data,charset:charset)
    }
    // Android Base64 flags: NO_PADDING=1, NO_WRAP=2, CRLF=4, URL_SAFE=8.
    public static func base64Encode(_ text: String, flags: Int = 2) throws -> String {
        try base64EncodeBytes(bytes(text),flags:flags)
    }
    public static func base64EncodeBytes(_ data:Data,flags:Int=2)throws->String{
        guard (0...15).contains(flags) else { throw JavaUtilityError.unsupportedFlags }
        guard data.count<=maxInput else{throw JavaUtilityError.limitExceeded}
        var result = data.base64EncodedString()
        if flags & 8 != 0 { result = result.replacingOccurrences(of:"+",with:"-").replacingOccurrences(of:"/",with:"_") }
        if flags & 1 != 0 { result = result.replacingOccurrences(of:"=",with:"") }
        if flags & 2 == 0, !result.isEmpty {
            let chars = Array(result)
            let newline = flags & 4 != 0 ? "\r\n" : "\n"
            result = stride(from:0,to:chars.count,by:76).map { String(chars[$0..<min($0+76,chars.count)]) }.joined(separator:newline) + newline
        }
        return result
    }
    public static func base64Bytes(_ value: String, flags: Int = 0) throws -> Data {
        try bound(value)
        guard (0...15).contains(flags) else { throw JavaUtilityError.unsupportedFlags }
        var input = value.filter { !$0.isWhitespace }
        if flags & 8 != 0 { input = input.replacingOccurrences(of:"-",with:"+").replacingOccurrences(of:"_",with:"/") }
        guard input.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || [43,47,61].contains($0) }) else { throw JavaUtilityError.invalidInput }
        if input.count % 4 == 1 { throw JavaUtilityError.invalidInput }
        if !input.contains("=") { input += String(repeating:"=",count:(4-input.count%4)%4) }
        guard let data = Data(base64Encoded:input) else { throw JavaUtilityError.invalidInput }
        return data
    }
    public static func hex(_ data: Data) -> String { data.map { String(format:"%02x",$0) }.joined() }
    public static func unhex(_ input: String) throws -> Data {
        try bound(input)
        let chars = Array(input.utf8)
        guard chars.count % 2 == 0 else { throw JavaUtilityError.invalidInput }
        func nibble(_ b:UInt8) -> UInt8? {
            switch b { case 48...57:return b-48; case 65...70:return b-55; case 97...102:return b-87; default:return nil }
        }
        var result = Data()
        for i in stride(from:0,to:chars.count,by:2) {
            guard let a=nibble(chars[i]),let b=nibble(chars[i+1]) else { throw JavaUtilityError.invalidInput }
            result.append(a*16+b)
        }
        return result
    }
    /// Upstream getZipByteArrayContent supports a hex-encoded archive or a URL.
    /// This pure helper implements the local hex case without extracting files.
    public static func zipContent(_ hex:String,path:String)throws->Data{try zipContent(unhex(hex),path:path)}
    public static func zipContent(_ raw:Data,path:String)throws->Data{
        guard raw.count<=256*1024 else{throw JavaUtilityError.limitExceeded}
        guard !path.isEmpty,path.utf8.count<=2048,!path.hasPrefix("/"),!path.contains("\\"),!path.contains(":"),
              !path.contains("\0"),path.split(separator:"/",omittingEmptySubsequences:false).allSatisfy({!$0.isEmpty && $0 != "." && $0 != ".."}) else{throw JavaUtilityError.invalidInput}
        let archive=try Archive(data:raw,accessMode:.read)
        var match:Entry?,count=0
        for entry in archive{
            count+=1;guard count<=1024 else{throw JavaUtilityError.limitExceeded}
            if entry.path==path{
                guard match==nil,entry.type == .file,entry.uncompressedSize<=UInt64(64*1024) else{throw JavaUtilityError.invalidInput}
                match=entry
            }
        }
        guard let match else{throw JavaUtilityError.invalidInput}
        var data=Data()
        let crc=try archive.extract(match){chunk in
            try Task.checkCancellation()
            guard chunk.count<=64*1024-data.count else{throw JavaUtilityError.limitExceeded}
            data.append(chunk)
        }
        guard crc==match.checksum,data.count==Int(match.uncompressedSize) else{throw JavaUtilityError.invalidInput}
        return data
    }
    public static func zipText(_ data:Data,charset:String?=nil)throws->String{
        if let charset{return try text(data,charset:charset)}
        if data.starts(with:[0xEF,0xBB,0xBF]){return try text(Data(data.dropFirst(3)))}
        if data.starts(with:[0xFF,0xFE]){return try text(Data(data.dropFirst(2)),charset:"UTF-16LE")}
        if data.starts(with:[0xFE,0xFF]){return try text(Data(data.dropFirst(2)),charset:"UTF-16BE")}
        for encoding in ["UTF-8","GB18030","Big5"]{
            if let value=try? text(data,charset:encoding){return value}
        }
        throw JavaUtilityError.unsupportedEncoding
    }
    public static func formEncode(_ text: String, charset: String = "UTF-8") throws -> String {
        try bound(text)
        let selected = try encoding(charset)
        let safe = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._*".unicodeScalars)
        var result = "", pending = ""
        // Java URLEncoder leaves ASCII safe characters and spaces intact and
        // encodes consecutive unsafe characters as one run in the chosen charset.
        func flush() throws {
            guard !pending.isEmpty else { return }
            let data: Data
            if selected == .utf16 {
                // Java UTF-16 emits a big-endian BOM for each encoded run.
                data = Data([0xFE, 0xFF]) + (try bytes(pending, charset: "UTF-16BE"))
            } else {
                data = try javaBytes(pending, charset: charset)
            }
            result += data.map { String(format:"%%%02X",$0) }.joined()
            pending = ""
        }
        for scalar in text.unicodeScalars {
            if safe.contains(scalar) || scalar.value == 32 {
                try flush()
                result += scalar.value == 32 ? "+" : String(scalar)
            } else {
                pending.unicodeScalars.append(scalar)
            }
        }
        try flush()
        return result
    }
    public static func convertChinese(_ text: String, simplified: Bool) throws -> String {
        try bound(text)
        let transform = StringTransform(rawValue: simplified ? "Traditional-Simplified" : "Simplified-Traditional")
        guard let value = text.applyingTransform(transform,reverse:false) else { throw JavaUtilityError.invalidInput }
        try bound(value)
        return value
    }
    /// Java SimpleTimeZone offset is milliseconds, not hours.
    public static func formatTime(_ milliseconds: Int64, pattern: String, offsetMilliseconds: Int = 0) throws -> String {
        guard pattern.utf8.count <= 128, (-86_400_000...86_400_000).contains(offsetMilliseconds),
              offsetMilliseconds % 1000 == 0, let zone=TimeZone(secondsFromGMT:offsetMilliseconds/1000),
              (-62_135_596_800_000...253_402_300_799_999).contains(milliseconds) else { throw JavaUtilityError.invalidInput }
        let formatter=DateFormatter()
        formatter.locale=Locale(identifier:"en_US_POSIX")
        formatter.calendar=Calendar(identifier:.gregorian)
        formatter.timeZone=zone
        formatter.dateFormat=pattern
        return formatter.string(from:Date(timeIntervalSince1970:Double(milliseconds)/1000))
    }
    /// Android AppConst.dateFormat: device timezone, yyyy/MM/dd HH:mm.
    public static func formatLocalTime(_ milliseconds:Int64, zone:TimeZone = .current) throws -> String {
        guard (-62_135_596_800_000...253_402_300_799_999).contains(milliseconds) else { throw JavaUtilityError.invalidInput }
        let formatter=DateFormatter()
        formatter.locale=Locale(identifier:"en_US_POSIX")
        formatter.calendar=Calendar(identifier:.gregorian)
        formatter.timeZone=zone
        formatter.dateFormat="yyyy/MM/dd HH:mm"
        return formatter.string(from:Date(timeIntervalSince1970:Double(milliseconds)/1000))
    }
    /// UTF-8 digest algorithms supported by CryptoKit. Legacy MD5/SHA1
    /// are provided solely for compatibility, not as secure password hashes.
    public static func digest(_ text:String,algorithm:String)throws->Data{
        try digestBytes(bytes(text),algorithm:algorithm)
    }
    public static func digestBytes(_ input:Data,algorithm:String)throws->Data{
        guard input.count<=maxInput else{throw JavaUtilityError.limitExceeded}
        switch algorithm.uppercased(){
        case "MD5":return Data(Insecure.MD5.hash(data:input))
        case "SHA1","SHA-1":return Data(Insecure.SHA1.hash(data:input))
        case "SHA256","SHA-256":return Data(SHA256.hash(data:input))
        case "SHA384","SHA-384":return Data(SHA384.hash(data:input))
        case "SHA512","SHA-512":return Data(SHA512.hash(data:input))
        default:throw JavaUtilityError.unknownMethod
        }
    }
    public static func hmac(_ text:String,algorithm:String,key:String)throws->Data{
        let input=try bytes(text),secret=SymmetricKey(data:try bytes(key))
        switch algorithm.uppercased(){
        case "HMACMD5":return Data(HMAC<Insecure.MD5>.authenticationCode(for:input,using:secret))
        case "HMACSHA1","HMACSHA-1":return Data(HMAC<Insecure.SHA1>.authenticationCode(for:input,using:secret))
        case "HMACSHA256","HMACSHA-256":return Data(HMAC<SHA256>.authenticationCode(for:input,using:secret))
        case "HMACSHA384","HMACSHA-384":return Data(HMAC<SHA384>.authenticationCode(for:input,using:secret))
        case "HMACSHA512","HMACSHA-512":return Data(HMAC<SHA512>.authenticationCode(for:input,using:secret))
        default:throw JavaUtilityError.unknownMethod
        }
    }
    public struct URLFields:Sendable,Equatable{
        public let host:String
        public let origin:String
        public let pathname:String
        public let searchParams:[String:String]?
    }
    public static func urlFields(_ raw:String,base:String?=nil)throws->URLFields{
        guard raw.utf8.count<=8192,(base?.utf8.count ?? 0)<=8192,!raw.contains("\0") else{throw JavaUtilityError.invalidInput}
        let baseURL:URL?
        if let base,!base.isEmpty{
            guard let parsed=URL(string:base),let scheme=parsed.scheme?.lowercased(),["http","https"].contains(scheme),parsed.host != nil else{throw JavaUtilityError.invalidInput}
            baseURL=parsed
        }else{baseURL=nil}
        guard let url=URL(string:raw,relativeTo:baseURL)?.absoluteURL,let parts=URLComponents(url:url,resolvingAgainstBaseURL:true),
              let scheme=parts.scheme?.lowercased(),["http","https"].contains(scheme),let host=parts.host,!host.isEmpty,parts.user==nil,parts.password==nil else{throw JavaUtilityError.invalidInput}
        var params:[String:String]?
        if let query=parts.percentEncodedQuery{
            var values:[String:String]=[:]
            for pair in query.split(separator:"&",omittingEmptySubsequences:false){
                let pieces=pair.split(separator:"=",maxSplits:1,omittingEmptySubsequences:false)
                guard pieces.count==2 else{continue}
                guard let value=String(pieces[1]).replacingOccurrences(of:"+",with:" ").removingPercentEncoding else{throw JavaUtilityError.invalidInput}
                values[String(pieces[0])]=value
                guard values.count<=256 else{throw JavaUtilityError.limitExceeded}
            }
            params=values
        }
        let displayHost=host.contains(":") && !host.hasPrefix("[") ? "["+host+"]":host
        let origin=scheme+"://"+displayHost+(parts.port.map{":\($0)"} ?? "")
        return URLFields(host:host,origin:origin,pathname:parts.percentEncodedPath,searchParams:params)
    }
    public static func randomUUID() -> String { UUID().uuidString.lowercased() }
    public static func md5(_ text:String) throws -> String { hex(Data(Insecure.MD5.hash(data:try bytes(text)))) }
    public static func sha256(_ text:String) throws -> String { hex(Data(SHA256.hash(data:try bytes(text)))) }
}
