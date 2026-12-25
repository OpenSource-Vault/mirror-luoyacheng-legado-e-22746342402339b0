// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Kanna

/// A searchable text projection. Keep the original XHTML for precise table
/// spans, ruby positions, linked notes, images and publisher styles.
enum EPUBReflow {
    private static let blocks:Set<String> = [
        "address","article","aside","blockquote","caption","dd","div","dl","dt","figcaption",
        "figure","footer","h1","h2","h3","h4","h5","h6","header","li","main","ol","p",
        "pre","section","table","tr","ul"
    ]
    private static let ignored:Set<String> = [
        "comment","head","script","style","template","noscript","iframe","object","rp"
    ]

    static func text(_ document:any Kanna.HTMLDocument) throws -> String {
        var output="",count=0,bytes=0
        func append(_ value:String)throws {
            bytes+=value.utf8.count
            guard bytes<=1024*1024 else{throw EPUBError.limit}
            output+=value
        }
        func visit(_ node:any Kanna.XMLElement,depth:Int,cell:Bool=false,marker:String="")throws {
            count+=1
            guard depth<=96,count<=65000 else{throw EPUBError.limit}
            if count%256==0 {try Task.checkCancellation()}
            let tag=node.tagName?.lowercased() ?? ""
            if tag=="text" || tag=="cdata" {
                let value=(node.text ?? "").replacingOccurrences(of:"\u{a0}",with:" ")
                try append(value.replacingOccurrences(of:"[\\t\\r\\n ]+",with:" ",options:.regularExpression))
                return
            }
            guard !ignored.contains(tag),node["hidden"]==nil else{return}
            if tag=="br" {try append(cell ? " / ":"\n");return}
            if tag=="img" {
                if let alt=node["alt"]?.trimmingCharacters(in:.whitespacesAndNewlines),!alt.isEmpty {
                    try append("〔插图：\(alt)〕")
                }
                return
            }
            let roles=(node["epub:type"] ?? "")+" "+(node["role"] ?? "")
            let tokens=Set(roles.split(whereSeparator:\.isWhitespace).map(String.init))
            let reference = !tokens.isDisjoint(with:["noteref","doc-noteref"])
            let note = !tokens.isDisjoint(with:["footnote","endnote","doc-footnote","doc-endnote"])
            let block=blocks.contains(tag) && !cell
            if block {try append("\n")}
            if note {try append("〔注〕")}
            if reference {try append("〔")}
            if tag=="rt" {try append("（")}
            try append(marker)
            var column=0,number=Int(node["start"] ?? "") ?? 1
            var firstChild=true
            for child in node.xpath("./node()") {
                let childTag=child.tagName?.lowercased()
                if tag=="tr" && childTag=="text" {continue}
                var prefix=""
                let isCell=tag=="tr" && (childTag=="td" || childTag=="th")
                if isCell {
                    if column>0 {try append(" ｜ ")}
                    column+=1
                }
                if childTag=="li" {
                    if tag=="ol" {
                        number=Int(child["value"] ?? "") ?? number
                        prefix="\(number). "
                        if number<Int.max {number+=1}
                    }else{prefix="• "}
                }
                if cell && childTag=="p" && !firstChild {try append(" ")}
                try visit(child,depth:depth+1,cell:cell || isCell,marker:prefix)
                firstChild=false
            }
            if tag=="rt" {try append("）")}
            if reference {try append("〕")}
            if block {try append("\n")}
        }
        for node in document.xpath("//body/node()"){try visit(node,depth:0)}
        let result=output.components(separatedBy:"\n").map{$0.trimmingCharacters(in:.whitespaces)}
            .filter{!$0.isEmpty}.joined(separator:"\n\n")
        guard result.utf8.count<=512*1024 else{throw EPUBError.limit}
        return result
    }
}
