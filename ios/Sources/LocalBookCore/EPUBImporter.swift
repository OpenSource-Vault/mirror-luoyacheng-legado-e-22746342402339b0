// SPDX-License-Identifier: GPL-3.0-only
import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif
import CoreGraphics
import ImageIO
import CryptoKit
import ZIPFoundation
import Kanna
import SigmaCore
import StorageCore
import ContentCore

public enum EPUBError:Error,LocalizedError {
    case invalid,limit,unsupported,path
    public var errorDescription:String? {
        switch self{case .invalid:return "EPUB 结构或校验无效";case .limit:return "EPUB 超过资源限制";case .unsupported:return "暂不支持此 EPUB 格式、加密或内容";case .path:return "EPUB 包内路径无效"}
    }
}
public struct EPUBImport:Sendable{
    public let book:LibraryRecord
    public let chapters:[ChapterRecord]
    public let bodies:[String:String]
    public let assets:[String:Data]
    public let skippedImages:Int
    public let original:Data
}
private final class XMLNode {
    let name:String
    let attrs:[String:String]
    var own=""
    var children:[XMLNode]=[]
    init(_ name:String,_ attrs:[String:String]){self.name=name;self.attrs=attrs}
    func all(_ name:String)->[XMLNode]{
        (self.name==name ? [self]:[])+children.flatMap{$0.all(name)}
    }
    var text:String{(own+children.map(\.text).joined()).trimmingCharacters(in:.whitespacesAndNewlines)}
}
private final class XMLTree:NSObject,XMLParserDelegate{
    var root:XMLNode?
    var stack:[XMLNode]=[]
    var count=0
    var invalid=false
    func parser(_ parser:XMLParser,didStartElement elementName:String,namespaceURI:String?,qualifiedName:String?,attributes attributeDict:[String:String]){
        count+=1
        guard stack.count<64,count<=20000 else{invalid=true;parser.abortParsing();return}
        let node=XMLNode(elementName.split(separator:":").last.map(String.init) ?? elementName,attributeDict)
        if let parent=stack.last{parent.children.append(node)}else{root=node}
        stack.append(node)
    }
    func parser(_ parser:XMLParser,foundCharacters string:String){stack.last?.own+=string}
    func parser(_ parser:XMLParser,didEndElement elementName:String,namespaceURI:String?,qualifiedName:String?){if !stack.isEmpty{stack.removeLast()}}
    static func parse(_ bytes:Data)throws->XMLNode{
        guard bytes.count<=2*1024*1024,let text=String(data:bytes,encoding:.utf8),!text.contains("\0"),
              !text.uppercased().contains("<!DOCTYPE"),!text.uppercased().contains("<!ENTITY") else{throw EPUBError.unsupported}
        let parser=XMLParser(data:bytes),delegate=XMLTree()
        parser.shouldResolveExternalEntities=false
        parser.shouldProcessNamespaces=false
        parser.delegate=delegate
        guard parser.parse(),!delegate.invalid,let root=delegate.root else{throw EPUBError.invalid}
        return root
    }
}
private final class EPUBArchive{
    private let archive:Archive
    private var entries:[String:Entry]=[:]
    init(_ data:Data)throws{
        guard !data.isEmpty,data.count<=32*1024*1024 else{throw EPUBError.limit}
        archive=try Archive(data:data,accessMode:.read)
        var count=0,total:UInt64=0
        for entry in archive {
            try Task.checkCancellation()
            count+=1;guard count<=8192 else{throw EPUBError.limit}
            if entry.type == .directory{
                let path=entry.path.hasSuffix("/") ? String(entry.path.dropLast()):entry.path
                guard Self.valid(path) else{throw EPUBError.path}
                continue
            }
            guard entry.type == .file,Self.valid(entry.path),entries[entry.path]==nil else{throw EPUBError.path}
            guard entry.uncompressedSize<=16*1024*1024,entry.uncompressedSize<=64*1024*1024-total else{throw EPUBError.limit}
            total+=entry.uncompressedSize;entries[entry.path]=entry
        }
        guard entries["META-INF/encryption.xml"]==nil else{throw EPUBError.unsupported}
    }
    static func valid(_ path:String)->Bool{
        !path.isEmpty && path.utf8.count<=2048 && !path.hasPrefix("/") && !path.contains("\\") && !path.contains(":") && !path.contains("\0") &&
        path.split(separator:"/",omittingEmptySubsequences:false).allSatisfy{!$0.isEmpty && $0 != "." && $0 != ".."}
    }
    static func resolve(_ raw:String,relativeTo base:String)throws->String{
        let href=String(raw.split(separator:"#",maxSplits:1,omittingEmptySubsequences:false).first ?? "")
        guard !href.isEmpty,let decoded=href.removingPercentEncoding,!decoded.hasPrefix("/"),!decoded.contains(":"),!decoded.contains("\\"),!decoded.contains("?"),!decoded.contains("\0") else{throw EPUBError.path}
        var pieces=base.split(separator:"/").dropLast().map(String.init)
        for part in decoded.split(separator:"/",omittingEmptySubsequences:false){
            if part=="."{continue}
            if part==".."{guard !pieces.isEmpty else{throw EPUBError.path};pieces.removeLast()}
            else{guard !part.isEmpty else{throw EPUBError.path};pieces.append(String(part))}
        }
        let result=pieces.joined(separator:"/")
        guard valid(result) else{throw EPUBError.path}
        return result
    }
    func read(_ path:String,limit:Int)throws->Data{
        guard let entry=entries[path],entry.uncompressedSize<=UInt64(limit) else{throw EPUBError.limit}
        var result=Data()
        let crc=try archive.extract(entry){chunk in
            try Task.checkCancellation()
            guard chunk.count<=limit-result.count else{throw EPUBError.limit}
            result.append(chunk)
        }
        guard crc==entry.checksum,result.count==Int(entry.uncompressedSize) else{throw EPUBError.invalid}
        return result
    }
}
public enum EPUBImporter{
    public static func read(_ url:URL)throws->Data{
        let scoped=url.startAccessingSecurityScopedResource()
        defer{if scoped{url.stopAccessingSecurityScopedResource()}}
        let handle=try FileHandle(forReadingFrom:url);defer{try? handle.close()}
        var result=Data()
        while let chunk=try handle.read(upToCount:65536),!chunk.isEmpty{
            try Task.checkCancellation()
            guard chunk.count<=32*1024*1024-result.count else{throw EPUBError.limit}
            result.append(chunk)
        }
        return result
    }
    private struct Item{let path:String;let type:String;let properties:String}
    private static func thumbnail(_ data:Data)throws->Data{
        guard let src=CGImageSourceCreateWithData(data as CFData,nil),
              let props=CGImageSourceCopyPropertiesAtIndex(src,0,nil) as? [CFString:Any],
              let w=props[kCGImagePropertyPixelWidth] as? Int,let h=props[kCGImagePropertyPixelHeight] as? Int,
              w>0,h>0,w<=8192,h<=8192,w*h<=24_000_000,
              let image=CGImageSourceCreateThumbnailAtIndex(src,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:1400] as CFDictionary)
        else{throw EPUBError.unsupported}
        let output=NSMutableData()
        guard let dest=CGImageDestinationCreateWithData(output as CFMutableData,"public.jpeg" as CFString,1,nil) else{throw EPUBError.unsupported}
        CGImageDestinationAddImage(dest,image,[kCGImageDestinationLossyCompressionQuality:0.82] as CFDictionary)
        guard CGImageDestinationFinalize(dest),output.length<=1024*1024 else{throw EPUBError.limit}
        return output as Data
    }
    public static func prepare(data:Data,fallbackTitle:String)throws->EPUBImport{
        let zip=try EPUBArchive(data)
        guard try zip.read("mimetype",limit:64)==Data("application/epub+zip".utf8) else{throw EPUBError.invalid}
        let container=try XMLTree.parse(zip.read("META-INF/container.xml",limit:256*1024))
        guard let package=container.all("rootfile").first?.attrs["full-path"],EPUBArchive.valid(package) else{throw EPUBError.invalid}
        let opf=try XMLTree.parse(zip.read(package,limit:2*1024*1024))
        guard opf.name=="package",let version=opf.attrs["version"],version.hasPrefix("2.") || version.hasPrefix("3."),
              let metadata=opf.all("metadata").first,let manifest=opf.all("manifest").first,let spine=opf.all("spine").first else{throw EPUBError.unsupported}
        if metadata.all("meta").contains(where:{$0.attrs["property"]=="rendition:layout" && $0.text=="pre-paginated"}) || spine.children.contains(where:{($0.attrs["properties"] ?? "").contains("rendition:layout-pre-paginated")}) {throw EPUBError.unsupported}
        var items:[String:Item]=[:],seenIDs=Set<String>()
        for item in manifest.children where item.name=="item"{
            guard let id=item.attrs["id"],let href=item.attrs["href"],let type=item.attrs["media-type"],seenIDs.insert(id).inserted else{throw EPUBError.invalid}
            // Remote assets are never retrieved. Non-local manifest items are ignored.
            if let path=try? EPUBArchive.resolve(href,relativeTo:package){items[id]=Item(path:path,type:type,properties:item.attrs["properties"] ?? "")}
        }
        let ordered=try spine.children.filter{$0.name=="itemref" && $0.attrs["linear"] != "no"}.map{node -> Item in
            guard let id=node.attrs["idref"],let item=items[id],["application/xhtml+xml","text/html"].contains(item.type) else{throw EPUBError.unsupported}
            return item
        }
        guard !ordered.isEmpty,ordered.count<=2048 else{throw EPUBError.limit}
        var labels:[String:String]=[:],anchors:[String:[String:String]]=[:]
        func addLabel(_ href:String,base:String,title:String){
            guard let path=try? EPUBArchive.resolve(href,relativeTo:base),!title.isEmpty else{return}
            let label=String(title.prefix(200))
            if labels[path]==nil{labels[path]=label}
            if let fragment=href.split(separator:"#",maxSplits:1,omittingEmptySubsequences:false).dropFirst().first,
               let key=String(fragment).removingPercentEncoding,!key.isEmpty,key.utf8.count<=256,anchors[path,default:[:]].count<256,anchors[path]?[key]==nil{
                anchors[path,default:[:]][key]=label
            }
        }
        if let nav=items.values.first(where:{$0.properties.split(separator:" ").contains("nav")}),
           let bytes=try? zip.read(nav.path,limit:512*1024),let raw=String(data:bytes,encoding:.utf8),
           !raw.uppercased().contains("<!ENTITY"),!raw.uppercased().contains(" SYSTEM "),!raw.uppercased().contains(" PUBLIC "),
           let doc=try? Kanna.HTML(html:raw,encoding:.utf8,option:.htmlParseUseLibxml([.RECOVER,.NONET,.NOERROR,.NOWARNING])){
            // A page list and a landmarks list often point inside the same spine
            // item as the TOC. Their page numbers must not become chapter names.
            let navigation=Array(doc.css("nav"))
            let toc=navigation.filter{node in
                let type=node["epub:type"] ?? node["type"] ?? ""
                return type.split(separator:" ").contains("toc") || node["role"]=="doc-toc"
            }
            for section in toc.isEmpty ? navigation:toc{
                let type=section["epub:type"] ?? section["type"] ?? ""
                if ["landmarks","page-list"].contains(type) || ["doc-pagelist","doc-landmarks"].contains(section["role"] ?? ""){continue}
                for a in section.css("a"){
                    if let href=a["href"],let title=a.text?.trimmingCharacters(in:.whitespacesAndNewlines){
                        addLabel(href,base:nav.path,title:title)
                    }
                }
            }
        }
        if let id=spine.attrs["toc"],let ncx=items[id],let root=try? XMLTree.parse(zip.read(ncx.path,limit:2*1024*1024)){
            for point in root.all("navPoint"){
                if let href=point.children.first(where:{$0.name=="content"})?.attrs["src"],
                   let label=point.children.first(where:{$0.name=="navLabel"})?.text{addLabel(href,base:ncx.path,title:label)}
            }
        }
        let hash=SHA256.hash(data:data).map{String(format:"%02x",$0)}.joined(),id="reader-local://epub/"+hash
        let title=metadata.all("title").first?.text ?? fallbackTitle
        let author=metadata.all("creator").first?.text ?? ""
        var assets:[String:Data]=[:],assetIDs:[String:String]=[:],skipped=0,assetBytes=0
        let imagePaths=Set(items.values.filter{["image/jpeg","image/png","image/gif","image/webp"].contains($0.type)}.map(\.path))
        func asset(_ path:String)->String?{
            if let value=assetIDs[path]{return value}
            guard imagePaths.contains(path),assets.count<128 else{skipped+=1;return nil}
            do{
                let image=try thumbnail(zip.read(path,limit:8*1024*1024))
                guard image.count<=16*1024*1024-assetBytes else{throw EPUBError.limit}
                let key=SHA256.hash(data:Data(path.utf8)).map{String(format:"%02x",$0)}.joined()
                assets[key]=image;assetIDs[path]=key;assetBytes+=image.count;return key
            }catch{skipped+=1;return nil}
        }
        let coverItem=items.values.first(where:{$0.properties.split(separator:" ").contains("cover-image")}) ??
            metadata.all("meta").first(where:{$0.attrs["name"]=="cover"}).flatMap{$0.attrs["content"]}.flatMap{items[$0]}
        let cover=coverItem.flatMap{asset($0.path)}
        var chapters:[ChapterRecord]=[],bodies:[String:String]=[:],total=0
        for item in ordered{
            try Task.checkCancellation()
            let raw=try zip.read(item.path,limit:512*1024)
            guard let html=String(data:raw,encoding:.utf8),!html.contains("\0"),!html.uppercased().contains("<!ENTITY") else{throw EPUBError.unsupported}
            let doc=try Kanna.HTML(html:html,encoding:.utf8,option:.htmlParseUseLibxml([.RECOVER,.NONET,.NOERROR,.NOWARNING]))
            let heading=doc.css("h1,h2,h3,title").first?.text
            let label=String((labels[item.path] ?? heading ?? "第 \(chapters.count+1) 章").prefix(200))
            // Descend through sole structural wrappers only. Never discard
            // sibling text, images or a wrapper that is itself a TOC target.
            var fragments:[(String,String)]=[(label,html)]
            if let names=anchors[item.path],names.count>=2{
                var nodes=Array(doc.xpath("//body/node()"))
                for _ in 0..<12 {
                    let content = nodes.filter { node in
                        if node.tagName == nil || node.tagName == "text" {
                            return !(node.text ?? "").trimmingCharacters(in:.whitespacesAndNewlines).isEmpty
                        }
                        return true
                    }
                    guard content.count == 1, let wrapper = content.first,
                          ["div","section","article","main"].contains(wrapper.tagName?.lowercased() ?? ""),
                          names[wrapper["id"] ?? wrapper["name"] ?? ""] == nil else { break }
                    nodes = Array(wrapper.xpath("./node()"))
                }
                let markers=nodes.enumerated().compactMap{index,node -> (Int,String,String)? in
                    if let id=node["id"] ?? node["name"],let name=names[id]{return (index,name,id)}
                    // A heading is commonly the first child of a chapter section.
                    // Keep the wrapper and all illustrations with that heading.
                    guard ["section","article","div"].contains(node.tagName?.lowercased() ?? ""),
                          let first=node.xpath("./*[1]").first,
                          let id=first["id"] ?? first["name"],let name=names[id] else{return nil}
                    return (index,name,id)
                }
                if markers.count>=2,markers.count==names.count,Set(markers.map { $0.2 }).count==markers.count,nodes.count<=10000,nodes.allSatisfy({$0.toHTML != nil}){
                    var parts:[(String,String)]=[]
                    for i in markers.indices{
                        let start=i==0 ? 0:markers[i].0
                        let end=i+1<markers.count ? markers[i+1].0:nodes.count
                        let fragment="<html><body>"+nodes[start..<end].compactMap(\.toHTML).joined()+"</body></html>"
                        parts.append((markers[i].1,fragment))
                    }
                    if parts.allSatisfy({$0.1.utf8.count<=512*1024}){fragments=parts}
                }
            }
            for (label,fragment) in fragments{
            let fragmentDoc=try Kanna.HTML(html:fragment,encoding:.utf8,option:.htmlParseUseLibxml([.RECOVER,.NONET,.NOERROR,.NOWARNING]))
            var images:[String]=[]
            for image in fragmentDoc.css("img"){
                if let src=image["src"],let path=try? EPUBArchive.resolve(src,relativeTo:item.path){
                    if let key=asset(path),!images.contains(key){images.append(key)}
                }else{skipped+=1}
            }
            let structured = fragmentDoc.xpath("//table | //li | //ruby | //aside | //figure | //blockquote | //*[@role='doc-noteref'] | //a[@href and contains(@href,'#')]").first != nil
            var text=try structured ? EPUBReflow.text(fragmentDoc):PlainChapterText.fromHTML(fragment)
            if text.isEmpty {
                guard !images.isEmpty else{continue}
                text="（本章为插图，请打开章节图片。）"
            }
            let sections=try TXTImporter.sections(text,mode:.fixed,chunkBytes:128*1024)
            for (offset,section) in sections.enumerated(){
                let url=id+"/chapter/"+String(chapters.count)
                total+=section.text.utf8.count
                guard chapters.count<4096,total<=32*1024*1024 else{throw EPUBError.limit}
                let fields:[String:JSONValue]=["bookUrl":.string(id),"url":.string(url),"index":.integer(Int64(chapters.count)),
                    "title":.string(offset==0 ? label:"\(label)（续 \(offset)）"),"readerImageAssets":.array(images.map{.string($0)})]
                chapters.append(ChapterRecord(fields:fields));bodies[url]=section.text
            }
            }
        }
        guard !chapters.isEmpty else{throw EPUBError.invalid}
        var fields:[String:JSONValue]=["bookUrl":.string(id),"origin":.string("reader-local-epub"),"originName":.string("本地 EPUB"),"readerLocalFormat":.string("epub"),
            "name":.string(String((title.isEmpty ? fallbackTitle:title).prefix(256))),"author":.string(String(author.prefix(256))),"totalChapterNum":.integer(Int64(chapters.count))]
        if let cover{fields["readerCoverAsset"] = .string(cover)}
        return EPUBImport(book:LibraryRecord(fields:fields),chapters:chapters,bodies:bodies,assets:assets,skippedImages:skipped,original:data)
    }
    public static func save(_ value:EPUBImport,repository:SourceRepository)async throws{
        try Task.checkCancellation()
        try await repository.addLocalBook(value.book,chapters:value.chapters,bodies:value.bodies,assets:value.assets,originalEPUB:value.original)
    }
}

