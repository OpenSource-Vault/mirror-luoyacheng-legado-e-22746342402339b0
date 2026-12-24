// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import NetworkCore

/// Explicit GET or POST speech endpoint. Structured POST avoids injecting
/// text into raw JSON/form syntax; no cookies or cross-origin redirect.
public enum HTTPSpeechMethod:String,CaseIterable,Codable,Sendable{case get,form,json}
public struct HTTPSpeechPlan:Sendable{
    public let origin:HTTPSOrigin
    private let template:String
    private let method:HTTPSpeechMethod
    private let textField:String
    private let speed:Int?
    public init(template:String,method:HTTPSpeechMethod = .get,textField:String="text",speed:Int?=nil)throws{
        let raw=template.trimmingCharacters(in:.whitespacesAndNewlines)
        guard speed.map({(1...100).contains($0)}) ?? true,!textField.isEmpty,textField.utf8.count<=64,
              textField.utf8.allSatisfy({(48...57).contains($0)||(65...90).contains($0)||(97...122).contains($0)||[45,95].contains($0)}),textField != "speakSpeed" else{throw HTTPSpeechError.invalid}
        self.method=method;self.textField=textField;self.speed=speed
        if method != .get{
            guard raw.utf8.count<=2048,!raw.contains("{"),!raw.contains("}"),!raw.contains("\0"),!raw.contains("\r"),!raw.contains("\n"),let url=URL(string:raw),let origin=HTTPSOrigin(url),url.fragment==nil else{throw HTTPSpeechError.invalid}
            self.origin=origin;self.template=raw;return
        }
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
        if method != .get{
            guard let url=URL(string:template),origin.allows(url) else{throw HTTPSpeechError.invalid}
            var values=[textField:text];if let speed{values["speakSpeed"]=String(speed)}
            let body:Data,type:String
            if method == .json{body=try JSONEncoder().encode(values);type="application/json; charset=utf-8"}
            else{
                let allowed=CharacterSet(charactersIn:"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
                body=Data(try values.sorted(by:{$0.key<$1.key}).map{key,value in
                    guard let encoded=value.addingPercentEncoding(withAllowedCharacters:allowed) else{throw HTTPSpeechError.invalid}
                    return key+"="+encoded.replacingOccurrences(of:"%20",with:"+")
                }.joined(separator:"&").utf8);type="application/x-www-form-urlencoded"
            }
            return SourceRequest(url:url,method:.post,headers:["Content-Type":type],body:body)
        }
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

// Presets store no separate passwords or authentication headers.
public struct HTTPSpeechPreset:Codable,Equatable,Sendable,Identifiable{
    public let id:UUID
    public var name:String
    public var endpoint:String
    public var method:HTTPSpeechMethod
    public var textField:String
    public var speed:Int?
    public init(id:UUID=UUID(),name:String,endpoint:String,method:HTTPSpeechMethod,textField:String="text",speed:Int?=nil){
        self.id=id;self.name=name;self.endpoint=endpoint;self.method=method;self.textField=textField;self.speed=speed
    }
    public var valid:Bool{
        !name.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty && name.utf8.count<=128 && !name.contains("\0") &&
        (try? HTTPSpeechPlan(template:endpoint,method:method,textField:textField,speed:speed)) != nil
    }
}
public enum HTTPSpeechPresets{
    public static func decode(_ data:Data)throws->[HTTPSpeechPreset]{
        if data.isEmpty{return []}
        guard data.count<=128*1024 else{throw HTTPSpeechError.invalid}
        let values=try JSONDecoder().decode([HTTPSpeechPreset].self,from:data)
        try validate(values);return values
    }
    public static func encode(_ values:[HTTPSpeechPreset])throws->Data{
        try validate(values)
        let data=try JSONEncoder().encode(values)
        guard data.count<=128*1024 else{throw HTTPSpeechError.invalid}
        return data
    }
    public static func export(_ data:Data,ids:Set<UUID>)throws->Data{
        let selected=try decode(data).filter{ids.contains($0.id)}
        guard !ids.isEmpty,selected.count==ids.count else{throw HTTPSpeechError.invalid}
        return try encode(selected)
    }
    private static func validate(_ values:[HTTPSpeechPreset])throws{
        guard values.count<=32,values.allSatisfy(\.valid),Set(values.map(\.id)).count==values.count else{throw HTTPSpeechError.invalid}
    }
}
