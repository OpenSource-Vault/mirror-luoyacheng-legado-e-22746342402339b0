// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import NetworkCore

/// Explicit user-configured GET endpoint. Text is sent only in one query
/// parameter, with no cookies, credentials, scripts or cross-origin redirect.
public struct HTTPSpeechPlan:Sendable{
    public let origin:HTTPSOrigin
    private let template:String
    public init(template:String)throws{
        let raw=template.trimmingCharacters(in:.whitespacesAndNewlines)
        guard raw.utf8.count<=2048,!raw.contains("\0"),!raw.contains("\r"),!raw.contains("\n"),
              raw.components(separatedBy:"{{text}}").count==2,
              let parts=URLComponents(string:raw.replacingOccurrences(of:"{{text}}",with:"READER_TEXT_PLACEHOLDER")),
              let url=parts.url,let origin=HTTPSOrigin(url),parts.fragment==nil,
              !parts.percentEncodedPath.contains("READER_TEXT_PLACEHOLDER"),
              let query=parts.queryItems,query.filter({$0.value=="READER_TEXT_PLACEHOLDER"}).count==1,
              !query.contains(where:{$0.name.contains("READER_TEXT_PLACEHOLDER") || ($0.value?.contains("READER_TEXT_PLACEHOLDER")==true && $0.value != "READER_TEXT_PLACEHOLDER")}),
              !raw.replacingOccurrences(of:"{{text}}",with:"").contains("{"),
              !raw.replacingOccurrences(of:"{{text}}",with:"").contains("}") else{throw HTTPSpeechError.invalid}
        self.origin=origin;self.template=raw
    }
    public func request(text:String)throws->SourceRequest{
        guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,text.utf16.count<=400,text.utf8.count<=1600,!text.contains("\0") else{throw HTTPSpeechError.invalid}
        let allowed=CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        guard let encoded=text.addingPercentEncoding(withAllowedCharacters:allowed),
              let url=URL(string:template.replacingOccurrences(of:"{{text}}",with:encoded)),
              origin.allows(url),url.absoluteString.utf8.count<=8192 else{throw HTTPSpeechError.invalid}
        return SourceRequest(url:url)
    }
    public func audio(_ response:SourceResponse)throws->Data{
        let mime=response.contentType?.split(separator:";").first?.trimmingCharacters(in:.whitespacesAndNewlines).lowercased() ?? ""
        guard origin.allows(response.url),response.status==200,!response.data.isEmpty,response.data.count<=2*1024*1024,
              ["audio/mpeg","audio/mp3","audio/mp4","audio/aac","audio/wav","audio/x-wav","audio/x-m4a"].contains(mime) else{throw HTTPSpeechError.invalid}
        return response.data
    }
}
public enum HTTPSpeechError:Error{case invalid}
