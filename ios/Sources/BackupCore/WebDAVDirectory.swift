// SPDX-License-Identifier: GPL-3.0-only
import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import NetworkCore

public struct WebDAVDirectory:Sendable{
    public let url:URL
    private let authorization:String?
    public init(address:String,username:String="",password:String="")throws{
        guard address.utf8.count<=8192,let url=URL(string:address),HTTPSOrigin(url) != nil,
              URLComponents(url:url,resolvingAgainstBaseURL:false)?.percentEncodedPath.hasSuffix("/")==true,url.query==nil,url.fragment==nil,
              !username.contains(":"),username.utf8.count<=1024,password.utf8.count<=4096,
              !username.contains("\r"),!username.contains("\n"),!password.contains("\r"),!password.contains("\n"),
              !username.isEmpty || password.isEmpty else{throw WebDAVError.invalid}
        self.url=url;authorization=username.isEmpty ? nil:"Basic "+Data((username+":"+password).utf8).base64EncodedString()
    }
    public func request() -> URLRequest{
        var request=URLRequest(url:url);request.httpMethod="PROPFIND"
        request.setValue(authorization,forHTTPHeaderField:"Authorization")
        request.setValue("1",forHTTPHeaderField:"Depth")
        request.setValue("application/xml; charset=utf-8",forHTTPHeaderField:"Content-Type")
        request.httpBody=Data(#"<?xml version="1.0" encoding="utf-8"?><d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:getlastmodified/><d:getcontentlength/></d:prop></d:propfind>"#.utf8)
        return request
    }
    public func parse(_ data:Data)throws->[WebDAVBackupEntry]{
        guard data.count<=1024*1024,let text=String(data:data,encoding:.utf8),
              !text.uppercased().contains("<!DOCTYPE"),!text.uppercased().contains("<!ENTITY"),
              let origin=HTTPSOrigin(url) else{throw WebDAVError.invalid}
        let parser=XMLParser(data:data),delegate=DAVListParser()
        parser.shouldProcessNamespaces=true;parser.shouldResolveExternalEntities=false;parser.delegate=delegate
        guard parser.parse(),delegate.valid,delegate.recognized else{throw WebDAVError.invalid}
        var entries:[WebDAVBackupEntry]=[],seen=Set<URL>()
        for row in delegate.rows where row.ok && !row.directory{
            guard let target=URL(string:row.href,relativeTo:url)?.absoluteURL,origin.allows(target),
                  target.query==nil,target.fragment==nil,target.pathExtension.lowercased()=="readerbackup",
                  target.deletingLastPathComponent().standardized.path==url.standardized.path.trimmingTrailingSlash,
                  !target.lastPathComponent.contains("/"),!target.lastPathComponent.contains("\\"),
                  target.lastPathComponent.utf8.count<=256,seen.insert(target).inserted else{continue}
            entries.append(WebDAVBackupEntry(url:target,name:target.lastPathComponent,modified:row.modified,size:Int64(row.length)))
        }
        return entries.sorted{$0.name.localizedStandardCompare($1.name) == .orderedDescending}
    }
}
private extension String{
    var trimmingTrailingSlash:String{self=="/" ? self:String(self.dropLast(self.hasSuffix("/") ? 1:0))}
}
public struct WebDAVBackupEntry:Identifiable,Equatable,Sendable{
    public let url:URL
    public let name:String
    public let modified:String
    public let size:Int64?
    public var id:URL{url}
}
private final class DAVListParser:NSObject,XMLParserDelegate{
    struct Row{var href="",modified="",length="";var directory=false,ok=false}
    var rows:[Row]=[],valid=true,recognized=false
    private var stack:[String]=[],row:Row?,text="",count=0
    func parser(_ parser:XMLParser,didStartElement elementName:String,namespaceURI:String?,qualifiedName:String?,attributes:[String:String]){
        count+=1
        guard count<=20000,stack.count<32 else{valid=false;parser.abortParsing();return}
        stack.append(elementName.lowercased());text=""
        if stack.count==1{recognized=elementName=="multistatus" && namespaceURI=="DAV:"}
        if stack==["multistatus","response"]{row=Row()}
        if elementName=="collection",row != nil{row?.directory=true}
    }
    func parser(_ parser:XMLParser,foundCharacters string:String){
        text+=string
        if text.utf8.count>16384{valid=false;parser.abortParsing()}
    }
    func parser(_ parser:XMLParser,didEndElement elementName:String,namespaceURI:String?,qualifiedName:String?){
        let value=text.trimmingCharacters(in:.whitespacesAndNewlines)
        if namespaceURI=="DAV:",row != nil{
            switch elementName{
            case "href":if stack==["multistatus","response","href"]{row?.href=value}
            case "status":if value.split(separator:" ").dropFirst().first=="200"{row?.ok=true}
            case "getlastmodified":row?.modified=String(value.prefix(128))
            case "getcontentlength":row?.length=String(value.prefix(32))
            case "response":
                if let row{rows.append(row)}
                row=nil
                if rows.count>1000{valid=false;parser.abortParsing()}
            default:break
            }
        }
        if !stack.isEmpty{stack.removeLast()};text=""
    }
}
