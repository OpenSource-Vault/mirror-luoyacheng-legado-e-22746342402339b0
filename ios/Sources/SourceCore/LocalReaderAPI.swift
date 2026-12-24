// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SigmaCore

public enum ReaderRoute:String,CaseIterable,Sendable{
    case shelf,discover,feeds,profile,statistics,search
    public init?(url:URL){
        guard let parts=URLComponents(url:url,resolvingAgainstBaseURL:false),parts.scheme=="legado-reader",
              parts.user==nil,parts.password==nil,parts.port==nil,parts.query==nil,parts.fragment==nil,
              parts.path.isEmpty || parts.path=="/",let host=parts.host else{return nil}
        self.init(rawValue:host)
    }
    public var url:URL{URL(string:"legado-reader://"+rawValue)!}
}
public struct LocalReaderSnapshot:Sendable{
    public let sources:Int
    public let feeds:Int
    public let books:Int
    public let sharedSources:[SourceDocument]
    public let sharedBooks:[LibraryRecord]
    public let sharedChapters:[String:[ChapterRecord]]
    public let sharedContent:[String:[Int:String]]
    public init(sources:Int,feeds:Int,books:Int,sharedSources:[SourceDocument]=[],sharedBooks:[LibraryRecord]=[],sharedChapters:[String:[ChapterRecord]]=[:],sharedContent:[String:[Int:String]]=[:]){self.sharedContent=sharedContent;self.sources=sources;self.feeds=feeds;self.books=books;self.sharedSources=Array(sharedSources.prefix(50));self.sharedBooks=sharedBooks.prefix(20).map{book in var fields=book.fields;fields.removeValue(forKey:"readerChapterEdits");return LibraryRecord(fields:fields)};self.sharedChapters=sharedChapters}
    var object:[String:Int]{["sources":sources,"feeds":feeds,"books":books]}
}
/// Read-only HTTP/JSON-RPC. Source data is exposed only for individual
/// source definitions explicitly selected by the user for this session.
public enum LocalReaderAPI{
    public static let maxRequest=16*1024
    public static func reply(to data:Data,token:String,snapshot:LocalReaderSnapshot)->Data?{
        func response(_ status:String,_ object:Any?=nil)->Data{
            let body=object.flatMap{try? JSONSerialization.data(withJSONObject:$0,options:[.sortedKeys])} ?? Data()
            let header="HTTP/1.1 "+status+"\r\nContent-Type: application/json\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nConnection: close\r\nContent-Length: \(body.count)\r\n\r\n"
            return Data(header.utf8)+body
        }
        guard data.count<=maxRequest else{return response("413 Payload Too Large")}
        guard let split=data.range(of:Data("\r\n\r\n".utf8)) else{return nil}
        guard let head=String(data:data[..<split.lowerBound],encoding:.utf8) else{return response("400 Bad Request")}
        let lines=head.components(separatedBy:"\r\n")
        let first=lines.first?.split(separator:" ") ?? []
        guard first.count==3,first[2]=="HTTP/1.1" || first[2]=="HTTP/1.0" else{return response("400 Bad Request")}
        var headers:[String:String]=[:]
        for line in lines.dropFirst(){
            guard let colon=line.firstIndex(of:":") else{return response("400 Bad Request")}
            let name=line[..<colon].lowercased(),value=line[line.index(after:colon)...].trimmingCharacters(in:.whitespaces)
            guard headers.updateValue(value,forKey:name)==nil else{return response("400 Bad Request")}
        }
        guard headers["transfer-encoding"]==nil,headers["origin"]==nil,
              headers["host"]=="127.0.0.1:18765" || headers["host"]=="127.0.0.1" else{return response("403 Forbidden")}
        guard let auth=headers["authorization"],!token.isEmpty else{return response("401 Unauthorized")}
        let a=Array(auth.utf8),b=Array(("Bearer "+token).utf8)
        guard a.count==b.count,a.indices.reduce(UInt8(0),{$0 | (a[$1] ^ b[$1])})==0 else{return response("401 Unauthorized")}
        let length:Int
        if let raw=headers["content-length"]{guard let count=Int(raw),count>=0,count<=maxRequest else{return response("400 Bad Request")};length=count}else{length=0}
        let body=Data(data[split.upperBound...])
        guard body.count>=length else{return nil}
        guard body.count==length else{return response("400 Bad Request")}
        if first[0]=="GET",length==0{
            if first[1]=="/health"{return response("200 OK",["status":"ok"])}
            if first[1]=="/v1/summary"{return response("200 OK",snapshot.object)}
            if let route=URLComponents(string:String(first[1])),route.scheme==nil,route.host==nil,route.fragment==nil{
                let parameters=route.queryItems ?? []
                func encoded<T:Encodable>(_ value:T)->Data{
                    guard let bytes=try? JSONEncoder().encode(value),bytes.count<=256*1024,
                          let json=try? JSONSerialization.jsonObject(with:bytes) else{return response("413 Payload Too Large")}
                    return response("200 OK",json)
                }
                func original<T:Encodable>(_ value:T)->Data{
                    guard let bytes=try? JSONEncoder().encode(value),bytes.count<=256*1024,let json=try? JSONSerialization.jsonObject(with:bytes,options:[.fragmentsAllowed]) else{return response("413 Payload Too Large")}
                    return response("200 OK",["isSuccess":true,"errorMsg":"","data":json])
                }
                func originalError(_ reason:String)->Data{response("200 OK",["isSuccess":false,"errorMsg":reason,"data":NSNull()])}
                switch route.path{
                case "/getBookSources","/getRssSources":
                    guard parameters.isEmpty else{return originalError("参数错误")}
                    let kind:SourceKind=route.path=="/getBookSources" ? .book:.rss
                    let values=snapshot.sharedSources.filter{$0.kind==kind}.map(\.fields)
                    return values.isEmpty ? originalError("源列表为空或未授权"):original(values)
                case "/getBookSource","/getRssSource":
                    let kind:SourceKind=route.path=="/getBookSource" ? .book:.rss
                    guard parameters.count==1,parameters.first?.name=="url",let url=parameters.first?.value,let source=snapshot.sharedSources.first(where:{$0.kind==kind && $0.url==url}) else{return originalError("未找到已授权源")}
                    return original(source.fields)
                case "/getBookshelf":
                    guard parameters.isEmpty else{return originalError("参数错误")}
                    return original(snapshot.sharedBooks.map(\.fields))
                case "/getChapterList":
                    guard parameters.count==1,parameters.first?.name=="url",let url=parameters.first?.value,snapshot.sharedBooks.contains(where:{$0.id==url}),let chapters=snapshot.sharedChapters[url] else{return originalError("未找到已授权书籍")}
                    return original(chapters.map(\.fields))
                case "/getBookContent":
                    guard parameters.count==2,let url=parameters.first(where:{$0.name=="url"})?.value,let raw=parameters.first(where:{$0.name=="index"})?.value,let index=Int(raw),index>=0,snapshot.sharedBooks.contains(where:{$0.id==url}),snapshot.sharedChapters[url]?.contains(where:{$0.index==index})==true,let text=snapshot.sharedContent[url]?[index] else{return originalError("正文未缓存或未授权")}
                    return original(text)
                case "/bookSources/query","/rssSources/query":
                    guard parameters.isEmpty else{return response("400 Bad Request")}
                    let kind:SourceKind=route.path=="/bookSources/query" ? .book:.rss
                    return encoded(snapshot.sharedSources.filter{$0.kind==kind}.map(\.fields))
                case "/bookSource/query","/rssSource/query":
                    let kind:SourceKind=route.path=="/bookSource/query" ? .book:.rss
                    guard parameters.count==1,parameters.first?.name=="url",let url=parameters.first?.value,
                          let source=snapshot.sharedSources.first(where:{$0.kind==kind && $0.url==url}) else{return response("404 Not Found")}
                    return encoded(source.fields)
                case "/books/query":
                    guard parameters.isEmpty else{return response("400 Bad Request")}
                    return encoded(snapshot.sharedBooks.map(\.fields))
                case "/book/chapter/query":
                    guard parameters.count==1,parameters.first?.name=="bookUrl",let id=parameters.first?.value,
                          snapshot.sharedBooks.contains(where:{$0.id==id}),let chapters=snapshot.sharedChapters[id] else{return response("404 Not Found")}
                    return encoded(chapters.map(\.fields))
                default:break
                }
            }
        }
        guard first[0]=="POST",first[1]=="/mcp",headers["content-type"]?.hasPrefix("application/json")==true,
              let json=try? JSONSerialization.jsonObject(with:body) as? [String:Any],
              json["jsonrpc"] as? String=="2.0",let method=json["method"] as? String else{return response("400 Bad Request")}
        if method=="notifications/initialized",json["id"]==nil{return response("202 Accepted")}
        guard let id=json["id"],id is String || id is NSNumber || id is NSNull else{return response("400 Bad Request")}
        func result(_ value:Any)->Data{response("200 OK",["jsonrpc":"2.0","id":id,"result":value])}
        func error(_ code:Int,_ message:String)->Data{response("200 OK",["jsonrpc":"2.0","id":id,"error":["code":code,"message":message]])}
        switch method{
        case "initialize":
            return result(["protocolVersion":"2025-03-26","capabilities":["tools":[:]],"serverInfo":["name":"reader-local","version":"1"]])
        case "ping":return result([String:String]())
        case "tools/list":
            var tools:[[String:Any]]=[["name":"reader_summary","description":"Read aggregate library counts only","inputSchema":["type":"object","properties":[:],"additionalProperties":false]]]
            if snapshot.sharedSources.contains(where:{$0.kind == .book}){
                tools.append(["name":"list_sources","description":"List only source definitions explicitly shared for this session","inputSchema":["type":"object","properties":["keyword":["type":"string"]],"additionalProperties":false]])
                tools.append(["name":"get_source","description":"Read an explicitly shared book source by URL","inputSchema":["type":"object","properties":["url":["type":"string"]],"required":["url"],"additionalProperties":false]])
            }
            return result(["tools":tools])
        case "tools/call":
            guard let params=json["params"] as? [String:Any],let name=params["name"] as? String else{return error(-32602,"Invalid params")}
            let args=params["arguments"] as? [String:Any] ?? [:]
            func textResult(_ value:String)->Data{result(["content":[["type":"text","text":value]]])}
            if !snapshot.sharedSources.isEmpty,name=="list_sources"{
                guard args.keys.allSatisfy({$0=="keyword"}),args["keyword"]==nil || args["keyword"] is String else{return error(-32602,"Invalid params")}
                let keyword=args["keyword"] as? String ?? "";guard keyword.utf8.count<=256 else{return error(-32602,"Invalid params")}
                let rows=snapshot.sharedSources.filter{$0.kind == .book}.filter{keyword.isEmpty || $0.name.localizedCaseInsensitiveContains(keyword) || $0.url.localizedCaseInsensitiveContains(keyword)}.map{["name":String($0.name.prefix(256)),"url":String($0.url.prefix(8192))]}
                guard let data=try? JSONSerialization.data(withJSONObject:rows),data.count<=256*1024 else{return error(-32602,"Output limit")}
                return textResult(String(decoding:data,as:UTF8.self))
            }
            if !snapshot.sharedSources.isEmpty,name=="get_source"{
                guard args.count==1,let url=args["url"] as? String,url.utf8.count<=8192,let source=snapshot.sharedSources.first(where:{$0.kind == .book && $0.url==url}),let json=try? source.editableJSON(),json.utf8.count<=200000 else{return error(-32602,"Not shared or output limit")}
                return textResult(json)
            }
            guard name=="reader_summary",args.isEmpty else{return error(-32602,"Invalid params")}
            let summary="Sources: \(snapshot.sources); RSS: \(snapshot.feeds); Books: \(snapshot.books)"
            return result(["content":[["type":"text","text":summary]]])
        default:return error(-32601,"Method not found")
        }
    }
}