// Original-layout preview is an alternative to the text reader. All resources
// are validated members of the original archive, never files or remote URLs.
public struct EPUBPreviewResource:Sendable{
    public let data:Data
    public let mime:String
}
public struct EPUBOriginalPreview:Sendable{
    public let pages:[String]
    private let resources:[String:EPUBPreviewResource]
    public static let scheme="reader-epub"
    public init(data:Data)throws{
        let zip=try EPUBArchive(data)
        guard try zip.read("mimetype",limit:64)==Data("application/epub+zip".utf8) else{throw EPUBError.invalid}
        let root=try XMLTree.parse(zip.read("META-INF/container.xml",limit:256*1024))
        guard let package=root.all("rootfile").first?.attrs["full-path"],EPUBArchive.valid(package) else{throw EPUBError.invalid}
        let opf=try XMLTree.parse(zip.read(package,limit:2*1024*1024))
        guard let manifest=opf.all("manifest").first,let spine=opf.all("spine").first else{throw EPUBError.invalid}
        let allowed:Set<String>=["application/xhtml+xml","text/html","text/css","image/jpeg","image/png","image/gif","image/webp","font/ttf","font/otf","font/woff","font/woff2","application/vnd.ms-opentype","application/font-woff"]
        var byID:[String:String]=[:],items:[String:EPUBPreviewResource]=[:],total=0,seen=Set<String>()
        for node in manifest.children where node.name=="item"{
            try Task.checkCancellation()
            guard let id=node.attrs["id"],seen.insert(id).inserted,let href=node.attrs["href"],let mime=node.attrs["media-type"] else{throw EPUBError.invalid}
            guard allowed.contains(mime),let path=try? EPUBArchive.resolve(href,relativeTo:package) else{continue}
            byID[id]=path
            if items[path] != nil{continue}
            guard items.count<2048 else{throw EPUBError.limit}
            let raw=try zip.read(path,limit:mime=="application/xhtml+xml" || mime=="text/html" || mime=="text/css" ? 1024*1024:8*1024*1024)
            guard raw.count<=32*1024*1024-total else{throw EPUBError.limit};total+=raw.count
            if mime=="application/xhtml+xml" || mime=="text/html"{
                guard let html=String(data:raw,encoding:.utf8),!html.contains("\0"),!html.uppercased().contains("<!ENTITY") else{throw EPUBError.unsupported}
                // The policy precedes all book markup. Constrain overflow to
                // each table or code block instead of scrolling the whole page.
                let safe="""
                <meta http-equiv="Content-Security-Policy" content="\(Self.policy)">
                <meta name="viewport" content="width=device-width, initial-scale=1">
                <style>
                body { line-height:1.65; overflow-wrap:anywhere; margin:1em }
                img,svg { max-width:100% !important; height:auto !important }
                table,pre { display:block; max-width:100% !important; overflow-x:auto }
                table { border-collapse:collapse; overflow-wrap:normal }
                th,td { padding:.35em .6em; border:1px solid #8887; min-width:3em }
                blockquote { margin-inline:1em; padding-inline-start:.8em; border-inline-start:3px solid #8887 }
                rt { font-size:.55em }
                :target { scroll-margin-top:1em; outline:2px solid #2979c9; outline-offset:.15em }
                </style>
                """+html
                items[path]=EPUBPreviewResource(data:Data(safe.utf8),mime:"text/html")
            }else{items[path]=EPUBPreviewResource(data:raw,mime:mime)}
        }
        let ordered=spine.children.filter{$0.name=="itemref" && $0.attrs["linear"] != "no"}.compactMap{$0.attrs["idref"].flatMap{byID[$0]}}
        guard !ordered.isEmpty,ordered.count<=2048,ordered.allSatisfy({items[$0]?.mime=="text/html"}) else{throw EPUBError.unsupported}
        pages=ordered;resources=items
    }
    public static let policy="default-src 'none'; img-src reader-epub: data:; style-src reader-epub: 'unsafe-inline'; font-src reader-epub: data:; script-src 'none'; connect-src 'none'; frame-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none'; media-src 'none'"
    public func url(for index:Int)->URL?{
        guard pages.indices.contains(index) else{return nil}
        var parts=URLComponents();parts.scheme=Self.scheme;parts.host="book";parts.path="/"+pages[index]
        return parts.url
    }
    /// Only declared reading-order documents are navigable. A resource
    /// such as a stylesheet, image or the package manifest is never a page.
    public func pageIndex(for url:URL)->Int?{
        guard let key=resourceKey(url),resources[key]?.mime=="text/html" else{return nil}
        return pages.firstIndex(of:key)
    }
    public func resource(_ url:URL)->EPUBPreviewResource?{
        guard let key=resourceKey(url) else{return nil}
        return resources[key]
    }
    private func resourceKey(_ url:URL)->String?{
        guard url.scheme==Self.scheme,url.host=="book",url.user==nil,url.password==nil,url.port==nil,url.query==nil,
              let path=URLComponents(url:url,resolvingAgainstBaseURL:false)?.percentEncodedPath.removingPercentEncoding,path.hasPrefix("/") else{return nil}
        let key=String(path.dropFirst())
        guard EPUBArchive.valid(key) else{return nil}
        return key
    }
}
