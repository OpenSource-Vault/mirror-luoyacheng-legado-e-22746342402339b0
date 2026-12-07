// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import ZIPFoundation
import SigmaCore

public enum EPUBExportError:Error {case missing,limit,invalid}
/// Reconstruct a reflowable EPUB 3 from saved chapters and normalized local JPEGs.
/// Never fetch remote files or claim original CSS/layout round-trip.
public enum EPUBExporter{
    private static func xml(_ text:String)->String{
        let clean=String(String.UnicodeScalarView(text.unicodeScalars.filter{
            let n=$0.value;return n==9 || n==10 || n==13 || (0x20...0xd7ff).contains(n) || (0xe000...0xfffd).contains(n) || (0x10000...0x10ffff).contains(n)
        }))
        return clean.replacingOccurrences(of:"&",with:"&amp;").replacingOccurrences(of:"<",with:"&lt;").replacingOccurrences(of:">",with:"&gt;").replacingOccurrences(of:"\"",with:"&quot;").replacingOccurrences(of:"'",with:"&apos;")
    }
    public static func build(book:LibraryRecord,chapters:[ChapterRecord],bodies:[String:String],assets:[String:Data]=[:],includeChapterHeading:Bool=true)throws->Data{
        guard !chapters.isEmpty,chapters.count<=4096,Set(chapters.map(\.url)).count==chapters.count,Set(chapters.map(\.index)).count==chapters.count,
              chapters.allSatisfy({$0.bookURL==book.id && $0.index>=0 && $0.title.utf8.count<=8192}),
              book.title.utf8.count<=8192,book.author.utf8.count<=8192 else{throw EPUBExportError.invalid}
        guard Set(bodies.keys)==Set(chapters.map(\.url)) else{throw EPUBExportError.missing}
        var bytes=0
        for body in bodies.values{
            guard !body.isEmpty,body.utf8.count<=ReaderTextTools.maxChapterBytes,body.utf8.count<=ReaderTextTools.maxBookBytes-bytes else{throw EPUBExportError.limit}
            bytes+=body.utf8.count
        }
        let refs=Set(chapters.flatMap(\.localImageAssets)+(book.localCoverAsset.map{[$0]} ?? []))
        guard refs==Set(assets.keys),assets.count<=128,assets.values.allSatisfy({$0.count<=1024*1024 && $0.starts(with:[0xff,0xd8,0xff])}),assets.values.reduce(0,{$0+$1.count})<=16*1024*1024 else{throw EPUBExportError.invalid}
        let archive=try Archive(accessMode:.create)
        func add(_ path:String,_ data:Data)throws{
            try Task.checkCancellation()
            try archive.addEntry(with:path,type:.file,uncompressedSize:Int64(data.count),compressionMethod:.none){position,size in
                let start=Int(position);return data.subdata(in:start..<min(start+size,data.count))
            }
        }
        func write(_ path:String,_ text:String)throws{try add(path,Data(text.utf8))}
        try write("mimetype","application/epub+zip")
        try write("META-INF/container.xml",#"<?xml version="1.0" encoding="UTF-8"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="OPS/book.opf" media-type="application/oebps-package+xml"/></rootfiles></container>"#)
        var manifest=#"<item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>"#,spine="",nav=""
        var names:[String:String]=[:]
        for (index,key) in refs.sorted().enumerated(){
            let id="img\(index)",path="Images/\(id).jpg"
            names[key]=path
            let prop=key==book.localCoverAsset ? #" properties="cover-image""#:""
            manifest+="<item id=\"\(id)\" href=\"\(path)\" media-type=\"image/jpeg\"\(prop)/>"
            try add("OPS/"+path,assets[key]!)
        }
        let title=xml(book.title.isEmpty ? "未命名":book.title)
        for (index,chapter) in chapters.sorted(by:{$0.index<$1.index}).enumerated(){
            try Task.checkCancellation()
            let id="ch\(index)",path=id+".xhtml",heading=xml(chapter.title)
            let body=xml(bodies[chapter.url]!).replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n").replacingOccurrences(of:"\n",with:"<br/>")
            let images=chapter.localImageAssets.compactMap{names[$0]}.map{"<p><img src=\"\($0)\" alt=\"插图\"/></p>"}.joined()
            let visibleHeading=includeChapterHeading ? "<h1>\(heading)</h1>":""
            let page="<?xml version=\"1.0\" encoding=\"UTF-8\"?><html xmlns=\"http://www.w3.org/1999/xhtml\"><head><title>\(heading)</title><style>body{line-height:1.7;} img{max-width:100%;height:auto;}</style></head><body>\(visibleHeading)<p>\(body)</p>\(images)</body></html>"
            try write("OPS/"+path,page)
            manifest+="<item id=\"\(id)\" href=\"\(path)\" media-type=\"application/xhtml+xml\"/>"
            spine+="<itemref idref=\"\(id)\"/>"
            nav+="<li><a href=\"\(path)\">\(heading)</a></li>"
        }
        let modified=ISO8601DateFormatter().string(from:Date()),uid=UUID().uuidString
        let opf="<?xml version=\"1.0\" encoding=\"UTF-8\"?><package xmlns=\"http://www.idpf.org/2007/opf\" xmlns:dc=\"http://purl.org/dc/elements/1.1/\" version=\"3.0\" unique-identifier=\"uid\"><metadata><dc:identifier id=\"uid\">urn:uuid:\(uid)</dc:identifier><dc:title>\(title)</dc:title><dc:creator>\(xml(book.author))</dc:creator><dc:language>zh</dc:language><meta property=\"dcterms:modified\">\(modified)</meta></metadata><manifest>\(manifest)</manifest><spine>\(spine)</spine></package>"
        try write("OPS/book.opf",opf)
        try write("OPS/nav.xhtml","<?xml version=\"1.0\" encoding=\"UTF-8\"?><html xmlns=\"http://www.w3.org/1999/xhtml\" xmlns:epub=\"http://www.idpf.org/2007/ops\"><head><title>目录</title></head><body><nav epub:type=\"toc\"><h1>目录</h1><ol>\(nav)</ol></nav></body></html>")
        guard let data=archive.data,data.count<=192*1024*1024 else{throw EPUBExportError.limit}
        return data
    }
}
